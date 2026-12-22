import AppKit
import Quartz
import MboxCore
import os

/// `MBOXER_TYPE_TEST=<query> Mboxer <file.mbox>`: types the query one key every 120 ms, then deletes it,
/// and prints how long the main thread stalled and how soon results settled. Timings only, never message content.
@MainActor
enum PerfProbe {
    static func typeTest(_ model: AppModel, query: String) async {
        let watch = StallWatch()
        try? await Task.sleep(for: .seconds(1))
        while model.bodyIndexProgress != nil { try? await Task.sleep(for: .milliseconds(200)) }   // body index ready
        let loops = Int(ProcessInfo.processInfo.environment["MBOXER_TYPE_LOOPS"] ?? "") ?? 1   // more loops: time to attach `sample`
        for grouped in Array(repeating: [false, true], count: loops).joined() {
            model.groupThreads = grouped
            await model.filtersSettled()
            try? await Task.sleep(for: .milliseconds(500))
            watch.reset()
            var setter = 0.0, perKey: [Int] = []
            let keys = (1 ... query.count).map { String(query.prefix($0)) } + (0 ..< query.count).reversed().map { String(query.prefix($0)) }
            for (k, text) in keys.enumerated() {
                let before = watch.summary().max
                watch.reset()
                if k > 0 { perKey.append(Int(before * 1000)) }
                let t = Date()
                model.searchText = text
                setter = max(setter, Date().timeIntervalSince(t))
                if k == query.count - 1 {   // last key typed: how long until the list shows the final results
                    let t0 = Date()
                    while model.bodySearching { try? await Task.sleep(for: .milliseconds(5)) }
                    await model.filtersSettled()
                    log(String(format: "results settled %.0f ms after the last key (%d rows)", Date().timeIntervalSince(t0) * 1000, model.filtered.count))
                }
                try? await Task.sleep(for: .milliseconds(120))
            }
            await model.filtersSettled()
            try? await Task.sleep(for: .milliseconds(300))
            let s = watch.summary()
            perKey.append(Int(s.max * 1000))
            log("worst stall per key (ms): " + perKey.map(String.init).joined(separator: " "))
            log(String(format: "%@: %d keys, setter max %.1f ms, main-thread stall max %.0f ms, stalls >50 ms: %d, >16 ms: %d",
                       grouped ? "conversations" : "messages", keys.count, setter * 1000, s.max * 1000, s.over50, s.over16))
        }
        log("TYPETEST done")
        exit(0)
    }

