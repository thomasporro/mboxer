import AppKit
import Foundation
import MboxCore
import PDFKit

/// Message text for agents: the fewest characters that keep the meaning. HTML becomes text, quoted history and the
/// signature are cut, long links become `[n host]` (full ones via `mbox links`), invisible padding is dropped.
struct Readable {
    var text: String
    var links: [String] = []
    var shortened = 0
    var quotesCut = false
}

struct TextOptions {
    var quotes = false
    var fullLinks = false
    /// Links up to this long stay as they are.
    var shortLink = 40
}

enum TextRender {
    /// The message's own text (plain part, else its HTML), cut and tidied.
    /// `links` continues numbering after links already shown (a forwarded email under its message).
    static func body(_ p: ParsedMessage, subject: String, _ o: TextOptions, links: [String] = []) -> Readable {
        var r = Readable(text: "", links: links)
        let keepQuotes = o.quotes || Quote.isForward(subject)
        if let plain = p.plainText, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var s = plain
            if !keepQuotes {
                if let i = Quote.textStart(s) { s = String(s[..<i]); r.quotesCut = true }
                if let sig = s.range(of: "\n-- \n") { s = String(s[..<sig.lowerBound]); r.quotesCut = true }
            }
            r.text = tidy(linkify(s, o, &r))
        } else if let html = p.html {
            var h = html
            if !keepQuotes, let i = Quote.htmlStart(h) { h = String(h[..<i]); r.quotesCut = true }
            r.text = text(fromHTML: h, o, &r)
        }
        return r
    }

    // MARK: HTML

    private static func regex(_ p: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: p, options: [.caseInsensitive, .dotMatchesLineSeparators])
    }
    private static let dropBlocks = regex(#"<(head|style|script|title|noscript)\b[^>]*>.*?</\1\s*>|<!--.*?-->"#)
    private static let anchor = regex(#"<a\b[^>]*?\bhref\s*=\s*(?:"([^"]*)"|'([^']*)')[^>]*>(.*?)</a\s*>"#)
    private static let lineBreak = regex(#"<br\s*/?>|</(p|div|tr|h[1-6]|table|blockquote|ul|ol|section|article|header|footer|pre|dt|dd)\s*>|<hr\b[^>]*>"#)
    private static let listItem = regex(#"<li\b[^>]*>"#)
    private static let cellStart = regex(#"<(td|th)\b[^>]*>"#)
    private static let tag = regex(#"<[^>]*>"#)
    private static let numericEntity = regex(#"&#(x?)([0-9a-f]{1,6});"#)
    private static let bareURL = try! NSRegularExpression(pattern: #"https?://[^\s<>"'\]\)]+"#, options: [.caseInsensitive])

    static func text(fromHTML html: String, _ o: TextOptions, _ r: inout Readable) -> String {
        var s = replace(dropBlocks, in: html) { _, _ in " " }
        s = replace(anchor, in: s) { m, ns in
            let href = decodeEntities([1, 2].compactMap { group(m, $0, ns) }.first ?? "").trimmingCharacters(in: .whitespaces)
            let inner = squeeze(decodeEntities(replace(tag, in: group(m, 3, ns) ?? "") { _, _ in " " }))
            let lower = href.lowercased()
            guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return inner }
            guard !inner.isEmpty else { return "" }   // a linked picture: nothing to read
            if inner == href || inner.lowercased().hasPrefix("http") || inner.lowercased().hasPrefix("www.") {
                return link(href, o, &r)
            }
            if o.fullLinks { return "\(inner) (\(href))" }
            r.links.append(href)
            r.shortened += 1
            return "\(inner)[\(r.links.count)]"
        }
        s = replace(lineBreak, in: s) { _, _ in "\n" }
        s = replace(listItem, in: s) { _, _ in "\n- " }
        s = replace(cellStart, in: s) { _, _ in " " }
        s = replace(tag, in: s) { _, _ in "" }
        s = decodeEntities(s)
        // HTML puts every block on its own line already; its empty lines are layout, not paragraphs.
        return tidy(linkify(s, o, &r), blankLines: false)
    }

    /// Bare URLs in text: kept when short, `[n host]` when long.
    static func linkify(_ s: String, _ o: TextOptions, _ r: inout Readable) -> String {
        replace(bareURL, in: s) { m, ns in
            var url = ns.substring(with: m.range)
            var tail = ""
            while let c = url.last, ".,;:!?".contains(c) { tail = String(c) + tail; url.removeLast() }
            return link(url, o, &r) + tail
        }
    }

    private static func link(_ url: String, _ o: TextOptions, _ r: inout Readable) -> String {
        if o.fullLinks || url.count <= o.shortLink { return url }
        r.links.append(url)
        r.shortened += 1
        let host = URL(string: url)?.host ?? "link"
        return "[\(r.links.count) \(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)]"
    }

    private static let named: [String: String] = [
        "nbsp": " ", "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "rsquo": "’", "lsquo": "‘",
        "rdquo": "”", "ldquo": "“", "ndash": "–", "mdash": "—", "hellip": "…", "euro": "€", "copy": "©", "reg": "®",
        "trade": "™", "laquo": "«", "raquo": "»", "bull": "•", "middot": "·", "zwnj": "", "zwj": "", "shy": "",
        "agrave": "à", "egrave": "è", "eacute": "é", "igrave": "ì", "ograve": "ò", "ugrave": "ù", "Egrave": "È",
        "Eacute": "É", "Agrave": "À", "ccedil": "ç", "uuml": "ü", "ouml": "ö", "auml": "ä", "szlig": "ß", "pound": "£",
    ]
    private static let namedEntity = try! NSRegularExpression(pattern: #"&([A-Za-z]{2,8});"#)

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = replace(numericEntity, in: s) { m, ns in
            let hex = group(m, 1, ns) == "x" || group(m, 1, ns) == "X"
            guard let digits = group(m, 2, ns), let v = UInt32(digits, radix: hex ? 16 : 10),
                  let u = Unicode.Scalar(v) else { return ns.substring(with: m.range) }
            return String(Character(u))
        }
        out = replace(namedEntity, in: out) { m, ns in named[group(m, 1, ns) ?? ""] ?? ns.substring(with: m.range) }
        return out
    }

    // MARK: Tidy

    /// Invisible characters newsletters pad previews with.
    private static let invisible: Set<Unicode.Scalar> = ["\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}", "\u{00AD}", "\u{034F}", "\u{2007}"]

    /// One space between words, no trailing spaces, at most one empty line in a row (none without `blankLines`).
    static func tidy(_ s: String, blankLines: Bool = true) -> String {
        var scalars = String.UnicodeScalarView()
        for u in s.unicodeScalars where !invisible.contains(u) { scalars.append(u == "\u{00A0}" ? " " : u) }
        var lines: [String] = []
        var blank = true
        for raw in String(scalars).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = squeeze(String(raw))
            if line.isEmpty {
                if !blank, blankLines { lines.append("") }
                blank = true
            } else {
                lines.append(line)
                blank = false
            }
        }
        while lines.last == "" { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    static func squeeze(_ s: String) -> String {
        s.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\u{00A0}" }).joined(separator: " ")
    }

    // MARK: Cutting

    /// `text` from `from`, at most `max` characters (0: all), cut at a word, with a note saying how to get the rest.
    static func clip(_ text: String, max: Int, from: Int) -> (String, String?) {
        let total = text.count
        var s = from > 0 ? String(text.dropFirst(from)) : text
        guard max > 0, s.count > max else { return (s, from > 0 ? "from char \(from) of \(total)" : nil) }
        var cut = s.index(s.startIndex, offsetBy: max)
        if let space = s[s.index(cut, offsetBy: -min(80, max))..<cut].lastIndex(where: \.isWhitespace) { cut = space }
        let shown = s.distance(from: s.startIndex, to: cut)
        s = String(s[..<cut])
        return (s, "\(from + shown) of \(total) chars; more: --from \(from + shown), all: --max 0")
    }

    // MARK: Attachments

    /// Text of an attachment: plain, HTML, calendar, email, PDF, RTF, Word, OpenDocument. nil when it has no text.
    static func attachmentText(_ part: MimePart, _ o: TextOptions, _ r: inout Readable) -> String? {
        let type = part.mimeType.lowercased()
        let ext = (part.displayName as NSString).pathExtension.lowercased()
        let data = part.decodedData()
        if type == "message/rfc822" || ext == "eml" {
            let p = ParsedMessage(data: data, forDisplay: false)
            var head = [("From", p.header("From")), ("Date", p.header("Date")), ("Subject", p.header("Subject"))]
                .compactMap { k, v in v.map { "\(k): \($0)" } }.joined(separator: "\n")
            let b = body(p, subject: p.header("Subject") ?? "", o)
            r.links = b.links; r.shortened = b.shortened; r.quotesCut = b.quotesCut
            head += "\n\n" + b.text
            return head
        }
        if type == "text/html" || ["html", "htm"].contains(ext) {
            return text(fromHTML: MIME.string(data, charset: part.params["charset"]), o, &r)
        }
        if type == "text/calendar" || type == "application/ics" || ext == "ics" {
            let ics = MIME.string(data, charset: part.params["charset"])
            return CalendarEvent.parse(ics).map(Render.event) ?? tidy(ics)
        }
        if type.hasPrefix("text/") || ["txt", "csv", "tsv", "md", "json", "xml", "vcf", "log"].contains(ext) {
            return tidy(linkify(MIME.string(data, charset: part.params["charset"]), o, &r))
        }
        if type == "application/pdf" || ext == "pdf" {
            return PDFDocument(data: data)?.string.map { tidy($0) }
        }
        let kind: NSAttributedString.DocumentType?
        switch ext {
        case "rtf": kind = .rtf
        case "rtfd": kind = .rtfd
        case "doc": kind = .docFormat
        case "docx": kind = .officeOpenXML
        case "odt": kind = .openDocument
        default: kind = type == "application/rtf" || type == "text/rtf" ? .rtf : nil
        }
        if let kind, let a = try? NSAttributedString(data: data, options: [.documentType: kind], documentAttributes: nil) {
            return tidy(a.string)
        }
        return nil
    }

    // MARK: Regex helpers

    private static func group(_ m: NSTextCheckingResult, _ i: Int, _ ns: NSString) -> String? {
        let r = m.range(at: i)
        return r.location == NSNotFound ? nil : ns.substring(with: r)
    }

    /// Replaces every match, left to right (so numbering follows reading order).
    private static func replace(_ re: NSRegularExpression, in s: String, _ with: (NSTextCheckingResult, NSString) -> String) -> String {
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += with(m, ns)
            last = m.range.location + m.range.length
        }
        guard last > 0 else { return s }
        out += ns.substring(from: last)
        return out
    }
}
