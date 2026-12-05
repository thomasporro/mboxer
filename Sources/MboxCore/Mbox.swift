import Foundation

typealias BytePtr = UnsafePointer<UInt8>

public struct MessageMeta: Codable, Identifiable, Hashable, Sendable {
    public var id: Int          // position in file order
    public var offset: Int      // first byte after the "From " separator line
    public var length: Int
    public var date: Date?
    public var from: String
    public var subject: String
    public var labels: [String]
    public var failed: Bool
    /// Conversation key: Gmail's X-GM-THRID, else the thread root from References / In-Reply-To, else this message.
    public var thread: String = ""
    /// Sender's display name (or address when there is no name).
    public var sender: String = ""
    /// To, Cc and Bcc, decoded.
    public var to: String = ""
    /// Attachment file names (from filename= parameters).
    public var attachments: [String] = []
}

public struct MboxIndex: Codable, Sendable {
    public static let currentVersion = 4  // 2: MessageMeta.thread, 3: MessageMeta.sender, 4: to, attachments
    public var version: Int
    public var path: String
    public var size: Int
    public var mtime: Double
    public var messages: [MessageMeta]
    public var failedCount: Int { messages.reduce(0) { $0 + ($1.failed ? 1 : 0) } }
}

/// Read-only, memory-mapped mbox. The file is never written.
public final class MboxFile: @unchecked Sendable {
    public let url: URL
    public let data: Data

    public init(url: URL) throws {
        self.url = url
        data = try Data(contentsOf: url, options: .alwaysMapped)
    }

    /// Raw RFC 822 bytes of one message, with mboxrd ">From " quoting undone.
    public func rawMessage(_ m: MessageMeta) -> Data {
        let end = min(m.offset + m.length, data.count)
        return unescapeFromLines(data.subdata(in: min(m.offset, end) ..< end))
    }
}

func unescapeFromLines(_ d: Data) -> Data {
    guard d.range(of: Data(">From ".utf8)) != nil else { return d }
    let b = [UInt8](d)
    var out = Data(capacity: b.count)
    var lineStart = true
    var i = 0
    while i < b.count {
        if lineStart && b[i] == 62 {
            var j = i
            while j < b.count && b[j] == 62 { j += 1 }
            if j + 5 <= b.count && b[j ..< j + 5].elementsEqual("From ".utf8) {
                out.append(contentsOf: b[(i + 1) ..< j])
                i = j
                lineStart = false
                continue
            }
        }
        out.append(b[i])
        lineStart = b[i] == 10
        i += 1
    }
    return out
}

func offset(_ base: BytePtr, _ p: UnsafeMutableRawPointer) -> Int {
    UnsafeRawPointer(base).distance(to: UnsafeRawPointer(p))
}

/// Finds the blank line ending a header block in [start, end). Returns (headerEnd, bodyStart).
func findHeaderEnd(_ p: BytePtr, _ start: Int, _ end: Int) -> (Int, Int)? {
    var i = start
    while i < end {
        if p[i] == 10 { return (i, i + 1) }
        if p[i] == 13 && i + 1 < end && p[i + 1] == 10 { return (i, i + 2) }
        guard let nl = memchr(p + i, 10, end - i) else { return nil }
        i = offset(p, nl) + 1
    }
    return nil
}

func headerString(_ p: BytePtr, _ start: Int, _ end: Int) -> String {
    let buf = UnsafeBufferPointer(start: p + start, count: max(0, end - start))
    return String(bytes: buf, encoding: .utf8) ?? String(bytes: buf, encoding: .isoLatin1) ?? ""
}

public enum MboxScanner {
    static func isAlpha(_ c: UInt8) -> Bool { (c >= 65 && c <= 90) || (c >= 97 && c <= 122) }

    /// "From <token> <Ddd> <Mmm> ..." — stricter than a bare "From " so unquoted body lines don't split messages.
    static func isFromLine(_ p: BytePtr, _ at: Int, _ n: Int) -> Bool {
        guard at + 5 < n, p[at] == 70, p[at + 1] == 114, p[at + 2] == 111, p[at + 3] == 109, p[at + 4] == 32 else { return false }
        var i = at + 5
        let tok = i
        while i < n, p[i] != 32, p[i] != 10 { i += 1 }
        guard i > tok, i + 8 < n, p[i] == 32 else { return false }
        return isAlpha(p[i + 1]) && isAlpha(p[i + 2]) && isAlpha(p[i + 3]) && p[i + 4] == 32
            && isAlpha(p[i + 5]) && isAlpha(p[i + 6]) && isAlpha(p[i + 7])
    }

