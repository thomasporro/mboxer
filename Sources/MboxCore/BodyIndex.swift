import CoreGraphics
import Foundation
import os

/// Search text of every message (diacritic/case folded, whitespace collapsed), built once per mbox
/// and memory-mapped, so body search is a memmem over a few hundred MB instead of re-parsing 4 GB.
///
/// File layout: text bytes | offsets (count+1) u64 | count | size | mtime bits | version | magic
public final class BodyIndex: @unchecked Sendable {
    /// Message text (`.body`), the text inside attachments (`.attachments`, S-074), or text recognised in photos and
    /// scanned PDFs (`.images`, S-099), each in its own file.
    public enum Kind: String, Sendable { case body, attachments = "atts", images = "ocr" }
    static let magic: UInt64 = 0x4D42_5642_4F44_5931  // "MBVBODY1"
    static let version: UInt64 = 4   // 2: charset supersets (S-069); 3: HTML comments and entities (S-082); 4: entities before a joiner (S-092)
    static let maxPerMessage = 1 << 20

    let data: Data
    let offsets: [Int]
    public var count: Int { offsets.count - 1 }

    init(data: Data, offsets: [Int]) {
        self.data = data
        self.offsets = offsets
    }

    static func url(for f: MboxFile, _ kind: Kind) throws -> URL {
        try IndexStore.baseURL(IndexStore.stamp(f)).appendingPathExtension(kind.rawValue)
    }

