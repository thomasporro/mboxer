import Foundation
import MboxCore

/// Pieces of a reader card that an email can carry more than once: its body, its attachment chips, and the
/// emails it forwards (S-046), which are drawn with the same pieces, inset.
extension ConversationHTML {
    /// The email's text: HTML (quoted history folded) or plain text; `simple` when it can be recoloured for Dark Mode.
    static func bodyHTML(_ msg: ParsedMessage, id: String, forward: Bool, options: Options) -> (html: String, simple: Bool) {
        var body: String
        var simple = true
        if let h = msg.displayHTML, !(options.preferPlain && msg.plainText != nil) {
            // shortcut: an email with unbalanced tags can nest the next card inside its own; one WKWebView per card would isolate them.
            body = forward ? h : Quote.collapse(h, id: id)
            simple = isSimple(h)
        } else {
            let t = msg.plainText ?? ""
            if !forward, let q = Quote.textStart(t) {
                body = "<pre>\(esc(String(t[..<q])))</pre><details class=\"mbv-q\"><summary class=\"mbv-l\" aria-label=\"Show or hide quoted text\">•••</summary><pre>\(esc(String(t[q...])))</pre></details>"
            } else {
                body = "<pre>\(esc(t))</pre>"
            }
        }
        if body.isEmpty { body = "<p class=\"mbv-empty\">(no text)</p>" }
        return (body, simple)
    }

    /// Chips for `msg.attachments` (pictures the HTML already shows are left out). `offset`: where this email's
    /// attachments start in the card's `allAttachments`, which reader links index.
    static func attachmentChips(_ msg: ParsedMessage, card k: Int, offset: Int) -> String {
        msg.attachments.enumerated().filter { _, p in
            !(p.contentID.map { !$0.isEmpty && (msg.html ?? "").contains("cid:\($0)") } ?? false)
        }.map { j, p in
            let size = ByteCountFormatter.string(fromByteCount: Int64(p.approximateSize), countStyle: .file)
            let name = esc(p.displayName)
            return "<span class=\"mbv-att\"><a class=\"mbv-open\" href=\"mboxviewer-open:\(k)/\(offset + j)\" title=\"Preview \(name)\" aria-label=\"Preview \(name), \(size)\">"
                + "<span aria-hidden=\"true\">📎</span><span class=\"mbv-name\">\(name)</span><span class=\"mbv-size\">\(size)</span></a>"
                + "<a class=\"mbv-dl\" href=\"mboxviewer-save:\(k)/\(offset + j)\" title=\"Save \(name)…\" aria-label=\"Save \(name)\">↓</a></span>"
        }.joined()
    }

    /// Each forwarded email as an open inset: labelled From, Date, To, Cc, Subject, its text, its chips, and its own forwards.
    /// `offset` starts after `msg`'s own attachments, following `allAttachments`' order.
    static func forwardedHTML(_ msg: ParsedMessage, card k: Int, options: Options, offset start: Int? = nil) -> String {
        var offset = start ?? msg.attachments.count
        var out = ""
        for fw in msg.forwarded {
            let sender = MIME.displayNames(fw.header("From") ?? "").first ?? "unknown sender"
            let date = (fw.root.header("Date").flatMap(MIME.parseDate)).map { Fmt.medium.string(from: $0) }
            let rows = [("From", fw.header("From")), ("Date", date), ("To", fw.header("To")), ("Cc", fw.header("Cc")),
                        ("Subject", fw.header("Subject"))]
                .compactMap { label, value in value.flatMap { $0.isEmpty ? nil : "<dt>\(label)</dt><dd>\(esc($0))</dd>" } }
                .joined()
            let (body, simple) = bodyHTML(fw, id: "\(k)-fw\(offset)", forward: false, options: options)
            let chips = attachmentChips(fw, card: k, offset: offset)
            let nested = forwardedHTML(fw, card: k, options: options, offset: offset + fw.attachments.count)
            out += """
            <details class="mbv-fw" open aria-label="Forwarded email from \(esc(sender))">
            <summary class="mbv-fw-head">Forwarded Email</summary>
            <dl class="mbv-fw-meta">\(rows)</dl>
            <div class="mbv-body mbv-fw-body\(simple ? " mbv-simple" : "")">\(body)</div>
            \(chips.isEmpty ? "" : "<div class=\"mbv-atts\" role=\"group\" aria-label=\"Attachments\">\(chips)</div>")
            \(nested)
            </details>
            """
            offset += fw.allAttachments.count
        }
        return out
    }

    /// Styles for the pieces above; same steps as the card CSS (8/12/16 px, 16 and 12 px radii).
    static let partsCSS = """
    <style>
    .mbv-fw{margin:0 8px 8px;border-radius:16px;background:var(--chip);border:1px solid var(--chip-edge);overflow:hidden}
    .mbv-fw .mbv-fw{margin:0 8px 8px}
    .mbv-fw-head{list-style:none;cursor:pointer;padding:8px 12px;font-weight:600;color:var(--dim)!important;font-size:12px}
    .mbv-fw-head::-webkit-details-marker{display:none}
    .mbv-fw-head::before{content:"";display:inline-block;width:5px;height:5px;margin:0 8px 2px 0;
    border-right:1.5px solid var(--dim);border-bottom:1.5px solid var(--dim);transform:rotate(-45deg);transition:transform .15s}
    .mbv-fw[open]>.mbv-fw-head::before{transform:rotate(45deg)}
    @media (prefers-reduced-motion:reduce){.mbv-fw-head::before{transition:none}}
    .mbv-fw-head:hover{background:var(--hover)}
    .mbv-fw-head:focus-visible{outline:3px solid var(--focus)!important;outline-offset:-3px}
    .mbv-fw-meta{display:grid;grid-template-columns:max-content minmax(0,1fr);column-gap:12px;row-gap:0;margin:0;padding:0 12px 8px;
    font-size:12px;line-height:20px}
    .mbv-fw-meta dt{color:var(--dim)!important;font-weight:500}
    .mbv-fw-meta dd{margin:0;color:var(--text)!important;overflow-wrap:anywhere}
    .mbv-fw-body{margin:0 8px 8px}
    .mbv-fw>.mbv-atts{padding:0 8px 8px}
    </style>
    """
}
