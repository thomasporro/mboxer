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
    /// The mailing list it came from (List-Id, "dev.example.org") and the app that wrote it ("Outlook"); S-154.
    public var list: String = ""
    public var mailer: String = ""
}

public struct MboxIndex: Sendable {
    public var path: String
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

    /// Raw RFC 822 bytes of one message, with mboxrd ">From " quoting undone. Usually a slice of the map, not a copy,
    /// so parsed parts (attachments) point into the file and cost no memory while held.
    public func rawMessage(_ m: MessageMeta) -> Data {
        let end = min(m.offset + m.length, data.count)
        return unescapeFromLines(data[min(m.offset, end) ..< end])
    }
}

func unescapeFromLines(_ d: Data) -> Data {
    let quoted = d.withUnsafeBytes { raw in
        raw.bindMemory(to: UInt8.self).baseAddress.flatMap { find(Array(">From ".utf8), rare: 0, $0, 0, raw.count) } != nil
    }
    guard quoted else { return d }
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

/// First `needle` in [from, end), or nil. `rare` is the index of a needle byte that base64 never holds (">", "-", space):
/// `memchr` for it passes over attachments, most of a mailbox, about 10x faster than `memmem`.
func find(_ needle: [UInt8], rare: Int, _ p: BytePtr, _ from: Int, _ end: Int) -> Int? {
    var i = from + rare
    while i < end, let hit = memchr(p + i, Int32(needle[rare]), end - i) {
        let at = offset(p, hit) - rare
        guard at + needle.count <= end else { return nil }
        if memcmp(p + at, needle, needle.count) == 0 { return at }
        i = at + rare + 1
    }
    return nil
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
    public static func scan(_ data: Data, sliceBytes: Int = 64 << 20, progress: ((Double, Int) -> Void)? = nil,
                            isCancelled: () -> Bool = { false }) -> [MessageMeta] {
        data.withUnsafeBytes { raw -> [MessageMeta] in
            let n = raw.count
            guard n > 0, let p = raw.bindMemory(to: UInt8.self).baseAddress else { return [] }
            // Message starts, in 64 MB slices on all cores (S-144: one thread took 3.3 s of a 3.9 GB cold open).
            // A slice owns the "\nFrom " hits whose newline falls inside it, so a hit across a slice edge is found once.
            let needle = Array("\nFrom ".utf8)
            let slice = max(1, sliceBytes), slices = (n + slice - 1) / slice
            var found = [[Int]](repeating: [], count: slices)
            var sliceDone = 0
            for group in stride(from: 0, to: slices, by: 16) {
                if isCancelled() { return [] }
                let count = min(16, slices - group)
                found.withUnsafeMutableBufferPointer { buf in
                    let b = buf
                    DispatchQueue.concurrentPerform(iterations: count) { k in
                        let a = (group + k) * slice, e = min(n, a + slice)
                        var hits: [Int] = [], pos = a
                        while pos < e, let hit = find(needle, rare: 5, p, pos, min(n, e + needle.count - 1)) {
                            let at = hit + 1
                            if isFromLine(p, at, n) { hits.append(at) }
                            pos = at
                        }
                        b[group + k] = hits
                    }
                }
                sliceDone += count
                progress?(Double(sliceDone) / Double(slices) * 0.7, found.reduce(0) { $0 + $1.count })
            }
            let starts = (isFromLine(p, 0, n) ? [0] : []) + found.joined()
            func metaAt(_ k: Int) -> (MessageMeta, ThreadLink) {
                let s = starts[k]
                let lineEnd = memchr(p + s, 10, n - s).map { offset(p, $0) } ?? n
                var fromLineEnd = lineEnd
                if fromLineEnd > s, p[fromLineEnd - 1] == 13 { fromLineEnd -= 1 }
                let fromLine = headerString(p, s, fromLineEnd)
                let msgStart = min(lineEnd + 1, n)
                var msgEnd = k + 1 < starts.count ? starts[k + 1] - 1 : n   // drop the separator's newline
                if k + 1 < starts.count, msgEnd > msgStart, p[msgEnd - 1] == 13 { msgEnd -= 1 }
                msgEnd = max(msgEnd, msgStart)
                return meta(id: k, p, msgStart, msgEnd, fromLine: fromLine)
            }
            // Headers and attachment names per message, on all cores, in chunks so cancel and progress stay responsive.
            var out = [(MessageMeta, ThreadLink)?](repeating: nil, count: starts.count)
            var done = 0
            while done < starts.count {
                if isCancelled() { return [] }
                let chunk = min(1024, starts.count - done), base = done
                out.withUnsafeMutableBufferPointer { buf in
                    let b = buf
                    DispatchQueue.concurrentPerform(iterations: chunk) { b[base + $0] = metaAt(base + $0) }
                }
                done += chunk
                progress?(0.7 + 0.3 * Double(done) / Double(starts.count), starts.count)
            }
            var metas = out.map { $0!.0 }
            linkThreads(&metas, out.map { $0!.1 })
            return metas
        }
    }

    /// A message's own Message-ID, and the message it answers when In-Reply-To is its only link (no thread id, no References).
    struct ThreadLink { var own: String?, inReplyTo: String? }

    /// A reply linked only by In-Reply-To joins the conversation of the message it answers, found by following parents
    /// to one that has References or none (S-060). Its own key (the parent's id) stays when the parent isn't in the mailbox.
    static func linkThreads(_ ms: inout [MessageMeta], _ links: [ThreadLink]) {
        guard links.contains(where: { $0.inReplyTo != nil }) else { return }
        var byID: [String: Int] = [:]
        for (i, l) in links.enumerated() { if let o = l.own, byID[o] == nil { byID[o] = i } }
        let before = ms
        func root(_ i: Int, _ depth: Int) -> String {
            guard depth < 200, let p = links[i].inReplyTo, let j = byID[p], j != i else { return before[i].thread }
            return root(j, depth + 1)
        }
        for i in ms.indices where links[i].inReplyTo != nil { ms[i].thread = root(i, 0) }
    }

    static func meta(id: Int, _ p: BytePtr, _ start: Int, _ end: Int, fromLine: String) -> (MessageMeta, ThreadLink) {
        let cap = min(end, start + (1 << 20))
        let he = findHeaderEnd(p, start, cap)
        let headers = MIME.parseHeaders(headerString(p, start, he?.0 ?? cap))
        func get(_ name: String) -> String? { headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value }
        let failed = headers.isEmpty || (he == nil && end > cap)
        let date = MIME.parseDate(get("Date")) ?? MIME.parseDate(fromLine.split(separator: " ", maxSplits: 2).dropFirst(2).first.map(String.init))
        let meta = MessageMeta(id: id, offset: start, length: end - start, date: date,
                           from: MIME.decodeWords(get("From") ?? ""),
                           subject: MIME.decodeWords(get("Subject") ?? ""),
                           labels: MIME.parseLabels(get("X-Gmail-Labels")) + MailFlags.labels(get),   // Gmail's, or Thunderbird/Status flags
                           failed: failed,
                           thread: threadKey(get, id: id),
                           sender: MIME.displayNames(get("From") ?? "").first ?? "",
                           to: ["To", "Cc", "Bcc"].compactMap { get($0).map(MIME.decodeWords) }.joined(separator: ", "),
                           attachments: attachmentNames(p, start, end),
                           list: MailStats.listID(get("List-Id")), mailer: MailStats.app(get("X-Mailer") ?? get("User-Agent")))
        return (meta, threadLink(get))
    }

    /// File names from every filename= / filename*= parameter in the message, and from Content-Type name= / name*= when a
    /// part has no filename (S-063); inline images (a Content-ID and no "attachment") are left out, as the reader shows them.
    static func attachmentNames(_ p: BytePtr, _ start: Int, _ end: Int) -> [String] {
        // One pass (S-144) over "=", which base64 holds only at its end, for "name=", "name*=" and "name*0*=" before it.
        // "name" after "[Ff]ile" is a filename. Filenames still come before name= values.
        var files: [String] = [], names: [String] = []
        func add(_ v: String, _ list: inout [String]) { if !v.isEmpty, !list.contains(v) { list.append(v) } }
        func isName(_ i: Int) -> Bool { i >= start && p[i] == 110 && p[i + 1] == 97 && p[i + 2] == 109 && p[i + 3] == 101 }
        var next = start
        while next < end, files.count < 50, let hit = memchr(p + next, 61, end - next) {
            let equals = offset(p, hit)
            next = equals + 1
            var pos = equals   // just after "name"
            if !isName(pos - 4) {
                repeat { pos -= 1 } while pos > start && equals - pos < 8 && p[pos] != 61 && p[pos] != 10 && !(p[pos] == 42 && isName(pos - 4))
                guard pos > start, p[pos] == 42, isName(pos - 4) else { continue }
            }
            let at = pos - 4
            if at - 3 > start, p[at - 3] == 105, p[at - 2] == 108, p[at - 1] == 101, p[at - 4] | 0x20 == UInt8(ascii: "f") {
                if let v = paramValue(p, pos, start, end, key: "filename") { add(v, &files) }
                continue
            }
            guard at > start, names.count < 50 else { continue }
            let before = p[at - 1]   // "; name=" or a folded "\tname=", never "filename=" or "<input name="
            guard before == 59 || before == 32 || before == 9, pos < end, p[pos] == 61 || p[pos] == 42,
                  isNameParam(p, at, start, end) else { continue }
            if let v = paramValue(p, pos, start, end, key: "name") { add(v, &names) }
        }
        for v in names where files.count < 50 && !files.contains(v) { files.append(v) }
        return files
    }

    static func isDigit(_ c: UInt8) -> Bool { c >= 48 && c <= 57 }

    /// The value after `name` / `filename` at `pos` ("=" or RFC 2231 "*=" / "*0*="), decoded. A value split into
    /// RFC 2231 continuations (`*0*=`, `*1*=`, …) is read once, at `*0`, from the whole unfolded header.
    static func paramValue(_ p: BytePtr, _ pos: Int, _ start: Int, _ end: Int, key: String) -> String? {
        if pos + 1 < end, p[pos] == UInt8(ascii: "*"), isDigit(p[pos + 1]) {
            guard p[pos + 1] == 48, pos + 2 < end, !isDigit(p[pos + 2]) else { return nil }
            return MIME.parseParams(headerLine(p, pos, start, end)).1[key].map(MIME.decodeWords)
                .map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        var i = pos, extended = false
        if i < end, p[i] == UInt8(ascii: "*") {   // RFC 2231: name*=utf-8''…
            extended = true
            while i < end, p[i] != UInt8(ascii: "="), p[i] != 10, i - pos < 8 { i += 1 }
        }
        guard i < end, p[i] == UInt8(ascii: "=") else { return nil }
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
        return name.isEmpty ? nil : name
    }

    static func lineStart(_ p: BytePtr, _ i: Int, _ start: Int) -> Int {
        var k = i
        while k > start, p[k - 1] != 10 { k -= 1 }
        return k
    }

    /// First line of the header that holds `at`, following folded lines back.
    static func headerStart(_ p: BytePtr, _ at: Int, _ start: Int) -> Int {
        var line = lineStart(p, at, start)
        for _ in 0 ..< 10 where line > start && (p[line] == 32 || p[line] == 9) { line = lineStart(p, line - 1, start) }
        return line
    }

    /// The header value that holds `at`, unfolded, without its name ("attachment; filename*0*=…; filename*1*=…").
    static func headerLine(_ p: BytePtr, _ at: Int, _ start: Int, _ end: Int) -> String {
        let a = headerStart(p, at, start)
        var b = at
        while b < end, b - a < 4096 {
            while b < end, p[b] != 10 { b += 1 }
            guard b + 1 < end, p[b + 1] == 32 || p[b + 1] == 9 else { break }
            b += 1
        }
        return MIME.parseHeaders(headerString(p, a, b)).first?.value ?? ""
    }

    /// Whether the `name` at `at` is a parameter of a Content-Type header (following folded lines back), in a part that is
    /// not an inline image and has no filename of its own (the filename wins when both are given).
    static func isNameParam(_ p: BytePtr, _ at: Int, _ start: Int, _ end: Int) -> Bool {
        func lineStart(_ i: Int) -> Int { Self.lineStart(p, i, start) }
        let line = headerStart(p, at, start)
        let key = Array("content-type:".utf8)
        guard line + key.count <= end, (0 ..< key.count).allSatisfy({ p[line + $0] | 0x20 == key[$0] | 0x20 }) else { return false }
        // The part's header block: back and forward to blank lines (at most 4 KB each way).
        var a = line
        while a > start, line - a < 4096 {
            let prev = lineStart(a - 1), len = a - 1 - prev
            if len == 0 || (len == 1 && p[prev] == 13) { break }   // blank line
            a = prev
        }
        let limit = min(end, at + 4096)
        let b = [Array("\n\n".utf8), Array("\n\r\n".utf8)]
            .compactMap { n in memmem(p + at, limit - at, n, n.count).map { offset(p, $0) } }.min() ?? limit
        let block = headerString(p, a, b).lowercased()
        return !(block.contains("content-id:") && !block.contains("attachment")) && !block.contains("filename")
    }

    /// Gmail's thread id, else the first References id (the root), else In-Reply-To (resolved further by `linkThreads`),
    /// else the message's own id.
    static func threadKey(_ get: (String) -> String?, id: Int) -> String {
        if let t = get("X-GM-THRID")?.trimmingCharacters(in: .whitespaces), !t.isEmpty { return "gm:" + t }
        return firstID(get("References")) ?? firstID(get("In-Reply-To")) ?? firstID(get("Message-ID")) ?? "#\(id)"
    }

    static func threadLink(_ get: (String) -> String?) -> ThreadLink {
        let gm = get("X-GM-THRID")?.trimmingCharacters(in: .whitespaces).isEmpty == false
        return ThreadLink(own: firstID(get("Message-ID")),
                          inReplyTo: gm || firstID(get("References")) != nil ? nil : firstID(get("In-Reply-To")))
    }

    static func firstID(_ s: String?) -> String? {
        guard let s, let a = s.firstIndex(of: "<"), let b = s[a...].firstIndex(of: ">") else { return nil }
        return s[a...b].lowercased()
    }
}

public enum MboxSearch {
    public static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Whether folded `text` contains folded `word`, comparing UTF-8 bytes (~10x faster than `String.contains`).
    /// Same results for accents, case and width, which folding already removed; an emoji also matches its
    /// skin-tone variants. Both sides must come from `fold`/`normalize`.
    public static func contains(_ text: String, _ word: String) -> Bool {
        guard !word.isEmpty else { return text.contains(word) }
        let hit = text.utf8.withContiguousStorageIfAvailable { t in
            word.utf8.withContiguousStorageIfAvailable { w in
                t.count >= w.count && memmem(t.baseAddress, t.count, w.baseAddress, w.count) != nil
            }
        }
        return (hit ?? nil) ?? text.contains(word)   // bridged strings without contiguous UTF-8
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

    /// The export would replace the mailbox it reads from.
    public struct ReplacesOpenMailbox: LocalizedError {
        public var errorDescription: String? { String(localized: "This is the mailbox you are exporting from. Choose another name or folder.") }
    }

    /// Puts the file `write` makes at `url`. A file already there stays as it was until the new one is complete, so a
    /// cancelled or failed export (`write` returns false or throws) never costs it. Refuses to replace any of `sources`,
    /// or a folder that holds one (an Apple Mail export).
    public static func replacing(_ url: URL, sources: [URL], write: (URL) throws -> Bool) throws -> Bool {
        let fm = FileManager.default, url = url.resolvingSymlinksInPath()   // a link stays, and its file is replaced
        func id(_ u: URL) -> NSObject? { (try? u.resolvingSymlinksInPath().resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject }
        if let target = id(url) {
            for source in sources {
                var u = source.resolvingSymlinksInPath()
                while u.path != "/" {
                    if id(u) == target { throw ReplacesOpenMailbox() }
                    u.deleteLastPathComponent()
                }
            }
        }
        let dir = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? fm.removeItem(at: dir) }
        let new = dir.appendingPathComponent(url.lastPathComponent)
        guard try write(new) else { return false }
        if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: new) } else { try fm.moveItem(at: new, to: url) }
        return true
    }

    /// Writes the messages as one new mbox file (S-071): each message's stored bytes (">From " escapes kept) after its own
    /// "From " line, so Mail, Thunderbird and Mboxer read it with labels and flags. Never overwrites. `progress` gets
    /// the count written; when `cancelled` returns true the partial file is removed and the result is false.
    @discardableResult
    public static func writeMbox(_ f: MboxFile, _ metas: [MessageMeta], to url: URL,
                                 progress: (Int) -> Void = { _ in }, cancelled: () -> Bool = { false }) throws -> Bool {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: url.path]) }
        guard fm.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: url.path]) }
        let h = try FileHandle(forWritingTo: url)
        var done = false
        defer {
            try? h.close()
            if !done { try? fm.removeItem(at: url) }
        }
        let data = f.data
        for (i, m) in metas.enumerated() {
            if cancelled() { return false }
            // The separator line ends just before the message; walk back to its start.
            var start = m.offset - 1
            while start > 0, data[data.startIndex + start - 1] != 10 { start -= 1 }
            var chunk = m.offset > 0 ? Data(data[data.startIndex + max(start, 0) ..< data.startIndex + m.offset])
                : Data("From MAILER-DAEMON Thu Jan  1 00:00:00 1970\n".utf8)
            chunk.append(data[data.startIndex + m.offset ..< data.startIndex + min(m.offset + m.length, data.count)])
            chunk.append(contentsOf: chunk.last == 10 ? [10] : [10, 10])   // a blank line before the next "From " line
            try h.write(contentsOf: chunk)
            if i % 100 == 99 { progress(i + 1) }
        }
        progress(metas.count)
        done = true
        return true
    }

    /// The messages as a spreadsheet (S-072): one row each, RFC 4180 quoting, ISO 8601 dates, UTF-8 with a BOM so Excel
    /// reads accents.
    public static func csv(_ metas: [MessageMeta]) -> Data {
        func cell(_ s: String) -> String {
            s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
        }
        let iso = ISO8601DateFormatter()
        var out = "\u{FEFF}Date,From,To,Subject,Labels,Attachments,Size\r\n"
        for m in metas {
            out += [m.date.map(iso.string) ?? "", m.from, m.to, m.subject, m.labels.joined(separator: "; "),
                    m.attachments.joined(separator: "; "), String(m.length)].map(cell).joined(separator: ",") + "\r\n"
        }
        return Data(out.utf8)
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
