import Foundation
import MboxCore

// Verification CLI. Prints counts and metadata only, never message bodies.
var args = Array(CommandLine.arguments.dropFirst())
guard let path = args.first else {
    print("usage: mboxcheck <file.mbox> [--labels] [--header q] [--body q] [--export <out-dir>] [--label L]")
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
