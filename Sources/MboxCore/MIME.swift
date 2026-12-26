import Foundation

public struct Header: Sendable, Hashable {
    public let name: String
    public let value: String
}

public struct MimePart: @unchecked Sendable {
    public let headers: [Header]
    public let body: Data
    public let parts: [MimePart]
    public let mimeType: String
    public let params: [String: String]

    public func header(_ name: String) -> String? {
        headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
    public var isMultipart: Bool { mimeType.hasPrefix("multipart/") }
    var disposition: (String, [String: String])? { header("Content-Disposition").map(MIME.parseParams) }
    public var filename: String? {
        (disposition?.1["filename"] ?? params["name"]).map(MIME.decodeWords).flatMap { $0.isEmpty ? nil : $0 }
    }
    public var isAttachment: Bool { disposition?.0 == "attachment" || filename != nil || mimeType == "message/rfc822" }
    public var isTNEF: Bool {
        mimeType == "application/ms-tnef" || mimeType == "application/vnd.ms-tnef"
            || filename?.lowercased() == "winmail.dat"
    }
    /// Detached digital signature (S/MIME or PGP); shown via `ParsedMessage.security`, not as an attachment chip.
    public var isSignature: Bool {
        mimeType == "application/pkcs7-signature"
            || mimeType == "application/x-pkcs7-signature"
            || mimeType == "application/pgp-signature"
    }
    public var contentID: String? {
        header("Content-ID")?.trimmingCharacters(in: CharacterSet(charactersIn: "<> \t"))
    }
    public var displayName: String {
        if let f = filename { return Exporter.safeName(f) }
        if mimeType == "message/rfc822" { return "message.eml" }
        let sub = mimeType.split(separator: "/").last.map(String.init) ?? "bin"
        return "attachment.\(sub)"
    }
    var transferEncoding: String { header("Content-Transfer-Encoding")?.trimmingCharacters(in: .whitespaces).lowercased() ?? "" }
    /// Size after transfer decoding, estimated without decoding.
    public var approximateSize: Int { transferEncoding == "base64" ? body.count * 3 / 4 : body.count }

    public func decodedData() -> Data {
        switch transferEncoding {
        case "base64": return MIME.base64(body)
        case "quoted-printable": return MIME.qp(body)
        default: return body
        }
    }
    public func decodedText() -> String { MIME.string(decodedData(), charset: params["charset"]) }

    public func walk(_ f: (MimePart) -> Void) {
        f(self)
        for p in parts { p.walk(f) }
    }
}

/// A message split into what the reader needs.
public struct ParsedMessage: @unchecked Sendable {
    public enum Security: Sendable, Equatable {
        case none
        case signed
        case encrypted
    }

    public let root: MimePart
    public let plainText: String?
    public let html: String?
    public let attachments: [MimePart]
    public let displayHTML: String?
    /// Positions in `attachments` of the pictures `displayHTML` shows in place; the others are listed as attachments.
    public let inlined: Set<Int>
    /// The shown HTML asks for pictures from the internet (blocked until the user loads them).
    public let hasRemoteImages: Bool
    /// Emails carried inside this one (message/rfc822 parts), parsed, up to `maxForwardDepth` levels deep.
    public let forwarded: [ParsedMessage]
    /// The invitation, cancellation or reply this email carries (text/calendar or an .ics attachment).
    public let event: CalendarEvent?
    /// Whether the message is digitally signed (`multipart/signed`) or encrypted (S/MIME enveloped or PGP).
    public let security: Security
    public static let maxForwardDepth = 3

