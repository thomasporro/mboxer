import AppKit
import MboxCore
import os

/// What scripts/perf.sh measures inside the app. Prints timings only, never message content.
@MainActor
enum PerfProbe {
    /// Opens People, then selects rows, sorts and scrolls, printing main-thread stalls (S-090).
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
