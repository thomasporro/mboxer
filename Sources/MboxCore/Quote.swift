import Foundation

/// Finds where the quoted history of a reply starts, so readers can fold it away.
public enum Quote {
    private static let htmlMarkers: [NSRegularExpression] = [
        #"<div[^>]*class=["']?gmail_quote"#,
        #"<blockquote[^>]*type=["']?cite"#,
        #"<hr[^>]*>\s*<div[^>]*id=["']?divRplyFwdMsg"#,
        #"<div[^>]*id=["']?divRplyFwdMsg"#,
        #"<div[^>]*id=["']?mail-editor-reference-message-container"#,
        #"<div[^>]*style=["'][^"']*border-top:\s*solid\s*#(?:e1e1e1|b5c4df)"#,
        #"<(?:p|div)[^>]*>(?:\s|<[^>]+>)*-{3,}\s*(?:Original Message|Messaggio originale)"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    /// Start of the quoted part of an HTML reply (the earliest known reply/quote container), or nil.
    public static func htmlStart(_ html: String) -> String.Index? {
        let r = NSRange(html.startIndex..., in: html)
        let starts = htmlMarkers.compactMap { $0.firstMatch(in: html, range: r)?.range.location }
        guard let first = starts.min() else { return nil }
        return Range(NSRange(location: first, length: 0), in: html)?.lowerBound
    }

    /// Inserts a "•••" toggle before the quoted part. Works without JavaScript: a hidden checkbox
    /// hides the elements that follow it (see css), and clicking the label shows them.
    public static func collapse(_ html: String, id: String) -> String {
        guard let i = htmlStart(html) else { return html }
        let toggle = "<input type=\"checkbox\" id=\"mbvq\(id)\" class=\"mbv-t\" hidden>"
            + "<label for=\"mbvq\(id)\" class=\"mbv-l\" title=\"\(String(localized: "Show or hide quoted text"))\" aria-label=\"\(String(localized: "Show or hide quoted text"))\" tabindex=\"0\">•••</label>"
        return String(html[..<i]) + toggle + String(html[i...])
    }

    public static let css = """
    <style>.mbv-t:not(:checked)~*:not(.mbv-l){display:none!important}\
    .mbv-l{display:inline-block;margin:8px 0;padding:0 10px;border-radius:8px;background:rgba(127,127,127,.18);\
    color:#555;cursor:pointer;font:bold 13px/18px -apple-system,sans-serif}</style>
    """

    private static let attribution = try! NSRegularExpression(
        pattern: #"^\s*(?:(?:On|Il|Le|Am|El) .{4,250}(?:wrote|scritto|écrit|schrieb|escribió)\s*:|-{2,}\s*(?:Original Message|Messaggio originale)\s*-*|_{10,})\s*$"#,
        options: [.caseInsensitive])
    private static let headerLine = try! NSRegularExpression(pattern: #"^(?:From|Da|De|Von):\s"#)
    private static let sentLine = try! NSRegularExpression(pattern: #"^(?:Sent|Inviato|Date|Data|Envoyé|Gesendet):\s"#)

    /// Start of the quoted part of a plain-text reply, or nil.
    public static func textStart(_ text: String) -> String.Index? {
        var lines: [(start: String.Index, text: String)] = []
        var i = text.startIndex
        while i < text.endIndex {
            let end = text[i...].firstIndex(where: \.isNewline) ?? text.endIndex
            lines.append((i, String(text[i ..< end])))
            i = end < text.endIndex ? text.index(after: end) : text.endIndex
        }
        func matches(_ re: NSRegularExpression, _ s: String) -> Bool {
            re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
        }
        for (k, l) in lines.enumerated() where k > 0 || !l.text.hasPrefix(">") {
            if l.text.hasPrefix(">") {
                // Include an attribution line ("… wrote:") just above the quote.
                if let prev = lines[..<k].last(where: { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }),
                   prev.text.trimmingCharacters(in: .whitespaces).hasSuffix(":") { return prev.start }
                return l.start
            }
            if matches(attribution, l.text) { return l.start }
            if k > 0, matches(headerLine, l.text),
               lines[(k + 1)...].prefix(4).contains(where: { matches(sentLine, $0.text) }) { return l.start }
        }
        return nil
    }

    /// "Fwd:", "FW:", "I:" (Outlook, Italian): the quoted part is the content, so don't fold it.
    public static func isForward(_ subject: String) -> Bool {
        subject.range(of: #"^\s*(?:fwd?|fw|i|inoltro|tr|wg)\s*:"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
