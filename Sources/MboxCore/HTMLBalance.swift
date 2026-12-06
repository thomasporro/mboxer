import Foundation

/// Keeps an email's tags inside its own reader card (S-064): closing tags with nothing open to close are dropped (a stray
/// `</div>` would close the card), and elements left open are closed at the end (an open `<table>` would swallow the
/// next card). Tags whose end the browser infers anyway (`p`, `li`, `td`…) are never added. Text, comments, attributes
/// and the contents of `script`/`style` are copied unchanged, so well-formed HTML comes back as it was.
public enum HTMLBalance {
    static let void: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "keygen", "link", "meta",
                                    "param", "source", "track", "wbr", "basefont", "bgsound", "frame", "isindex", "spacer"]
    static let optionalEnd: Set<String> = ["p", "li", "dt", "dd", "td", "th", "tr", "tbody", "thead", "tfoot", "option",
                                           "optgroup", "colgroup", "caption", "rb", "rt", "rp", "html", "head", "body"]
    static let rawText: Set<String> = ["script", "style", "textarea", "title", "xmp", "noscript"]

    public static func balance(_ html: String) -> String {
        let b = Array(html.utf8)
        let n = b.count
        var out: [UInt8] = []
        out.reserveCapacity(n + 64)
        var stack: [String] = []
        var copied = 0, i = 0
        func find(_ needle: [UInt8], from: Int, caseless: Bool = false) -> Int? {
            guard needle.count <= n else { return nil }
            var k = from
            while k + needle.count <= n {
                if (0 ..< needle.count).allSatisfy({ caseless ? b[k + $0] | 0x20 == needle[$0] : b[k + $0] == needle[$0] }) { return k }
                k += 1
            }
            return nil
        }
        /// Index of the `>` ending the tag that starts at `from`, skipping quoted attribute values.
        func tagEnd(_ from: Int) -> Int? {
            var k = from, quote: UInt8 = 0
            while k < n {
                let c = b[k]
                if quote != 0 { if c == quote { quote = 0 } } else if c == 34 || c == 39 { quote = c } else if c == 62 { return k }
                k += 1
            }
            return nil
        }
        func isNameByte(_ c: UInt8) -> Bool { (c | 0x20 >= 97 && c | 0x20 <= 122) || (c >= 48 && c <= 57) || c == 45 || c == 58 }

        while i < n {
            guard b[i] == 60, i + 1 < n else { i += 1; continue }   // "<"
            if b[i + 1] == 33 || b[i + 1] == 63 {   // <!-- -->, <!doctype>, <?xml?>
                let end = b[i + 1] == 33 && i + 3 < n && b[i + 2] == 45 && b[i + 3] == 45
                    ? find(Array("-->".utf8), from: i + 4).map { $0 + 2 } : tagEnd(i + 2)
                i = (end ?? n - 1) + 1
                continue
            }
            let closing = b[i + 1] == 47
            var k = i + (closing ? 2 : 1)
            let nameStart = k
            while k < n, isNameByte(b[k]) { k += 1 }
            guard k > nameStart, !(b[nameStart] >= 48 && b[nameStart] <= 57), let end = tagEnd(k) else { i += 1; continue }   // a literal "<"
            let name = String(decoding: b[nameStart ..< k], as: UTF8.self).lowercased()
            if closing {
                if let at = stack.lastIndex(of: name) {
                    stack.removeSubrange(at...)
                } else {
                    out += b[copied ..< i]   // nothing open to close: drop it
                    copied = end + 1
                }
                i = end + 1
            } else if rawText.contains(name) {
                if let close = find(Array("</\(name)".utf8), from: end + 1, caseless: true), let closeEnd = tagEnd(close) {
                    i = closeEnd + 1
                } else {
                    stack.append(name)
                    i = n
                }
            } else {
                if !void.contains(name), b[end - 1] != 47 { stack.append(name) }
                i = end + 1
            }
        }
        out += b[copied ..< n]
        for name in stack.reversed() where !optionalEnd.contains(name) { out += Array("</\(name)>".utf8) }
        return String(decoding: out, as: UTF8.self)
    }
}
