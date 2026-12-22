import Foundation
import MboxCore

// Verification CLI. Prints counts and metadata only, never message bodies.
var args = Array(CommandLine.arguments.dropFirst())
guard let path = args.first else {
    print("usage: mboxcheck <file.mbox> [--labels] [--header q] [--body q] [--export <out-dir>] [--label L] [--bench] [--bench-parse]")
    exit(2)
}
func opt(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

let t0 = Date()
let f = try MboxFile(url: URL(fileURLWithPath: path))
let (idx, cached) = try IndexStore.loadOrBuild(f)
print("messages: \(idx.messages.count)  failed: \(idx.failedCount)  cached: \(cached)  time: \(String(format: "%.2f", Date().timeIntervalSince(t0)))s")
print("undated: \(idx.messages.filter { $0.date == nil }.count)")

var counts: [String: Int] = [:]
for m in idx.messages { for l in m.labels { counts[l, default: 0] += 1 } }
print("labels: \(counts.count)")
if args.contains("--labels") {
    for (l, c) in counts.sorted(by: { $0.value > $1.value }) { print("  \(c)\t\(l)") }
}

var selected = idx.messages
if let l = opt("--label") {
    selected = selected.filter { $0.labels.contains(l) }
    print("label '\(l)': \(selected.count)")
}
if let q = opt("--header") {
    let fq = MboxSearch.fold(q)
    selected = selected.filter { MboxSearch.headerKey($0).contains(fq) }
    print("header '\(q)': \(selected.count)")
}
if let q = opt("--body") {
    let t = Date()
    let hits = MboxSearch.bodyMatches(f, selected, foldedQuery: MboxSearch.fold(q))
    selected = selected.filter { hits.contains($0.id) }
    print("body '\(q)': \(hits.count) in \(String(format: "%.2f", Date().timeIntervalSince(t)))s")
}
if let q = opt("--body-index") {
    var t = Date()
    var bi = BodyIndex.load(for: f, expectedCount: idx.messages.count)
    print("body index cached: \(bi != nil)")
    if bi == nil { bi = try BodyIndex.build(f, idx.messages) }
    print("body index ready in \(String(format: "%.2f", Date().timeIntervalSince(t)))s")
    t = Date()
    let hits = bi?.matches(MboxSearch.normalize(q)) ?? []
    print("body-index '\(q)': \(hits.count) in \(String(format: "%.3f", Date().timeIntervalSince(t)))s")
}
if args.contains("--parse-all") {
    // Reader check: how many messages yield no displayable body (counts only).
    var noBody = 0, htmlOnly = 0, plainOnly = 0, both = 0, withAtt = 0, emptyText = 0
    var samples: [String] = []
    for m in selected {
        let p = ParsedMessage(data: f.rawMessage(m), forDisplay: false)
        switch (p.plainText != nil, p.html != nil) {
        case (true, true): both += 1
        case (true, false): plainOnly += 1
        case (false, true): htmlOnly += 1
        default:
            noBody += 1
            if samples.count < 8 { samples.append("id \(m.id): root=\(p.root.mimeType) parts=\(p.root.parts.map(\.mimeType)) att=\(p.attachments.count)") }
        }
        if !p.attachments.isEmpty { withAtt += 1 }
        if (p.plainText ?? p.html ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { emptyText += 1 }
    }
    print("both: \(both) plainOnly: \(plainOnly) htmlOnly: \(htmlOnly) noBody: \(noBody) emptyText: \(emptyText) withAttachments: \(withAtt)")
    samples.forEach { print("  " + $0) }
}
if let out = opt("--export"), let m = selected.first {
    let dir = URL(fileURLWithPath: out)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let urls = try Exporter.export(f, [m], to: dir)
    print("exported: \(urls[0].path)")
}
if args.contains("--bench") {
    // Timings of the app's hot paths on this mailbox (no content printed).
    func time<T>(_ name: String, _ f: () -> T) -> T {
        let t = Date(); let r = f()
        print(String(format: "%@: %.0f ms", name, Date().timeIntervalSince(t) * 1000))
        return r
    }
    let ms = idx.messages
    let rescanned = time("scan (no cache)") { MboxScanner.scan(f.data) }
    print("rescan equals saved index: \(rescanned == ms)")
    let fields = time("search fields") { SearchFields.all(ms) }
    let sorted = time("sort by date") { ms.inOrder([KeyPathComparator(\MessageMeta.sortDate, order: .reverse)]) }
    _ = time("sort by sender") { ms.inOrder([KeyPathComparator(\MessageMeta.sender)]) }
    print("sorts equal the standard sort: \([KeyPathComparator(\MessageMeta.sortDate, order: .reverse), KeyPathComparator(\.sender)].allSatisfy { ms.inOrder([$0]) == ms.sorted(using: $0) })")
    _ = time("filter 'fattura'") { MessageFilter.rows(sorted, query: SearchQuery("fattura"), label: "", hits: [:], fields: fields, oneRowPerThread: false) }
    _ = time("filter conversations") { MessageFilter.rows(sorted, query: SearchQuery(""), label: "", hits: [:], fields: fields, oneRowPerThread: true) }
    _ = time("top senders") { MessageFilter.topSenders(sorted) }
    _ = time("thread map") { Dictionary(grouping: ms.map(\.id), by: { ms[$0].thread }) }
    let bi = time("body index load") { BodyIndex.load(for: f, expectedCount: ms.count) }
    _ = time("body search 'grazie'") { bi?.matches("grazie") }
    let big = ms.sorted { $0.length > $1.length }.prefix(20)
    _ = time("parse 20 largest for display") { big.map { ParsedMessage(data: f.rawMessage($0)) }.count }
}
if args.contains("--bench-parse") {
    let big = idx.messages.sorted { $0.length > $1.length }.prefix(20)
    func time(_ name: String, _ f: () -> Void) { let t = Date(); f(); print(String(format: "%@: %.0f ms", name, Date().timeIntervalSince(t) * 1000)) }
    print("total MB: \(big.reduce(0) { $0 + $1.length } >> 20)")
    time("rawMessage") { for m in big { _ = f.rawMessage(m).count } }
    time("MIME.parse") { for m in big { _ = MIME.parse(f.rawMessage(m)) } }
    time("parsed, not for display") { for m in big { _ = ParsedMessage(data: f.rawMessage(m), forDisplay: false) } }
    let atts = big.flatMap { ParsedMessage(data: f.rawMessage($0), forDisplay: false).attachments }
    time("decode attachments") { for a in atts { _ = a.decodedData() } }
    time("parsed for display") { for m in big { _ = ParsedMessage(data: f.rawMessage(m)) } }
}

// --bench-ocr [N]: text in photos and scans (S-099) for the first N messages with attachments (default all),
// with the memory footprint polled every 0.25 s. Run with MBOXER_INDEX_DIR=<scratch> so the user's index stays.
if args.contains("--bench-ocr") {
    let n = opt("--bench-ocr").flatMap(Int.init) ?? Int.max
    let metas = Array(idx.messages.filter { !$0.attachments.isEmpty }.prefix(n))
    func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return r == KERN_SUCCESS ? Int(info.phys_footprint) >> 20 : 0
    }
    let before = footprint()
    nonisolated(unsafe) var peak = before
    nonisolated(unsafe) var running = true
    Thread.detachNewThread { while running { peak = max(peak, footprint()); Thread.sleep(forTimeInterval: 0.25) } }
    let t = Date()
    if let helper = opt("--helper") {   // S-148: in `mbox _read-images`, as the app does, with the helper's own peak
        nonisolated(unsafe) var childPeak = 0
        Thread.detachNewThread {
            while running {
                var pids = [pid_t](repeating: 0, count: 16)
                let n = Int(proc_listchildpids(getpid(), &pids, Int32(16 * MemoryLayout<pid_t>.size)))
                for pid in pids.prefix(max(0, n)) where pid > 0 {
                    var info = rusage_info_v4()
                    let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                        proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
                    if r == 0 { childPeak = max(childPeak, Int(info.ri_lifetime_max_phys_footprint) >> 20) }
                }
                Thread.sleep(forTimeInterval: 0.25)
            }
        }
        let ok = ImageTextHelper.run(URL(fileURLWithPath: helper), f, photos: true, scans: true, limit: n, progress: { _ in }, isCancelled: { false })
        print("helper \(ok ? "finished" : "FAILED"), its peak footprint \(childPeak) MB")
    } else {
        _ = try BodyIndex.build(f, metas, kind: .images)
    }
    running = false
    print("ocr \(metas.count) messages: \(String(format: "%.1f", Date().timeIntervalSince(t))) s, footprint before \(before) MB, peak \(peak) MB, after \(footprint()) MB")
}
