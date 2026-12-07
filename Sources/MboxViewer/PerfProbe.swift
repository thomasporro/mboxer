import AppKit
import os

/// `MBOXVIEWER_TYPE_TEST=<query> MboxViewer <file.mbox>`: types the query one key every 120 ms, then deletes it,
/// and prints how long the main thread stalled and how soon results settled. Timings only, never message content.
@MainActor
enum PerfProbe {
    static func typeTest(_ model: AppModel, query: String) async {
        let watch = StallWatch()
        try? await Task.sleep(for: .seconds(1))
        while model.bodyIndexProgress != nil { try? await Task.sleep(for: .milliseconds(200)) }   // body index ready
        let loops = Int(ProcessInfo.processInfo.environment["MBOXVIEWER_TYPE_LOOPS"] ?? "") ?? 1   // more loops: time to attach `sample`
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

    /// `MBOXVIEWER_PEOPLE_TEST=1`: opens People, then selects rows, sorts and scrolls, printing main-thread stalls (S-090).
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
        await step("open People (\(model.people.all.count) people)") { model.showPeople = true }
        await step("select 20 rows") {
            for p in model.people.all.prefix(40).enumerated() where p.offset % 2 == 0 {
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
        log("TYPETEST done")
        exit(0)
    }

    static func log(_ s: String) { FileHandle.standardError.write(Data(("TYPETEST " + s + "\n").utf8)) }
}

/// Pings the main thread every 5 ms from a background thread and records how late each ping runs.
final class StallWatch: @unchecked Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (max: 0.0, over50: 0, over16: 0))

    init() {
        Thread.detachNewThread { [self] in
            while true {
                let sent = Date()
                let done = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { done.signal() }
                done.wait()
                let late = Date().timeIntervalSince(sent)
                state.withLock { s in
                    s.max = Swift.max(s.max, late)
                    if late > 0.05 { s.over50 += 1 }
                    if late > 0.016 { s.over16 += 1 }
                }
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
    }

    func reset() { state.withLock { $0 = (0, 0, 0) } }
    func summary() -> (max: Double, over50: Int, over16: Int) { state.withLock { $0 } }
}
