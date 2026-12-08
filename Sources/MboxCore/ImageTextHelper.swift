import Foundation

/// Text in photos and scans, read in a helper process (S-148). Vision keeps 230–350 MB of models loaded once used,
/// with no public call to free them; in a process of its own they go when it quits, so the app keeps no memory for
/// them once reading is done. The helper is `mbox _read-images`, shipped in Mboxer.app/Contents/Helpers.
public enum ImageTextHelper {
    public static let command = "_read-images"

    /// Helper side: `mbox _read-images <mbox file> <photos 0|1> <scans 0|1>`. Builds the `.images` index next to the
    /// app's, printing `p <fraction>` lines. Exits 0 when done, 1 when stopped, 2 on bad input. Stops, keeping what it
    /// read, when the app that started it quits. A 4th argument N reads only the first N messages with attachments
    /// (`mboxcheck --bench-ocr N --helper`).
    public static func serve(_ args: [String]) -> Int32 {
        guard args.count == 3 || args.count == 4, let f = try? MboxFile(url: URL(fileURLWithPath: args[0])),
              let (idx, _) = try? IndexStore.loadOrBuild(f) else { return 2 }
        let metas = args.count == 4 ? Array(idx.messages.filter { !$0.attachments.isEmpty }.prefix(Int(args[3]) ?? 0)) : idx.messages
        let parent = getppid()
        // The app quit (this was reparented to launchd): stop now, not after the batch; the next run resumes.
        Thread.detachNewThread { while getppid() == parent { sleep(1) }; exit(1) }
        // Every batch of 32 messages, so the app can tell a slow run from a stuck one.
        let built = try? BodyIndex.build(f, metas, kind: .images, photos: args[1] == "1", scans: args[2] == "1", progress: { p in
            print("p \(p)"); fflush(stdout)
        })
        return built == nil ? 1 : 0
    }

    /// The `.images` index for `f`, read now: in the helper at `helper`, whose memory goes when it quits (S-148), or in
    /// this process when there is none (snapshot builds, tests). nil when cancelled or the reading failed.
    public static func read(_ f: MboxFile, _ metas: [MessageMeta], photos: Bool, scans: Bool, helper: URL?,
                            progress: @escaping @Sendable (Double) -> Void, isCancelled: @escaping @Sendable () -> Bool) -> BodyIndex? {
        if let helper {
            guard run(helper, f, photos: photos, scans: scans, progress: progress, isCancelled: isCancelled) else { return nil }
            return BodyIndex.load(for: f, expectedCount: metas.count, kind: .images)
        }
        var shown = -1
        return try? BodyIndex.build(f, metas, kind: .images, photos: photos, scans: scans, progress: { p in
            guard Int(p * 100) != shown else { return }
            shown = Int(p * 100)
            progress(p)
        }, isCancelled: isCancelled)
    }

    /// A helper silent this long is stuck: Vision once hung on a semaphore with two readers running at once.
    static let stall: TimeInterval = 300

    /// App side: runs the helper at `url` for `f` and waits. true when it finished; the index is then on disk for
    /// `BodyIndex.load`. Cancelling ends the helper; what it read is kept and the next run resumes there. A stuck or
    /// crashed helper is started again, resuming, up to three times; a crash never takes the app with it.
    public static func run(_ url: URL, _ f: MboxFile, photos: Bool, scans: Bool, limit: Int? = nil,
                           progress: @escaping @Sendable (Double) -> Void, isCancelled: () -> Bool) -> Bool {
        for _ in 0 ..< 3 {
            switch once(url, f, photos: photos, scans: scans, limit: limit, progress: progress, isCancelled: isCancelled) {
            case .finished: return true
            case .cancelled: return false
            case .failed: continue
            }
        }
        return false
    }

    private enum Outcome { case finished, cancelled, failed }

    private static func once(_ url: URL, _ f: MboxFile, photos: Bool, scans: Bool, limit: Int?,
                             progress: @escaping @Sendable (Double) -> Void, isCancelled: () -> Bool) -> Outcome {
        let p = Process()
        p.executableURL = url
        p.qualityOfService = .utility   // background work, as when it ran in the app
        p.arguments = [command, f.url.path, photos ? "1" : "0", scans ? "1" : "0"] + (limit.map { [String($0)] } ?? [])
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        let lines = LineBuffer()
        out.fileHandleForReading.readabilityHandler = { h in
            for line in lines.add(h.availableData) where line.hasPrefix("p ") { Double(line.dropFirst(2)).map(progress) }
        }
        defer { out.fileHandleForReading.readabilityHandler = nil }
        guard (try? p.run()) != nil else { return .failed }
        while p.isRunning {
            if isCancelled() { p.terminate(); p.waitUntilExit(); return .cancelled }
            if Date().timeIntervalSince(lines.lastLine) > stall { p.terminate(); p.waitUntilExit(); return .failed }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return p.terminationReason == .exit && p.terminationStatus == 0 ? .finished : .failed
    }

    /// Whole lines from pipe chunks, which may end mid-line.
    private final class LineBuffer: @unchecked Sendable {
        private var rest = Data()
        private var last = Date()
        private let lock = NSLock()
        var lastLine: Date { lock.withLock { last } }
        func add(_ d: Data) -> [Substring] {
            lock.withLock {
                last = Date()
                rest.append(d)
                guard let last = rest.lastIndex(of: 10) else { return [] }
                let text = String(decoding: rest[..<last], as: UTF8.self)
                rest = Data(rest[(last + 1)...])
                return text.split(separator: "\n")
            }
        }
    }
}