    public init(data: Data, forDisplay: Bool = true, depth: Int = 0) {
        root = MIME.parse(data)
        var plain: MimePart?, htmlPart: MimePart?, calendar: MimePart?, att: [MimePart] = []
        var signed = false, encrypted = false
        root.walk { p in
            if p.mimeType == "multipart/encrypted" { encrypted = true }
            else if p.mimeType == "application/pkcs7-mime" || p.mimeType == "application/x-pkcs7-mime" {
                let st = p.params["smime-type"]?.lowercased()
                if st == nil || st == "enveloped-data" || st == "authenveloped-data" { encrypted = true }
            } else if p.mimeType == "multipart/signed" {
                signed = true
            }
            if p.isMultipart || p.isSignature { return }
            // An unnamed text/calendar part is the invitation's machine-readable copy: shown as the event, not as a chip.
            if p.mimeType == "text/calendar", !p.isAttachment { if calendar == nil { calendar = p } }
            else if p.isAttachment { att.append(p) }
            else if p.mimeType == "text/plain" { if plain == nil { plain = p } }
            else if p.mimeType == "text/html" { if htmlPart == nil { htmlPart = p } }
            else { att.append(p) }
        }
        security = encrypted ? .encrypted : signed ? .signed : .none
        if security == .encrypted {
            plainText = nil
            html = nil
            attachments = []
            displayHTML = nil
            inlined = []
            hasRemoteImages = false
            event = nil
            forwarded = []
            return
        }
        plainText = plain?.decodedText()
        html = htmlPart?.decodedText()
        // Outlook winmail.dat: unpack attached files so they show as ordinary attachments; keep formatting-only ones as-is.
        att = att.flatMap { p -> [MimePart] in
            guard p.isTNEF else { return [p] }
            let unpacked = TNEF.extract(p.decodedData())
            return unpacked.isEmpty ? [p] : unpacked.map(\.asMimePart)
        }
        attachments = att
        // Plain-text mail with pictures goes through the HTML view too, so images (and GIF animation) show.
        let hasImages = att.contains { $0.mimeType.hasPrefix("image/") }
        let source = html ?? (hasImages ? "<pre style=\"white-space:pre-wrap;font:13px -apple-system,sans-serif\">\(MIME.escapeHTML(plainText ?? "").replacingOccurrences(of: "cid:", with: "cid&#58;"))</pre>" : nil)   // text about a picture ("[cid:image001.png]") is not one
        let shown = forDisplay ? source.map { MIME.safeHTML($0, inline: att) } : nil
        displayHTML = shown?.html
        inlined = shown?.inlined ?? []
        // The source, not displayHTML: inlined images can make that hundreds of MB of base64 for the regex to crawl.
        hasRemoteImages = forDisplay && (html.map(MIME.hasRemoteImages) ?? false)
        let ics = calendar ?? att.first { $0.mimeType == "text/calendar" || $0.mimeType == "application/ics"
            || $0.filename?.lowercased().hasSuffix(".ics") == true }
        event = forDisplay ? ics.flatMap { CalendarEvent.parse($0.decodedText()) } : nil
        forwarded = depth < Self.maxForwardDepth
            ? att.filter { $0.mimeType == "message/rfc822" }.map { ParsedMessage(data: $0.decodedData(), forDisplay: forDisplay, depth: depth + 1) }
            : []
    }

    /// This email's attachments, then those of the emails it carries (depth first): what Save All saves,
    /// and what reader links index (`mboxer-open:<card>/<index>`).
    public var allAttachments: [MimePart] { attachments + forwarded.flatMap(\.allAttachments) }

    public func header(_ name: String) -> String? { root.header(name).map(MIME.decodeWords) }
    public var searchText: String { plainText ?? html.map(MIME.stripTags) ?? "" }
}

public enum MIME {
    // MARK: headers

    /// Unfolds header lines. Besides RFC 5322 folding (leading whitespace), Gmail Takeout folds
    /// encoded words with no leading whitespace ("=?UTF-8?Q?..." on its own line); those join directly.
    public static func parseHeaders(_ text: String) -> [Header] {
        var names: [String] = [], values: [String] = []
        for sub in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            let line = String(sub)
            if let f = line.first, f == " " || f == "\t" {
                if !values.isEmpty { values[values.count - 1] += line }
                continue
            }
            if line.hasPrefix("=?"), !values.isEmpty {
                values[values.count - 1] += line
                continue
            }
            if let c = line.firstIndex(of: ":") {
                let name = line[..<c]
                if !name.isEmpty, !name.contains(where: { $0 == " " || $0 == "\t" }) {
                    names.append(String(name))
                    values.append(String(line[line.index(after: c)...]).trimmingCharacters(in: .whitespaces))
                    continue
                }
            }
            if !values.isEmpty { values[values.count - 1] += " " + line }
        }
        return zip(names, values).map { Header(name: $0, value: $1.trimmingCharacters(in: .whitespaces)) }
    }