    /// The saved index, if it matches this file's size, mtime and message count.
    public static func load(for f: MboxFile, expectedCount: Int, kind: Kind = .body) -> BodyIndex? {
        guard let stamp = try? IndexStore.fileStamp(f.url),
              let d = try? Data(contentsOf: url(for: f, kind), options: .alwaysMapped) else { return nil }
        let n = d.count
        guard n >= 40 + 8 * (expectedCount + 1) else { return nil }
        func u64(_ at: Int) -> UInt64 { d.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: UInt64.self)) } }
        guard u64(n - 8) == magic, u64(n - 16) == version, u64(n - 24) == stamp.mtime.bitPattern,
              u64(n - 32) == UInt64(stamp.size), u64(n - 40) == UInt64(expectedCount) else { return nil }
        let offStart = n - 40 - 8 * (expectedCount + 1)
        let offsets = (0 ... expectedCount).map { Int(u64(offStart + 8 * $0)) }
        guard offsets.last == offStart, offsets.first == 0 else { return nil }
        return BodyIndex(data: d, offsets: offsets)
    }

    /// Builds and saves the index. `metas` must be in file order (id == position). nil if cancelled.
    /// `.images` reads photos, scanned PDFs or both, as Settings says; when Vision fails it throws, keeping what it read
    /// before, and the next build reads those photos again.
    public static func build(_ f: MboxFile, _ metas: [MessageMeta], kind: Kind = .body, photos: Bool = true, scans: Bool = true,
                             recognize: @escaping @Sendable (CGImage) throws -> String? = { try MimePart.recognize($0) },
                             progress: ((Double) -> Void)? = nil,
                             isCancelled: @escaping @Sendable () -> Bool = { false }) throws -> BodyIndex? {
        let stamp = try IndexStore.fileStamp(f.url)
        let final = try url(for: f, kind)
        // Text in images takes minutes: it resumes where it stopped (`.partial` plus its offsets), and only the app builds it.
        // Other kinds take seconds and are unique per build: the app, the `mbox` CLI and tests may build them at once.
        let resumable = kind == .images
        let tmp = final.appendingPathExtension(resumable ? "partial" : UUID().uuidString + ".tmp")
        let offsetsFile = tmp.appendingPathExtension("offsets")
        try FileManager.default.createDirectory(at: IndexStore.directory, withIntermediateDirectories: true)
        var offsets = [0], pos = 0, start = 0
        if resumable, let saved = resumePoint(tmp, offsetsFile, max: metas.count) {
            (offsets, pos, start) = (saved, saved.last!, saved.count - 1)
        } else {
            FileManager.default.createFile(atPath: tmp.path, contents: nil)
            FileManager.default.createFile(atPath: offsetsFile.path, contents: nil)
        }
        let h = try FileHandle(forWritingTo: tmp)
        try h.truncate(atOffset: UInt64(pos))   // drops text written after the last saved offsets
        let oh = try FileHandle(forWritingTo: offsetsFile)
        try oh.truncate(atOffset: UInt64(8 * offsets.count))   // a fresh start: extends to one zero offset
        var ok = false
        defer {
            try? h.close(); try? oh.close()
            if !ok && !resumable { try? FileManager.default.removeItem(at: tmp) }
            if ok || !resumable { try? FileManager.default.removeItem(at: offsetsFile) }
        }
        // Text recognition is heavy: half the cores, so the rest of the Mac (and the app) stay responsive.
        let workers = kind == .images ? max(1, ProcessInfo.processInfo.activeProcessorCount / 4) : Int.max
        let batch = kind == .images ? 32 : 256   // images: progress and resume points every few seconds
        while start < metas.count {
            if isCancelled() { return nil }
            while kind == .images, ProcessInfo.processInfo.isLowPowerModeEnabled, !isCancelled() { Thread.sleep(forTimeInterval: 2) }
            let end = min(start + batch, metas.count)
            let failure = OSAllocatedUnfairLock<Error?>(initialState: nil)
            var texts = [Data](repeating: Data(), count: end - start)
            texts.withUnsafeMutableBufferPointer { buf in
                let b = buf, s = start, n = end - start, w = min(workers, n)
                DispatchQueue.concurrentPerform(iterations: w) { worker in
                    for i in stride(from: worker, to: n, by: w) {
                        if kind == .images, failure.withLock({ $0 != nil }) { return }
                        let m = metas[s + i]
                        if kind != .body && m.attachments.isEmpty { continue }   // nothing to read: skip the parse
                        // Per message: decoded photos, PDF pages and Vision buffers are autoreleased, and a worker
                        // otherwise holds every one of its batch until it ends (S-099's memory peak).
                        autoreleasepool {
                            let msg = ParsedMessage(data: f.rawMessage(m), forDisplay: false)
                            let text: String
                            switch kind {
                            case .body: text = msg.searchText
                            case .attachments: text = msg.attachmentText
                            case .images:
                                do { text = try msg.recognizedText(photos: photos, scans: scans, recognize) } catch { return failure.withLock { $0 = error } }
                            }
                            b[i] = Data(MboxSearch.normalize(text).utf8.prefix(maxPerMessage))
                        }
                    }
                }
            }
            if let error = failure.withLock({ $0 }) { throw error }   // before this batch is saved: it is read again next time
            var blob = Data(), saved = Data()
            for t in texts {
                blob.append(t); pos += t.count; offsets.append(pos)
                withUnsafeBytes(of: UInt64(pos).littleEndian) { saved.append(contentsOf: $0) }
            }
            try h.write(contentsOf: blob)
            if resumable { try oh.write(contentsOf: saved) }   // after the text: a crash between the two loses one batch
            start = end
            progress?(Double(start) / Double(metas.count))
        }
        var trailer = Data()
        func put(_ v: UInt64) { withUnsafeBytes(of: v.littleEndian) { trailer.append(contentsOf: $0) } }
        offsets.forEach { put(UInt64($0)) }
        put(UInt64(metas.count)); put(UInt64(stamp.size)); put(stamp.mtime.bitPattern); put(version); put(magic)
        try h.write(contentsOf: trailer)
        try h.close()
        guard rename(tmp.path, final.path) == 0 else { throw CocoaError(.fileWriteUnknown) }   // atomic: readers see old or new
        ok = true
        return load(for: f, expectedCount: metas.count, kind: kind)
    }

    /// Offsets saved by an interrupted build, if they fit the partial text file and this mailbox.
    static func resumePoint(_ tmp: URL, _ offsetsFile: URL, max: Int) -> [Int]? {
        guard let d = try? Data(contentsOf: offsetsFile), d.count >= 8, d.count % 8 == 0,
              let size = (try? FileManager.default.attributesOfItem(atPath: tmp.path))?[.size] as? Int else { return nil }
        let offsets = stride(from: 0, to: d.count, by: 8).map { i in
            Int(d.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: i, as: UInt64.self)) })
        }
        guard offsets.first == 0, offsets.count - 1 <= max, let last = offsets.last, last <= size,
              zip(offsets, offsets.dropFirst()).allSatisfy({ $0 <= $1 }) else { return nil }
        return offsets
    }

    /// Hits for one of `SearchQuery.textTerms`: a plain word in message, attachment or image text; an `attachment:` word
    /// (`SearchQuery.attachmentPrefix`) in attachment and image text only.
    public static func matches(_ key: String, body: BodyIndex?, attachments: BodyIndex?, images: BodyIndex? = nil) -> Set<Int> {
        if key.hasPrefix(SearchQuery.attachmentPrefix) {
            let k = String(key.dropFirst())
            return (attachments?.matches(k) ?? []).union(images?.matches(k) ?? [])
        }
        return (body?.matches(key) ?? []).union(attachments?.matches(key) ?? []).union(images?.matches(key) ?? [])
    }

    /// IDs of messages whose body contains the query (pass it through MboxSearch.normalize).
    public func matches(_ normalizedQuery: String) -> Set<Int> {
        let needle = Array(normalizedQuery.utf8)
        guard !needle.isEmpty else { return [] }
        var hit = [Bool](repeating: false, count: count)
        data.withUnsafeBytes { raw in
            guard let p = raw.baseAddress else { return }
            hit.withUnsafeMutableBufferPointer { buf in
                let b = buf, n = count, chunk = 512
                DispatchQueue.concurrentPerform(iterations: (n + chunk - 1) / chunk) { c in   // all cores
                    for i in c * chunk ..< min((c + 1) * chunk, n) {
                        let s = offsets[i], len = offsets[i + 1] - s
                        b[i] = len >= needle.count && memmem(p + s, len, needle, needle.count) != nil
                    }
                }
            }
        }
        return Set(hit.indices.filter { hit[$0] })
    }
}

