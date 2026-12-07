import Foundation

/// Search text of every message (diacritic/case folded, whitespace collapsed), built once per mbox
/// and memory-mapped, so body search is a memmem over a few hundred MB instead of re-parsing 4 GB.
///
/// File layout: text bytes | offsets (count+1) u64 | count | size | mtime bits | version | magic
public final class BodyIndex: @unchecked Sendable {
    /// Message text (`.body`), or the text inside attachments (`.attachments`, S-074), each in its own file.
    public enum Kind: String, Sendable { case body, attachments = "atts" }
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
    public static func build(_ f: MboxFile, _ metas: [MessageMeta], kind: Kind = .body, progress: ((Double) -> Void)? = nil,
                             isCancelled: @escaping @Sendable () -> Bool = { false }) throws -> BodyIndex? {
        let stamp = try IndexStore.fileStamp(f.url)
        let final = try url(for: f, kind)
        // Unique per build: the app, the `mbox` CLI and tests may build the same index at once (each its own file).
        let tmp = final.appendingPathExtension(UUID().uuidString + ".tmp")
        try FileManager.default.createDirectory(at: IndexStore.directory, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: tmp.path, contents: nil)
        let h = try FileHandle(forWritingTo: tmp)
        var ok = false
        defer {
            try? h.close()
            if !ok { try? FileManager.default.removeItem(at: tmp) }
        }
        var offsets = [0], pos = 0, start = 0
        while start < metas.count {
            if isCancelled() { return nil }
            let end = min(start + 256, metas.count)
            var texts = [Data](repeating: Data(), count: end - start)
            texts.withUnsafeMutableBufferPointer { buf in
                let b = buf, s = start
                DispatchQueue.concurrentPerform(iterations: end - start) { i in
                    let m = metas[s + i]
                    if kind == .attachments && m.attachments.isEmpty { return }   // nothing to read: skip the parse
                    let msg = ParsedMessage(data: f.rawMessage(m), forDisplay: false)
                    let text = kind == .body ? msg.searchText : msg.attachmentText
                    b[i] = Data(MboxSearch.normalize(text).utf8.prefix(maxPerMessage))
                }
            }
            var blob = Data()
            for t in texts { blob.append(t); pos += t.count; offsets.append(pos) }
            try h.write(contentsOf: blob)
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

    /// Hits for one of `SearchQuery.textTerms`: a plain word in message or attachment text; an `attachment:` word
    /// (`SearchQuery.attachmentPrefix`) in attachment text only.
    public static func matches(_ key: String, body: BodyIndex?, attachments: BodyIndex?) -> Set<Int> {
        if key.hasPrefix(SearchQuery.attachmentPrefix) { return attachments?.matches(String(key.dropFirst())) ?? [] }
        return (body?.matches(key) ?? []).union(attachments?.matches(key) ?? [])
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
    public static func normalize(_ s: String) -> String {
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
        var items: [String] = [], cur = "", quoted = false, angle = false
        for ch in list {
            if ch == "\"" { quoted.toggle() }
            if ch == "<" && !quoted { angle = true }
            if ch == ">" && !quoted { angle = false }
            if ch == "," && !quoted && !angle { items.append(cur); cur = "" } else { cur.append(ch) }
        }
        items.append(cur)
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