    static let encodedWord = try! NSRegularExpression(pattern: "=\\?([^?\\s]+)\\?([BbQq])\\?([^?\\s]*)\\?=")

    /// RFC 2047. Adjacent encoded words of the same charset are joined at byte level before decoding,
    /// so multi-byte characters split across words survive.
    public static func decodeWords(_ s: String) -> String {
        guard s.contains("=?") else { return s }
        let ns = s as NSString
        let matches = encodedWord.matches(in: s, range: NSRange(location: 0, length: ns.length))
        if matches.isEmpty { return s }
        var out = "", last = 0
        var pending = Data(), pendingCharset: String?
        func flush() {
            if let cs = pendingCharset { out += string(pending, charset: cs) }
            pending = Data(); pendingCharset = nil
        }
        for m in matches {
            let gap = ns.substring(with: NSRange(location: last, length: m.range.location - last))
            if !(pendingCharset != nil && gap.allSatisfy(\.isWhitespace)) { flush(); out += gap }
            let cs = String(ns.substring(with: m.range(at: 1)).split(separator: "*").first ?? "")
            let text = Data(ns.substring(with: m.range(at: 3)).utf8)
            let bytes = ns.substring(with: m.range(at: 2)).uppercased() == "B" ? base64(text) : qp(text, header: true)
            if let p = pendingCharset, p.lowercased() != cs.lowercased() { flush() }
            pendingCharset = cs
            pending.append(bytes)
            last = m.range.location + m.range.length
        }
        flush()
        return out + ns.substring(from: last)
    }

    /// Gmail labels: comma separated, quoted when they contain commas.
    public static func parseLabels(_ raw: String?) -> [String] {
        guard let raw else { return [] }
        var out: [String] = [], cur = "", quoted = false
        func add() {
            let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty, !out.contains(t) { out.append(t) }
            cur = ""
        }
        for ch in decodeWords(raw) {
            if ch == "\"" { quoted.toggle() } else if ch == "," && !quoted { add() } else { cur.append(ch) }
        }
        add()
        return out
    }

    static let dateFormatters: [DateFormatter] = [
        "EEE, d MMM yyyy HH:mm:ss Z", "d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm Z", "d MMM yyyy HH:mm Z",
        "EEE, d MMM yy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss", "EEE MMM d HH:mm:ss Z yyyy", "EEE MMM d HH:mm:ss yyyy",
    ].map { fmt in
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = fmt
        return f
    }

    public static func parseDate(_ raw: String?) -> Date? {
        guard var s = raw else { return nil }
        if let r = s.range(of: "(") { s = String(s[..<r.lowerBound]) }
        s = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for z in [" GMT", " UTC", " UT", " Z"] where s.hasSuffix(z) {
            s = String(s.dropLast(z.count)) + " +0000"
            break
        }
        if s.isEmpty { return nil }
        for f in dateFormatters { if let d = f.date(from: s) { return d } }
        return nil
    }

    // MARK: parameters

    static func splitQuoted(_ s: String, on sep: Character) -> [String] {
        var out: [String] = [], cur = "", quoted = false, escaped = false
        for ch in s {
            if escaped { cur.append(ch); escaped = false; continue }
            if ch == "\\" && quoted { escaped = true; cur.append(ch); continue }
            if ch == "\"" { quoted.toggle() }
            if ch == sep && !quoted { out.append(cur); cur = "" } else { cur.append(ch) }
        }
        out.append(cur)
        return out
    }

    static func unquote(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.count >= 2, t.hasPrefix("\""), t.hasSuffix("\"") {
            t = String(t.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"")
        }
        return t
    }

    static func percentBytes(_ s: String) -> Data {
        var out = Data(), it = Array(s.utf8)[...]
        while let c = it.popFirst() {
            if c == 37, it.count >= 2, let h = hex(it[it.startIndex]), let l = hex(it[it.startIndex + 1]) {
                out.append(h << 4 | l); it = it.dropFirst(2)
            } else { out.append(c) }
        }
        return out
    }