extension MboxSearch {
    /// Folded (case, accents, width) with whitespace runs collapsed to one space.
    /// ASCII words are folded byte by byte (most mail text); only runs of words with other letters pay for `fold`.
    public static func normalize(_ s: String) -> String {
        func isSpace(_ c: UInt8) -> Bool { c == 32 || (c >= 9 && c <= 13) }
        var s = s
        return s.withUTF8 { b in
            var out: [UInt8] = []
            out.reserveCapacity(b.count)
            func wordEnd(_ from: Int) -> (end: Int, ascii: Bool) {
                var j = from, high: UInt8 = 0
                while j < b.count, !isSpace(b[j]) { high |= b[j]; j += 1 }
                return (j, high < 128)
            }
            var i = 0
            while i < b.count {
                if isSpace(b[i]) { i += 1; continue }
                var (end, ascii) = wordEnd(i)
                if ascii {
                    if !out.isEmpty { out.append(32) }
                    for c in b[i ..< end] { out.append(c >= 65 && c <= 90 ? c | 32 : c) }
                } else {
                    // Up to the next ASCII word, with the space before: a combining mark after a space belongs to it.
                    while end < b.count {
                        var next = end
                        while next < b.count, isSpace(b[next]) { next += 1 }
                        let word = wordEnd(next)
                        if word.ascii { break }
                        end = word.end
                    }
                    let text = normalizeAny(String(decoding: b[max(0, i - 1) ..< end], as: UTF8.self))
                    if !text.isEmpty {
                        if !out.isEmpty { out.append(32) }
                        out.append(contentsOf: text.utf8)
                    }
                }
                i = end
            }
            return String(decoding: out, as: UTF8.self)
        }
    }

    /// `normalize` for any script, one Character at a time.
    static func normalizeAny(_ s: String) -> String {
        fold(s).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}

extension Exporter {
    /// Saves decoded attachments into `dir`, never overwriting existing files.
    @discardableResult
    public static func saveAttachments(_ parts: [MimePart], to dir: URL) throws -> [URL] {
        try parts.map { a in
            let url = uniqueURL(in: dir, name: a.displayName)
            try a.decodedData().write(to: url, options: .withoutOverwriting)
            return url
        }
    }
}

extension MIME {
    /// Display names from an address-list header ("A <a@x>, \"B, C\" <b@x>, d@x" -> ["A", "B, C", "d@x"]).
    public static func displayNames(_ list: String) -> [String] {
        addresses(list).map { $0.name.isEmpty ? $0.address : $0.name }
    }

    /// Name and address of each entry ("A <a@x>, d@x" -> [("A", "a@x"), ("", "d@x")]).
    public static func addresses(_ list: String) -> [(name: String, address: String)] {
        var items: [Substring] = [], start = list.startIndex, quoted = false, angle = false
        for i in list.utf8.indices {   // bytes, not Characters: runs for every header when a mailbox opens
            switch list.utf8[i] {
            case UInt8(ascii: "\""): quoted.toggle()
            case UInt8(ascii: "<") where !quoted: angle = true
            case UInt8(ascii: ">") where !quoted: angle = false
            case UInt8(ascii: ",") where !quoted && !angle:
                items.append(list[start ..< i])
                start = list.utf8.index(after: i)
            default: break
            }
        }
        items.append(list[start...])
        return items.compactMap { item in
            let t = item.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { return nil }
            if let lt = t.firstIndex(of: "<") {
                let name = decodeWords(String(t[..<lt])).trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t"))
                return (name, t[lt...].trimmingCharacters(in: CharacterSet(charactersIn: "<> ")))
            }
            return ("", decodeWords(t))
        }
    }
}