    /// Returns [] when cancelled; callers check `isCancelled` again before trusting the result.
    /// `progress` gets the fraction done and how many messages were found so far.
    public static func scan(_ data: Data, progress: ((Double, Int) -> Void)? = nil,
                            isCancelled: () -> Bool = { false }) -> [MessageMeta] {
        data.withUnsafeBytes { raw -> [MessageMeta] in
            let n = raw.count
            guard n > 0, let p = raw.bindMemory(to: UInt8.self).baseAddress else { return [] }
            var starts: [Int] = []
            if isFromLine(p, 0, n) { starts.append(0) }
            let needle = Array("\nFrom ".utf8)
            var pos = 0, lastReport = 0
            while pos < n, let hit = memmem(p + pos, n - pos, needle, needle.count) {
                let at = offset(p, hit) + 1
                if isFromLine(p, at, n) { starts.append(at) }
                pos = at
                if pos - lastReport > 16 << 20 {
                    if isCancelled() { return [] }
                    lastReport = pos
                    progress?(Double(pos) / Double(n) * 0.7, starts.count)
                }
            }
            var out: [MessageMeta] = []
            out.reserveCapacity(starts.count)
            for (k, s) in starts.enumerated() {
                let lineEnd = memchr(p + s, 10, n - s).map { offset(p, $0) } ?? n
                var fromLineEnd = lineEnd
                if fromLineEnd > s, p[fromLineEnd - 1] == 13 { fromLineEnd -= 1 }
                let fromLine = headerString(p, s, fromLineEnd)
                let msgStart = min(lineEnd + 1, n)
                var msgEnd = k + 1 < starts.count ? starts[k + 1] - 1 : n   // drop the separator's newline
                if k + 1 < starts.count, msgEnd > msgStart, p[msgEnd - 1] == 13 { msgEnd -= 1 }
                msgEnd = max(msgEnd, msgStart)
                out.append(meta(id: k, p, msgStart, msgEnd, fromLine: fromLine))
                if k % 500 == 0 {
                    if isCancelled() { return [] }
                    progress?(0.7 + 0.3 * Double(k) / Double(starts.count), starts.count)
                }
            }
            progress?(1, starts.count)
            return out
        }
    }

    static func meta(id: Int, _ p: BytePtr, _ start: Int, _ end: Int, fromLine: String) -> MessageMeta {
        let cap = min(end, start + (1 << 20))
        let he = findHeaderEnd(p, start, cap)
        let headers = MIME.parseHeaders(headerString(p, start, he?.0 ?? cap))
        func get(_ name: String) -> String? { headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value }
        let failed = headers.isEmpty || (he == nil && end > cap)
        let date = MIME.parseDate(get("Date")) ?? MIME.parseDate(fromLine.split(separator: " ", maxSplits: 2).dropFirst(2).first.map(String.init))
        return MessageMeta(id: id, offset: start, length: end - start, date: date,
                           from: MIME.decodeWords(get("From") ?? ""),
                           subject: MIME.decodeWords(get("Subject") ?? ""),
                           labels: MIME.parseLabels(get("X-Gmail-Labels")),
                           failed: failed,
                           thread: threadKey(get, id: id),
                           sender: MIME.displayNames(get("From") ?? "").first ?? "",
                           to: ["To", "Cc", "Bcc"].compactMap { get($0).map(MIME.decodeWords) }.joined(separator: ", "),
                           attachments: attachmentNames(p, start, end))
    }

    /// File names from every filename= / filename*= parameter in the message.
    /// shortcut: parts named only by Content-Type name= are missed; parse the MIME tree if that matters.
    static func attachmentNames(_ p: BytePtr, _ start: Int, _ end: Int) -> [String] {
        let needle = Array("ilename".utf8)
        var out: [String] = [], pos = start
        while pos < end, out.count < 50, let hit = memmem(p + pos, end - pos, needle, needle.count) {
            let at = offset(p, hit)
            pos = at + needle.count
            guard at > start, p[at - 1] | 0x20 == UInt8(ascii: "f") else { continue }
            var i = pos, extended = false
            if i < end, p[i] == UInt8(ascii: "*") {   // RFC 2231: filename*=utf-8''… or filename*0*=…
                extended = true
                while i < end, p[i] != UInt8(ascii: "="), p[i] != 10, i - pos < 8 { i += 1 }
            }
            guard i < end, p[i] == UInt8(ascii: "=") else { continue }
            i += 1
            var j = i
            if j < end, p[j] == 34 {
                j += 1; i = j
                while j < end, p[j] != 34, p[j] != 10 { j += 1 }
            } else {
                while j < end, p[j] != 59, p[j] != 10, p[j] != 13, p[j] != 32, p[j] != 9 { j += 1 }
            }
            var name = headerString(p, i, j)
            if extended, let q = name.range(of: "''") { name = String(name[q.upperBound...]).removingPercentEncoding ?? name }
            name = MIME.decodeWords(name).trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, !out.contains(name) { out.append(name) }
        }
        return out
    }