    /// "type/sub; a=b; c=\"d\"" with RFC 2231 extended and continued values.
    public static func parseParams(_ s: String) -> (String, [String: String]) {
        let items = splitQuoted(s, on: ";")
        let value = items[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var simple: [String: String] = [:]
        var segments: [String: [(Int, String, Bool)]] = [:]
        for item in items.dropFirst() {
            guard let eq = item.firstIndex(of: "=") else { continue }
            var key = item[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            let v = unquote(String(item[item.index(after: eq)...]))
            var extended = false
            if key.hasSuffix("*") { extended = true; key.removeLast() }
            if let star = key.firstIndex(of: "*"), let n = Int(key[key.index(after: star)...]) {
                segments[String(key[..<star]), default: []].append((n, v, extended))
            } else if extended {
                let p = v.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
                simple[key] = p.count == 3 ? string(percentBytes(String(p[2])), charset: String(p[0])) : v
            } else {
                simple[key] = v
            }
        }
        for (key, segs) in segments where simple[key] == nil {
            var bytes = Data(), charset: String?
            for (i, (_, v, ext)) in segs.sorted(by: { $0.0 < $1.0 }).enumerated() {
                var v = v
                if i == 0 && ext {
                    let p = v.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
                    if p.count == 3 { charset = String(p[0]); v = String(p[2]) }
                }
                bytes.append(ext ? percentBytes(v) : Data(v.utf8))
            }
            simple[key] = string(bytes, charset: charset)
        }
        return (value, simple)
    }

    // MARK: decoding

    static func hex(_ c: UInt8) -> UInt8? {
        switch c {
        case 48...57: return c - 48
        case 65...70: return c - 55
        case 97...102: return c - 87
        default: return nil
        }
    }

    public static func qp(_ d: Data, header: Bool = false) -> Data {
        let b = [UInt8](d)
        var out: [UInt8] = []   // appending byte by byte to Data is several times slower
        out.reserveCapacity(b.count)
        var i = 0
        while i < b.count {
            let c = b[i]
            if c == 61 {  // "="
                if i + 1 < b.count && b[i + 1] == 10 { i += 2; continue }
                if i + 2 < b.count && b[i + 1] == 13 && b[i + 2] == 10 { i += 3; continue }
                if i + 2 < b.count, let h = hex(b[i + 1]), let l = hex(b[i + 2]) { out.append(h << 4 | l); i += 3; continue }
                out.append(c)
            } else if header && c == 95 {  // "_"
                out.append(32)
            } else {
                out.append(c)
            }
            i += 1
        }
        return Data(out)
    }

    public static func base64(_ d: Data) -> Data {
        if let fast = Data(base64Encoded: d, options: .ignoreUnknownCharacters) { return fast }   // native: ~50x faster
        // Damaged input (missing padding, stray length): keep the alphabet, repair the length.
        var clean = d.filter { ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 43 || $0 == 47 }
        if clean.count % 4 == 1 { clean.removeLast() }
        while clean.count % 4 != 0 { clean.append(61) }
        return Data(base64Encoded: clean) ?? Data()
    }

    /// Labels mail software writes for text that is really in a superset (as browsers read them, WHATWG Encoding):
    /// Outlook's "iso-8859-1" holds Windows quotes and dashes, "gb2312" mail holds GBK characters (S-069).
    static let supersets: [String: String] = [
        "iso-8859-1": "windows-1252", "iso_8859-1": "windows-1252", "latin1": "windows-1252", "l1": "windows-1252",
        "us-ascii": "windows-1252", "ascii": "windows-1252",
        "gb2312": "gb18030", "gb_2312-80": "gb18030", "euc-cn": "gb18030", "gbk": "gb18030", "x-gbk": "gb18030", "cp936": "gb18030",
        "euc-kr": "windows-949", "ks_c_5601-1987": "windows-949",
        "shift_jis": "windows-31j", "shift-jis": "windows-31j", "sjis": "windows-31j", "x-sjis": "windows-31j",
        "iso-8859-9": "windows-1254", "tis-620": "windows-874", "iso-8859-11": "windows-874", "big5": "big5-hkscs",
    ]

    /// Text in `charset`, read as its superset; an unknown or wrong charset falls back to UTF-8, then Windows Latin-1,
    /// then Latin-1, which reads any bytes, so no text is ever dropped.
    public static func string(_ d: Data, charset: String?) -> String {
        if var cs = charset?.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")).lowercased(), !cs.isEmpty {
            cs = supersets[cs] ?? cs
            let cf = CFStringConvertIANACharSetNameToEncoding(cs as CFString)
            if cf != kCFStringEncodingInvalidId,
               let s = String(data: d, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))) {
                return s
            }
        }
        return String(data: d, encoding: .utf8) ?? String(data: d, encoding: .windowsCP1252) ?? String(data: d, encoding: .isoLatin1) ?? ""
    }