    /// `MBOXER_PEOPLE_TEST=1`: opens People, then selects rows, sorts and scrolls, printing main-thread stalls (S-090).
    static func peopleTest(_ model: AppModel) async {
        let watch = StallWatch()
        while model.people.all.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(1))
        func step(_ name: String, _ run: () async -> Void) async {
            try? await Task.sleep(for: .milliseconds(300))
            watch.reset()
            await run()
            try? await Task.sleep(for: .milliseconds(300))
            let s = watch.summary()
            log(String(format: "%@: stall max %.0f ms, >50 ms: %d, >16 ms: %d", name, s.max * 1000, s.over50, s.over16))
        }
        await step("open People (\(model.people.persons.count) people)") { model.showPeople = true }
        await step("select 20 rows") {
            for p in model.people.persons.prefix(40).enumerated() where p.offset % 2 == 0 {
                model.selectedPerson = p.element.id
                try? await Task.sleep(for: .milliseconds(60))
            }
        }
        func table() -> NSTableView? {
            func find(_ v: NSView) -> NSTableView? { (v as? NSTableView) ?? v.subviews.lazy.compactMap(find).first }
            return NSApp.windows.lazy.compactMap { $0.contentView.flatMap(find) }.first
        }
        await step("scroll 60 pages") {
            guard let t = table(), let clip = t.enclosingScrollView?.contentView else { return log("no table") }
            for i in 1 ... 60 {
                clip.scroll(to: NSPoint(x: 0, y: CGFloat(i) * clip.bounds.height))
                t.enclosingScrollView?.reflectScrolledClipView(clip)
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
        await step("sort by name") {
            guard let t = table(), let c = t.tableColumns.first, let d = c.sortDescriptorPrototype else { return log("no sortable column") }
            t.sortDescriptors = [d]
            try? await Task.sleep(for: .milliseconds(200))
        }
        // S-103: split, merge and undo each give back the grouping they started from.
        let undo = UndoManager()
        undo.groupsByEvent = false
        func fix(_ name: String, _ run: () -> Void) async {
            let before = model.people.persons
            await step(name) {
                undo.beginUndoGrouping(); run(); undo.endUndoGrouping()
                try? await Task.sleep(for: .milliseconds(200))
            }
            let changed = model.people.persons != before
            await step("undo " + name) { undo.undo(); try? await Task.sleep(for: .milliseconds(200)) }
            log("\(name): \(changed ? "changed" : "NOT CHANGED"), undo \(model.people.persons == before ? "restored" : "DID NOT RESTORE")")
        }
        if let group = model.people.persons.first(where: { !$0.addresses.isEmpty }), let last = group.addresses.last {
            await fix("split") { model.splitPerson(last.address, undo: undo) }
        }
        let two = Array(model.people.persons.prefix(2))
        if two.count == 2 { await fix("merge") { model.mergePeople(two, into: two[0], undo: undo) } }
        log("TYPETEST done")
        exit(0)
    }

    /// `MBOXER_PERF=open|scroll` (scripts/perf.sh, S-097). `open`: time to the list, to the message-text and
    /// attachment-text indexes, their sizes, memory and the worst stall. `scroll`: then scrolls the list and People.
    nonisolated static let mode = ProcessInfo.processInfo.environment["MBOXER_PERF"]
    nonisolated(unsafe) static var openStarted = Date()   // set once per open on the main thread; perf runs only read it

    static func run(_ model: AppModel, mode: String, opened info: String) async {
        let watch = StallWatch()   // covers indexing: typing must stay smooth while it runs
        log(String(format: "list shown %.2f s (%@), at %.2f s", Date().timeIntervalSince(openStarted), info, Date().timeIntervalSince(openStarted)))
        var t = Date()
        while model.bodyIndexProgress != nil { try? await Task.sleep(for: .milliseconds(20)) }
        log(String(format: "message text index %.1f s, at %.2f s", Date().timeIntervalSince(t), Date().timeIntervalSince(openStarted)))
        t = Date()
        while !model.textIndexesDone { try? await Task.sleep(for: .milliseconds(20)) }
        log(String(format: "attachment text index %.1f s, at %.2f s", Date().timeIntervalSince(t), Date().timeIntervalSince(openStarted)))
        let s = watch.summary()
        log(String(format: "stall while indexing: max %.0f ms, p95 %.0f ms, >50 ms: %d", s.max * 1000, s.p95 * 1000, s.over50))
        let files = (try? FileManager.default.contentsOfDirectory(at: IndexStore.directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let size = (try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            log(String(format: "index file .%@ %.1f MB", f.pathExtension, Double(size) / 1e6))
        }
        let m = memory()
        log(String(format: "memory now %.0f MB, peak %.0f MB", m.now, m.peak))
        if mode == "gallery" { await gallery(model, watch) }
        if mode == "summary" { await summaries(model, watch) }
        if mode == "ask" { await asks(model, watch) }
        if mode == "quickfind" { await quickFinds(model, watch) }
        if mode == "online" { await onlineChecks(model, watch) }
        if mode == "scroll" {
            // Same window size every run, or stalls aren't comparable (a tiling window manager may still override it).
            if let w = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) {
                w.setFrame(NSRect(x: 0, y: 0, width: 1280, height: 800), display: true)
                try? await Task.sleep(for: .milliseconds(500))
                log(String(format: "window %.0f × %.0f pt", w.frame.width, w.frame.height))
            }
            await listScroll(watch)
            await peopleTest(model)   // prints its own steps, then exits
        }
        log("TYPETEST done")
        exit(0)
    }

    /// Scrolls the message list like a fast trackpad flick: 40 pt every 8 ms (5,000 pt/s) over 20,000 pt.
    static func listScroll(_ watch: StallWatch) async {
        func find(_ v: NSView) -> NSTableView? { (v as? NSTableView) ?? v.subviews.lazy.compactMap(find).first }
        guard let t = NSApp.windows.lazy.compactMap({ $0.contentView.flatMap(find) }).first,
              let clip = t.enclosingScrollView?.contentView else { return log("no list table") }
        try? await Task.sleep(for: .milliseconds(500))
        watch.reset()
        var y = 0.0
        while y < min(20_000, t.bounds.height - clip.bounds.height) {
            y += 40
            clip.scroll(to: NSPoint(x: 0, y: y))
            t.enclosingScrollView?.reflectScrolledClipView(clip)
            try? await Task.sleep(for: .milliseconds(8))
        }
        let s = watch.summary()
        log(String(format: "scroll list 5,000 pt/s for %.0f pt: stall max %.0f ms, p95 %.0f ms, >50 ms: %d, >16 ms: %d", y, s.max * 1000, s.p95 * 1000, s.over50, s.over16))
    }

    /// Opens the attachments gallery, waits for its index and first thumbnails, then flicks through it (S-100).
    static func gallery(_ model: AppModel, _ watch: StallWatch) async {
        try? await Task.sleep(for: .milliseconds(500))
        watch.reset()
        var t = Date()
        // Off by default (S-112). For this run only: saved, it made every later perf run read text in photos for minutes.
        UserDefaults.standard.setVolatileDomain([AppModel.galleryKey: true], forName: UserDefaults.argumentDomain)
        model.page = .attachments
        while model.galleryItems == nil { try? await Task.sleep(for: .milliseconds(10)) }
        var s = watch.summary()
        log(String(format: "gallery list ready %.2f s (%d files), stall max %.0f ms", Date().timeIntervalSince(t), model.galleryShown.count, s.max * 1000))
        t = Date()
        while let first = model.galleryShown.first(where: { $0.kind == .photo }), model.thumbnails.cached(first) == nil,
              Date().timeIntervalSince(t) < 5 { try? await Task.sleep(for: .milliseconds(5)) }
        log(String(format: "first thumbnail %.0f ms", Date().timeIntervalSince(t) * 1000))
        try? await Task.sleep(for: .seconds(2))   // first screen of thumbnails
        log(String(format: "memory with first thumbnails %.0f MB", memory().now))
        // S-115: with Quick Look open, → moves to the next file and the preview follows. Numbers and true/false only.
        if model.galleryShown.count > 1 {
            model.gallerySelection = [model.galleryShown[0].id]
            model.previewGalleryItem(model.galleryShown[0])
            t = Date()
            while !(QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible), Date().timeIntervalSince(t) < 5 {
                try? await Task.sleep(for: .milliseconds(20))
            }
            try? await Task.sleep(for: .milliseconds(500))
            if let panel = QLPreviewPanel.shared(), panel.isVisible {
                let steps = min(20, model.galleryShown.count - 1)
                watch.reset()
                t = Date()
                for _ in 0 ..< steps {
                    let right = String(UnicodeScalar(UInt16(NSRightArrowFunctionKey))!)
                    if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: panel.windowNumber, context: nil, characters: right,
                                                charactersIgnoringModifiers: right, isARepeat: false, keyCode: 124) { NSApp.postEvent(e, atStart: false) }
                    try? await Task.sleep(for: .milliseconds(60))
                }
                try? await Task.sleep(for: .milliseconds(300))
                let at = model.galleryShown.firstIndex { model.gallerySelection.contains($0.id) } ?? -1
                let follows = at >= 0 && model.previewURL?.deletingPathExtension().lastPathComponent
                    == (model.galleryShown[at].name as NSString).deletingPathExtension
                s = watch.summary()
                log(String(format: "quick look → ×%d: at file %d, preview follows %@, stall max %.0f ms",
                           steps, at, follows ? "yes" : "no", s.max * 1000))
            } else {
                log("quick look did not open")
            }
            model.previewURL = nil
            try? await Task.sleep(for: .milliseconds(500))
        }
        func scrollView() -> NSScrollView? {
            func all(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }
            return NSApp.windows.flatMap { $0.contentView.map(all) ?? [] }
                .filter { !($0.documentView is NSTableView) && !($0.documentView is NSOutlineView) }
                .max { ($0.documentView?.bounds.height ?? 0) < ($1.documentView?.bounds.height ?? 0) }
        }
        guard let sv = scrollView(), let doc = sv.documentView else { return log("no gallery scroll view") }
        watch.reset()
        t = Date()
        var y = 0.0
        while y < doc.bounds.height - sv.contentView.bounds.height {   // the whole grid at a fast flick
            y += 40
            sv.contentView.scroll(to: NSPoint(x: 0, y: y))
            sv.reflectScrolledClipView(sv.contentView)
            try? await Task.sleep(for: .milliseconds(8))
        }
        s = watch.summary()
        log(String(format: "gallery flick %.0f pt in %.1f s: stall max %.0f ms, p95 %.0f ms, >50 ms: %d, >16 ms: %d",
                   y, Date().timeIntervalSince(t), s.max * 1000, s.p95 * 1000, s.over50, s.over16))
        try? await Task.sleep(for: .seconds(2))
        log(String(format: "memory after the whole grid %.0f MB", memory().now))
        while y > 0 {   // back to the top: memory should level off, not keep growing
            y -= 40
            sv.contentView.scroll(to: NSPoint(x: 0, y: y))
            sv.reflectScrolledClipView(sv.contentView)
            try? await Task.sleep(for: .milliseconds(8))
        }
        try? await Task.sleep(for: .seconds(2))
        log(String(format: "memory after a second pass %.0f MB", memory().now))

        // S-101: save every photo, as Save All… does, into a scratch folder.
        guard let file = model.file else { return }
        let photos = model.galleryShown.filter { $0.kind == .photo }, metas = model.byID
        let dir = FileManager.default.temporaryDirectory.appending(path: "gallery-save-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = memory().now
        watch.reset()
        t = Date()
        let sampler = Task { @MainActor in
            var most = before
            while !Task.isCancelled { most = max(most, memory().now); try? await Task.sleep(for: .milliseconds(100)) }
            return most
        }
        let saved = await Task.detached(priority: .userInitiated) { (try? Gallery.save(photos, from: file, metas: metas, to: dir))?.count ?? 0 }.value
        sampler.cancel()
        let most = await sampler.value
        s = watch.summary()
        log(String(format: "saved %d photos in %.1f s: stall max %.0f ms, memory %.0f -> max %.0f MB",
                   saved, Date().timeIntervalSince(t), s.max * 1000, before, most))
    }

    /// `MBOXER_PERF=summary` (S-108): summarises 10 conversations of 3 to 40 emails, spread over their sizes, and logs
    /// only numbers (never text: the mailbox is private). Then checks that changing the selection stops a summary.
    static func summaries(_ model: AppModel, _ watch: StallWatch) async {
        guard Summarise.state?.enabled == true else { return log("summary: Apple Intelligence unavailable") }
        model.groupThreads = true
        let threads = model.threadIDs.values.filter { (3 ... 40).contains($0.count) }.sorted { ($0.count, $0[0]) < ($1.count, $1[0]) }
        guard threads.count >= 10 else { return log("summary: fewer than 10 conversations") }
        let picks = (0 ..< 10).map { threads[$0 * (threads.count - 1) / 9] }
        for (n, ids) in picks.enumerated() {
            model.selection = [ids[0]]
            for _ in 0 ..< 100 where model.shownItems.count < ids.count { try? await Task.sleep(for: .milliseconds(50)) }
            let items = model.shownItems
            guard let key = items.first?.id else { log("summary \(n + 1): conversation didn't load"); continue }
            let chars = items.reduce(0) { $0 + $1.msg.searchText.count }
            let before = memory().now
            var most = before, first: TimeInterval?
            watch.reset()
            let t = Date()
            model.summarise(items)
            while Date().timeIntervalSince(t) < 120, model.summary?.key == key, model.summary?.error == nil, !model.summaryFinished(key) {
                if first == nil, model.summary?.text.isEmpty == false { first = Date().timeIntervalSince(t) }
                most = max(most, memory().now)
                try? await Task.sleep(for: .milliseconds(20))
            }
            let st = watch.summary()
            let outcome = model.summaryFinished(key) ? "done" : model.summary?.error == Summarise.refused ? "REFUSED" : model.summary?.error != nil ? "ERROR" : "TIMEOUT"
            log(String(format: "summary %d: %d emails, %d chars; first words %.2f s, end %.2f s (%@); memory %.0f -> max %.0f MB; stall max %.0f ms",
                       n + 1, items.count, chars, first ?? -1, Date().timeIntervalSince(t), outcome, before, most, st.max * 1000))
        }
        // Changing the selection stops a summary that is still being written.
        model.selection = [picks[9][0]]
        for _ in 0 ..< 100 where model.shownItems.count < picks[9].count { try? await Task.sleep(for: .milliseconds(50)) }
        model.closeSummary()   // not cached: picks[9] was summarised above, so use a fresh conversation
        if let other = threads.first(where: { !picks.contains($0) }) {
            model.selection = [other[0]]
            for _ in 0 ..< 100 where model.shownItems.count < other.count { try? await Task.sleep(for: .milliseconds(50)) }
            model.summarise(model.shownItems)
            try? await Task.sleep(for: .milliseconds(300))
            model.selection = [picks[0][0]]
            try? await Task.sleep(for: .seconds(1))
            log("summary: changing the selection \(model.summary == nil ? "closed it" : "DID NOT close it")")
        }
    }

    /// `MBOXER_PERF=ask` (S-109): 10 generic questions. Logs times, the search each became (built from the question,
    /// not the mail) and how many emails it found; never the answer or the emails.
    /// Quick Find (S-117): the 8 newest matches for common words, as typed into ⌘K. Times only.
    static func quickFinds(_ model: AppModel, _ watch: StallWatch) async {
        while !model.textIndexesDone { try? await Task.sleep(for: .milliseconds(100)) }
        var times: [Double] = []
        watch.reset()
        try? await Task.sleep(for: .seconds(2))
        log(String(format: "quick find: idle stall max %.0f ms", watch.summary().max * 1000))
        for w in ["fattura", "riunione", "invoice", "password", "ordine", "contratto", "volo", "pagamento", "meeting", "preventivo"] {
            watch.reset()
            let t = Date()
            let found = await model.search(forAsk: w, limit: 8, threads: ProcessInfo.processInfo.environment["MBOXER_THREADS"] != nil)
            times.append(Date().timeIntervalSince(t) * 1000)
            log(String(format: "quick find: %d results in %.0f ms, stall %.0f ms", found.count, times.last!, watch.summary().max * 1000))
        }
        log(String(format: "quick find: median %.0f ms, max %.0f ms", times.sorted()[times.count / 2], times.max() ?? 0))
    }

    /// Check senders online (S-124) on the newest 40 emails: tallies only, never domains or text.
    static func onlineChecks(_ model: AppModel, _ watch: StallWatch) async {
        guard let file = model.file else { return }
        let newest = model.messages.sorted(by: { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }).prefix(40)
        try? await Task.sleep(for: .seconds(2))   // let image text settle: measure the checks alone
        watch.reset()
        var tally: [String: Int] = [:], times: [Double] = []
        for m in newest {
            let t = Date()
            let o = await OnlineCheck.check(m, in: file)
            times.append(Date().timeIntervalSince(t) * 1000)
            let kind = o.text.hasPrefix("Checked again online") ? "valid" : o.text.contains("retired") ? "retired"
                : o.text.contains("text changed") ? "body changed" : o.text.contains("doesn’t match") ? "signature mismatch"
                : o.text.contains("no DKIM") ? "unsigned" : o.text.hasPrefix("Can’t") ? "unsupported" : "no answer"
            tally[kind, default: 0] += 1
            if o.text.contains("DMARC policy:") { tally["dmarc found", default: 0] += 1 }
        }
        log("online: " + tally.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        log(String(format: "online: median %.0f ms, max %.0f ms per email, stall max %.0f ms", times.sorted()[times.count / 2], times.max() ?? 0, watch.summary().max * 1000))
    }

    static func asks(_ model: AppModel, _ watch: StallWatch) async {
        guard Summarise.state?.enabled == true else { return log("ask: Apple Intelligence unavailable") }
        let questions = [
            "When did I receive the last invoice?", "Quando è arrivata l'ultima bolletta della luce?",
            "Who sent me train tickets this year?", "Emails with PDF attachments from the bank",
            "When did Amazon ship my last order?", "What did the doctor write about the appointment?",
            "Which emails talk about the apartment rent?", "Did anyone send me photos last summer?",
            "When is my next flight?", "Chi mi ha mandato il contratto di lavoro?",
        ]
        for (n, q) in questions.enumerated() {
            watch.reset()
            let t = Date()
            var planned: TimeInterval?, first: TimeInterval?
            model.askQuestion(q)
            while Date().timeIntervalSince(t) < 90, model.ask.busy {
                if planned == nil, !model.ask.query.isEmpty || !model.ask.sources.isEmpty { planned = Date().timeIntervalSince(t) }
                if first == nil, !model.ask.answer.isEmpty { first = Date().timeIntervalSince(t) }
                try? await Task.sleep(for: .milliseconds(20))
            }
            let st = watch.summary(), a = model.ask
            let s = Date()
            let again = await model.search(forAsk: a.query)
            let searchMs = Date().timeIntervalSince(s) * 1000
            let outcome = a.error.map { $0.contains("can't") ? "REFUSED" : "ERROR" } ?? (a.busy ? "TIMEOUT" : "answered")
            log(String(format: "ask %d: search \"%@\" found %d (search alone %.0f ms); filter %.2f s, first words %.2f s, end %.2f s (%@); stall max %.0f ms",
                       n + 1, a.query, again.count, searchMs, planned ?? -1, first ?? -1, Date().timeIntervalSince(t), outcome, st.max * 1000))
        }
    }

    /// Footprint as Activity Monitor shows it, now and at its peak, in MB.
    nonisolated static func memory() -> (now: Double, peak: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return (0, 0) }
        return (Double(info.phys_footprint) / 1e6, Double(info.ledger_phys_footprint_peak) / 1e6)
    }

    nonisolated static func log(_ s: String) { FileHandle.standardError.write(Data(("TYPETEST " + s + "\n").utf8)) }
}

/// Pings the main thread every 5 ms from a background thread and records how late each ping runs.
final class StallWatch: @unchecked Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (max: 0.0, over50: 0, over16: 0))
    private let lates = OSAllocatedUnfairLock(initialState: [Double]())   // since reset, for p95

    init() {
        Thread.detachNewThread { [self] in
            while true {
                let sent = Date()
                let done = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { done.signal() }
                done.wait()
                let late = Date().timeIntervalSince(sent)
                if late > 0.1, PerfProbe.mode != nil {   // when it happened, to match it with the phase lines
                    FileHandle.standardError.write(Data(String(format: "TYPETEST stall %.0f ms ending at %.2f s\n", late * 1000, Date().timeIntervalSince(PerfProbe.openStarted)).utf8))
                }
                state.withLock { s in
                    s.max = Swift.max(s.max, late)
                    if late > 0.05 { s.over50 += 1 }
                    if late > 0.016 { s.over16 += 1 }
                }
                lates.withLock { $0.append(late) }
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
    }

    func reset() { state.withLock { $0 = (0, 0, 0) }; lates.withLock { $0.removeAll() } }
    func summary() -> (max: Double, over50: Int, over16: Int, p95: Double) {
        let sorted = lates.withLock { $0 }.sorted()
        let s = state.withLock { $0 }
        return (s.max, s.over50, s.over16, sorted.isEmpty ? 0 : sorted[sorted.count * 95 / 100])
    }
}
