import Foundation
import MboxCore

/// Pieces of a reader card that an email can carry more than once: its body, its attachment chips, and the
/// emails it forwards (S-046), which are drawn with the same pieces, inset.
extension ConversationHTML {
    /// The email's text: HTML (quoted history folded) or plain text; `simple` when it can be recoloured for Dark Mode.
    static func bodyHTML(_ msg: ParsedMessage, id: String, forward: Bool, options: Options) -> (html: String, simple: Bool) {
        if msg.security == .encrypted {
            return ("""
            <div class="mbv-enc">\(lockIcon)<p>This email is encrypted. MboxViewer can't read it. Export it as an email file (.eml) and open it in Mail with your key.</p></div>
            """, true)
        }
        var body: String
        var simple = true
        if let h = msg.displayHTML, !(options.preferPlain && msg.plainText != nil) {
            // Balanced first, so its tags close inside its own card and never nest the next one (S-064).
            body = forward ? HTMLBalance.balance(h) : Quote.collapse(HTMLBalance.balance(h), id: id)
            simple = DarkMode.isSimple(h)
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
            let label = esc(p.isTNEF ? "winmail.dat (Outlook formatting)" : p.displayName)
            let openTitle = p.isTNEF ? "Outlook formatting only, no files inside" : "Preview \(label)"
            let saveName = esc(p.displayName)
            return "<span class=\"mbv-att\"><a class=\"mbv-open\" href=\"mboxviewer-open:\(k)/\(offset + j)\" title=\"\(openTitle)\" aria-label=\"Preview \(label), \(size)\">"
                + "<span aria-hidden=\"true\">📎</span><span class=\"mbv-name\">\(label)</span><span class=\"mbv-size\">\(size)</span></a>"
                + "<a class=\"mbv-dl\" href=\"mboxviewer-save:\(k)/\(offset + j)\" title=\"Save \(saveName)…\" aria-label=\"Save \(saveName)\">↓</a></span>"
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
            <summary class="mbv-fw-head">Forwarded Email\(signedTag(fw))</summary>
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

    /// The invitation an email carries, at the top of its card (S-047): a date tile, the kind, title, When, Where, Organizer.
    static func eventHTML(_ ev: CalendarEvent?) -> String {
        guard let ev else { return "" }
        let kind: String
        switch ev.kind {
        case .invitation: kind = "Invitation"
        case .cancellation: kind = "Cancelled"
        case .reply: kind = "Reply"
        }
        let title = ev.title.isEmpty ? "(no title)" : ev.title
        var rows: [(String, String)] = []
        if ev.kind == .reply, let who = ev.replier, let answer = ev.answer { rows.append(("Answer", "\(who) \(answer)")) }
        if let w = ev.whenText() { rows.append(("When", w)) }
        if let l = ev.location { rows.append(("Where", l)) }
        if let o = ev.organizer { rows.append(("Organizer", o)) }
        var tile = ""
        if let start = ev.start {
            let tz = ev.allDay ? TimeZone(identifier: "UTC")! : .current   // all-day dates are calendar days
            func f(_ t: String) -> String {
                let d = DateFormatter(); d.timeZone = tz; d.setLocalizedDateFormatFromTemplate(t); return d.string(from: start)
            }
            tile = "<div class=\"mbv-ev-tile\" aria-hidden=\"true\"><span>\(esc(f("MMM").uppercased()))</span><b>\(esc(f("d")))</b></div>"
        }
        let meta = rows.map { "<dt>\($0.0)</dt><dd>\(esc($0.1))</dd>" }.joined()
        return """
        <div class="mbv-event\(ev.kind == .cancellation ? " mbv-ev-cancel" : "")" role="group" aria-label="\(kind): \(esc(title))">
        \(tile)<div class="mbv-ev-main"><div class="mbv-ev-kind">\(kind)</div><div class="mbv-ev-title">\(esc(title))</div>
        <dl class="mbv-fw-meta mbv-ev-meta">\(meta)</dl></div></div>
        """
    }

    /// "Signed" tag beside the sender (S-049); hover explains that MboxViewer doesn't check the signature.
    static func signedTag(_ msg: ParsedMessage) -> String {
        guard msg.security == .signed else { return "" }
        let help = "The sender signed this email. MboxViewer doesn't check signatures; open it in Mail to verify."
        return " <span class=\"mbv-sig\" title=\"\(esc(help))\">\(sealIcon)Signed</span>"
    }

    /// "Verified: signed by paypal.com" or "Sender not verified: DKIM and SPF failed" (S-105), then Delivery, the servers
    /// the email passed (S-106). Both read what the receiving server recorded; nothing is checked over the network.
    static func trustHTML(_ msg: ParsedMessage) -> String {
        let headers = msg.root.headers
        let hops = Trust.route(headers)
        var line = ""
        switch Trust.verdict(headers) {
        case .verified(let signer)?:
            let help = "When this email arrived, the receiving server confirmed its signature\(signer.isEmpty ? "" : " from \(signer)"). MboxViewer reads that record; it doesn't check again."
            line = "<span class=\"mbv-ok\" title=\"\(esc(help))\">\(sealIcon)Verified\(signer.isEmpty ? "" : ": signed by \(esc(signer))")</span>"
        case .notVerified(let failed)?:
            let checks = failed.count > 1 ? failed.dropLast().joined(separator: ", ") + " and " + failed.last! : failed.joined()   // English, like the rest of the UI
            let help = "When this email arrived, the receiving server's \(checks) check failed. The sender may not be who it claims to be."
            line = "<span class=\"mbv-warn\" title=\"\(esc(help))\">\(warnIcon)Sender not verified: \(esc(checks)) failed</span>"
        case nil: break
        }
        guard !line.isEmpty || !hops.isEmpty else { return "" }
        let items = hops.map { h -> String in
            guard h.from != nil || h.by != nil || h.date != nil else { return "<li><code>\(esc(h.raw))</code></li>" }
            var li = "\(esc(h.from ?? "?")) → \(esc(h.by ?? "?"))"
            if h.tls { li += " \(lockIcon)" }
            if let d = h.date { li += " <span class=\"mbv-mail\">\(esc(Fmt.medium.string(from: d)))</span>" }
            if let delay = h.delay, h.isOdd {
                li += delay < 0 ? " <span class=\"mbv-odd\">earlier than the step before</span>"
                    : " <span class=\"mbv-odd\">\(esc(Self.duration.string(from: delay) ?? "")) later</span>"
            }
            return "<li title=\"\(esc(h.raw))\">\(li)</li>"
        }.joined()
        let route = hops.isEmpty ? "" : """
            <details class="mbv-route"\(Snapshot.openDelivery ? " open" : "")><summary>Delivery: \(hops.count) \(hops.count == 1 ? "server" : "servers")</summary>\
            <ol aria-label="Servers, oldest first">\(items)</ol></details>
            """
        return "<div class=\"mbv-trust\">\(line)\(route)</div>"
    }

    static let duration: DateComponentsFormatter = {
        let f = DateComponentsFormatter()
        f.unitsStyle = .abbreviated
        f.allowedUnits = [.day, .hour, .minute]
        f.maximumUnitCount = 2
        return f
    }()

    static let warnIcon = "<svg viewBox=\"0 0 16 16\" aria-hidden=\"true\"><path d=\"M8 1.8l6.5 11.7h-13z\"/><path d=\"M8 6.2v3.4M8 11.6v.2\"/></svg>"

    static let sealIcon = "<svg viewBox=\"0 0 16 16\" aria-hidden=\"true\"><path d=\"M8 1.4l2.1 1.6 2.6.3.3 2.6L14.6 8l-1.6 2.1-.3 2.6-2.6.3L8 14.6l-2.1-1.6-2.6-.3-.3-2.6L1.4 8l1.6-2.1.3-2.6 2.6-.3z\"/><path d=\"M5.4 8.2L7.2 10l3.6-3.8\"/></svg>"
    static let lockIcon = "<svg viewBox=\"0 0 16 16\" aria-hidden=\"true\"><rect x=\"3\" y=\"7\" width=\"10\" height=\"7.5\" rx=\"2\"/><path d=\"M5.5 7V5a2.5 2.5 0 0 1 5 0v2\"/></svg>"

    /// Styles for the pieces above; same steps as the card CSS (8/12/16 px, 16 and 12 px radii).
    static let partsCSS = """
    <style>
    .mbv-trust{margin-top:-8px;padding:0 16px 8px 56px;font-size:12px;line-height:20px;color:var(--dim)}
    .mbv-ok,.mbv-warn{display:inline-flex;align-items:center;gap:4px;margin-right:12px}
    .mbv-ok{color:#1a7f37}.mbv-warn,.mbv-odd{color:#b35900}
    @media (prefers-color-scheme:dark){.mbv-ok{color:#3fb950}.mbv-warn,.mbv-odd{color:#f0a040}}
    .mbv-trust svg{width:12px;height:12px;flex:0 0 auto;fill:none;stroke:currentColor;stroke-width:1.4;stroke-linecap:round;stroke-linejoin:round;vertical-align:-1px}   /* grid: ok icon stroke width */
    .mbv-route{display:inline}
    .mbv-route summary{display:inline;cursor:pointer}
    .mbv-route ol{margin:4px 0 0;padding-left:20px}
    .mbv-route code{font-size:11px;word-break:break-all}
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
    .mbv-event{margin:0 8px 8px;padding:12px;border-radius:16px;background:var(--chip);border:1px solid var(--chip-edge);
    display:grid;grid-template-columns:48px minmax(0,1fr);column-gap:12px;align-items:start;color:var(--text)}
    .mbv-ev-tile{width:48px;border-radius:12px;overflow:hidden;background:#fff;text-align:center;box-shadow:0 2px 8px rgba(0,0,0,.12)}
    .mbv-ev-tile span{display:block;background:#e5484d;color:#fff!important;font:600 10px/16px -apple-system,sans-serif;letter-spacing:.04em}
    .mbv-ev-tile b{display:block;color:#1d1d1f!important;font:500 20px/28px -apple-system,sans-serif}
    .mbv-ev-kind{font-size:12px;font-weight:600;color:var(--dim)!important;line-height:16px}
    .mbv-ev-title{font-size:15px;font-weight:600;line-height:20px;margin:0 0 4px;color:var(--text)!important}
    .mbv-ev-cancel .mbv-ev-title{text-decoration:line-through}
    .mbv-ev-cancel .mbv-ev-kind{color:#d93025!important}
    .mbv-ev-meta{padding:0}
    .mbv-sig{display:inline-flex;align-items:center;gap:4px;margin-left:8px;padding:1px 8px 1px 6px;border-radius:999px;
    background:var(--chip);border:1px solid var(--chip-edge);color:var(--dim)!important;font-size:11px;font-weight:500;
    line-height:16px;vertical-align:1px}
    .mbv-sig svg{width:12px;height:12px;flex:0 0 auto;fill:none;stroke:currentColor;stroke-width:1.4;stroke-linecap:round;stroke-linejoin:round}   /* grid: ok icon stroke width */
    .mbv-enc{display:flex;align-items:flex-start;gap:12px;color:var(--dim)!important}
    .mbv-enc p{margin:0;line-height:20px;color:var(--text)!important}
    .mbv-enc svg{width:16px;height:16px;margin-top:2px;flex:0 0 auto;fill:none;stroke:currentColor;stroke-width:1.5;stroke-linecap:round;stroke-linejoin:round}   /* grid: ok icon stroke width */
    </style>
    """
}