    // MARK: structure

    /// Bodies are slices of `data` (no copies): a part of a mapped message reads straight from the file.
    public static func parse(_ data: Data, depth: Int = 0) -> MimePart {
        let (headerText, body): (String, Data) = data.withUnsafeBytes { raw in
            guard raw.count > 0, let p = raw.bindMemory(to: UInt8.self).baseAddress else { return ("", Data()) }
            if let (he, bs) = findHeaderEnd(p, 0, raw.count) { return (headerString(p, 0, he), data[(data.startIndex + bs)...]) }
            return (headerString(p, 0, raw.count), Data())
        }
        let headers = parseHeaders(headerText)
        let ct = headers.first { $0.name.caseInsensitiveCompare("Content-Type") == .orderedSame }?.value
        var (type, params) = ct.map(parseParams) ?? ("text/plain", [:])
        if !type.contains("/") { type = "text/plain" }
        var parts: [MimePart] = []
        if type.hasPrefix("multipart/"), let b = params["boundary"], !b.isEmpty, depth < 20 {
            parts = splitMultipart(body, boundary: b).map { parse($0, depth: depth + 1) }
            if parts.isEmpty { type = "text/plain" }
        }
        return MimePart(headers: headers, body: parts.isEmpty ? body : Data(), parts: parts, mimeType: type, params: params)
    }

    static func splitMultipart(_ body: Data, boundary: String) -> [Data] {
        let delim = Array(("--" + boundary).utf8)
        return body.withUnsafeBytes { raw -> [Data] in
            let n = raw.count
            guard n > 0, let p = raw.bindMemory(to: UInt8.self).baseAddress else { return [] }
            var result: [Data] = []
            var pos = 0
            var partStart: Int?
            while pos < n, let at = find(delim, rare: 0, p, pos, n) {
                pos = at + delim.count
                let next: UInt8 = pos < n ? p[pos] : 10
                guard at == 0 || p[at - 1] == 10, [45, 13, 10, 32, 9].contains(next) else { continue }
                if let s = partStart {
                    var e = at
                    if e > s, p[e - 1] == 10 { e -= 1; if e > s, p[e - 1] == 13 { e -= 1 } }
                    result.append(body[(body.startIndex + s) ..< (body.startIndex + max(s, e))])
                }
                partStart = nil
                if pos + 1 < n && p[pos] == 45 && p[pos + 1] == 45 { break }  // closing delimiter
                guard let nl = memchr(p + pos, 10, n - pos) else { break }
                partStart = offset(p, nl) + 1
            }
            if let s = partStart, s < n { result.append(body[(body.startIndex + s)...]) }  // unterminated
            return result
        }
    }

    // MARK: HTML

    /// Readable text of an HTML body (row previews, search, attachment text): no comments, styles or tags, every
    /// entity decoded, runs of spaces collapsed. Comments go first: Outlook's `<!--[if mso]>…<![endif]-->` holds `>`.
    public static func stripTags(_ html: String) -> String {
        var s = html.replacingOccurrences(of: "(?s)<!--.*?(-->|$)", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?is)<(style|script|head|title)\\b[^>]*>.*?</\\1\\s*>", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        s = decodeEntities(s)
        return s.replacingOccurrences(of: "[ \\t\\x{00A0}\\x{200B}\\x{200C}\\x{034F}\\x{FEFF}\\x{00AD}]+", with: " ", options: .regularExpression)
    }

