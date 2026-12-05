import Foundation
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