    /// shortcut: without X-GM-THRID, a reply that has only In-Reply-To (no References) to a non-root
    /// message starts its own group; full JWZ threading would fix that if non-Gmail mailboxes matter.
    static func threadKey(_ get: (String) -> String?, id: Int) -> String {
        if let t = get("X-GM-THRID")?.trimmingCharacters(in: .whitespaces), !t.isEmpty { return "gm:" + t }
        func firstID(_ s: String?) -> String? {
            guard let s, let a = s.firstIndex(of: "<"), let b = s[a...].firstIndex(of: ">") else { return nil }
            return s[a...b].lowercased()
        }
        return firstID(get("References")) ?? firstID(get("In-Reply-To")) ?? firstID(get("Message-ID")) ?? "#\(id)"
    }
}

public enum IndexStore {
    public static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MboxViewer/Indexes", isDirectory: true)
    }

    static func cacheURL(for path: String) -> URL {
        var h: UInt64 = 0xcbf29ce484222325
        for b in path.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return directory.appendingPathComponent(String(h, radix: 16) + ".json")
    }

    static func fileStamp(_ url: URL) throws -> (size: Int, mtime: Double) {
        let a = try FileManager.default.attributesOfItem(atPath: url.path)
        return ((a[.size] as? NSNumber)?.intValue ?? 0, (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
    }

    /// Returns a cached index if the file is unchanged, otherwise scans once and saves the index.
    public static func loadOrBuild(_ f: MboxFile, progress: ((Double, Int) -> Void)? = nil,
                                   isCancelled: () -> Bool = { false }) throws -> (index: MboxIndex, cached: Bool) {
        let path = f.url.resolvingSymlinksInPath().path
        let stamp = try fileStamp(f.url)
        let cache = cacheURL(for: path)
        if let d = try? Data(contentsOf: cache), let idx = try? JSONDecoder().decode(MboxIndex.self, from: d),
           idx.version == MboxIndex.currentVersion, idx.path == path, idx.size == stamp.size, idx.mtime == stamp.mtime {
            return (idx, true)
        }
        let idx = MboxIndex(version: MboxIndex.currentVersion, path: path, size: stamp.size, mtime: stamp.mtime,
                            messages: MboxScanner.scan(f.data, progress: progress, isCancelled: isCancelled))
        if isCancelled() { throw CancellationError() }   // never cache a partial scan
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(idx).write(to: cache, options: .atomic)  // a failed cache write only costs a rescan
        return (idx, false)
    }
}

public enum MboxSearch {
    public static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    public static func headerKey(_ m: MessageMeta) -> String { fold(m.from + "\n" + m.subject) }

    /// IDs of messages whose decoded body text contains the folded query. Runs on all cores.
    public static func bodyMatches(_ f: MboxFile, _ metas: [MessageMeta], foldedQuery q: String,
                                   isCancelled: @escaping @Sendable () -> Bool = { false }) -> Set<Int> {
        var hits = [Bool](repeating: false, count: metas.count)
        hits.withUnsafeMutableBufferPointer { buf in
            let b = buf
            DispatchQueue.concurrentPerform(iterations: metas.count) { i in
                if isCancelled() { return }
                let msg = ParsedMessage(data: f.rawMessage(metas[i]), forDisplay: false)
                b[i] = fold(msg.searchText).contains(q)
            }
        }
        return Set(metas.indices.filter { hits[$0] }.map { metas[$0].id })
    }
}

public enum Exporter {
    static let nameDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HHmm"
        return f
    }()

    public static func safeName(_ s: String, fallback: String = "untitled") -> String {
        let bad = Set("/:\\?*\"<>|\n\r\t")
        let cleaned = String(s.map { bad.contains($0) ? "_" : $0 }.prefix(100)).trimmingCharacters(in: .whitespaces)
        let noDot = cleaned.drop { $0 == "." }
        return noDot.isEmpty ? fallback : String(noDot)
    }

    public static func uniqueURL(in dir: URL, name: String) -> URL {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var url = dir.appendingPathComponent(name)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent(ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)")
            n += 1
        }
        return url
    }

    public static func emlName(_ m: MessageMeta) -> String {
        let d = m.date.map { nameDate.string(from: $0) } ?? "undated"
        return safeName("\(d) \(m.subject.isEmpty ? "no subject" : m.subject)") + ".eml"
    }

    /// Writes one .eml per message; never overwrites existing files.
    @discardableResult
    public static func export(_ f: MboxFile, _ metas: [MessageMeta], to dir: URL) throws -> [URL] {
        try metas.map { m in
            let url = uniqueURL(in: dir, name: emlName(m))
            try f.rawMessage(m).write(to: url, options: .withoutOverwriting)
            return url
        }
    }
}