    static let namedEntities: [String: String] = [
        "nbsp": " ", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "amp": "&", "zwnj": "", "zwj": "", "shy": "",
        "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“", "ndash": "–", "mdash": "—", "hellip": "…", "bull": "•",
        "middot": "·", "euro": "€", "copy": "©", "reg": "®", "trade": "™", "laquo": "«", "raquo": "»", "deg": "°",
        "agrave": "à", "egrave": "è", "eacute": "é", "igrave": "ì", "ograve": "ò", "ugrave": "ù", "Agrave": "À",
        "Egrave": "È", "Eacute": "É", "ccedil": "ç", "auml": "ä", "ouml": "ö", "uuml": "ü", "szlig": "ß", "ntilde": "ñ",
    ]

    /// `&#160;`, `&#x2019;` and the common named entities; unknown names stay as written.
    /// Works on Unicode scalars: a `;` followed by a joiner (Teams puts U+200C after every `&#160;`) is one Character.
    public static func decodeEntities(_ s: String) -> String {
        let u = s.unicodeScalars
        guard u.contains("&") else { return s }
        var out = String.UnicodeScalarView()
        var i = u.startIndex
        while let amp = u[i...].firstIndex(of: "&") {
            out.append(contentsOf: u[i..<amp])
            guard let semi = u[amp...].prefix(12).firstIndex(of: ";") else { out.append("&"); i = u.index(after: amp); continue }
            let name = String(String.UnicodeScalarView(u[u.index(after: amp)..<semi]))
            var decoded: Unicode.Scalar?
            if name.hasPrefix("#x") || name.hasPrefix("#X") {
                decoded = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init)
            } else if name.hasPrefix("#") {
                decoded = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init)
            }
            if let decoded {
                out.append(decoded); i = u.index(after: semi)
            } else if let named = namedEntities[name] {
                out.append(contentsOf: named.unicodeScalars); i = u.index(after: semi)
            } else {
                out.append("&"); i = u.index(after: amp)
            }
        }
        out.append(contentsOf: u[i...])
        return String(out)
    }

    /// Inlines cid: images as data: URLs and prepends a CSP that blocks every remote load and all scripts.
    public static func hasRemoteImages(_ html: String) -> Bool {
        html.range(of: #"(src|background)\s*=\s*["']?https?:|url\(\s*["']?https?:"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    public static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// `inlined`: positions in `parts` of those put where the HTML refers to them.
    public static func safeHTML(_ html: String, inline parts: [MimePart]) -> (html: String, inlined: Set<Int>) {
        // Cut at every "cid:", so pictures go in once at the end: replacing them one by one searches the ones already in.
        let pieces = DarkMode.lightOnly(html).components(separatedBy: "cid:")
        let ids = Set(parts.compactMap(\.contentID)).subtracting([""]).sorted { $0.count > $1.count }   // longest first: img10 is not img1
        let used = pieces.dropFirst().map { piece in ids.first { piece.hasPrefix($0) } }
        var pictures: [String: String] = [:]
        var shown = "", inlined: Set<Int> = []
        var budget = 40_000_000  // shortcut: images past ~40 MB per message, counting each use, aren't shown inline; Quick Look still opens them
        for (i, p) in parts.enumerated() {
            let cid = p.contentID ?? "", uses = used.count { $0 == cid }
            if uses > 0, pictures[cid] == nil {
                guard p.approximateSize * uses <= budget else { continue }
                budget -= p.approximateSize * uses
                inlined.insert(i)
                pictures[cid] = "data:\(p.mimeType);base64,\(p.decodedData().base64EncodedString())"
            } else if p.mimeType.hasPrefix("image/"), p.approximateSize <= budget {
                // Image attachments the HTML doesn't reference: show them below the body.
                budget -= p.approximateSize
                shown += "<p><img style=\"max-width:100%\" alt=\"\(escapeHTML(p.displayName))\" src=\"data:\(p.mimeType);base64,\(p.decodedData().base64EncodedString())\"></p>"
            }
        }
        var h = pieces[0]
        for (piece, cid) in zip(pieces.dropFirst(), used) {
            if let cid, let picture = pictures[cid] { h += picture + piece.dropFirst(cid.count) } else { h += "cid:" + piece }
        }
        if !shown.isEmpty { h += "<hr>" + shown }
        let csp = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src data:; style-src 'unsafe-inline'; font-src data:\">"
        return (csp + h, inlined)
    }
}
