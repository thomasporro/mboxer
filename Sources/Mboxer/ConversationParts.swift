import Foundation
import MboxCore

/// Pieces of a reader card that an email can carry more than once: its body, its attachment chips, and the
/// emails it forwards (S-046), which are drawn with the same pieces, inset.
extension ConversationHTML {
    /// The email's text: HTML (quoted history folded) or plain text; `simple` when it can be recoloured for Dark Mode.
    static func bodyHTML(_ msg: ParsedMessage, id: String, forward: Bool, options: Options) -> (html: String, simple: Bool) {
        if msg.security == .encrypted {
            return ("""
            <div class="mbv-enc">\(lockIcon)<p>\(String(localized: "This email is encrypted. Mboxer can't read it. Export it as an email file (.eml) and open it in Mail with your key."))</p></div>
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
                body = "<pre>\(esc(String(t[..<q])))</pre><details class=\"mbv-q\"><summary class=\"mbv-l\" aria-label=\"\(String(localized: "Show or hide quoted text"))\">•••</summary><pre>\(esc(String(t[q...])))</pre></details>"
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
            let openTitle = p.isTNEF ? String(localized: "Outlook formatting only, no files inside") : String(localized: "Preview \(label)")
            let saveName = esc(p.displayName)
            return "<span class=\"mbv-att\"><a class=\"mbv-open\" href=\"mboxer-open:\(k)/\(offset + j)\" title=\"\(openTitle)\" aria-label=\"Preview \(label), \(size)\">"
                + "<span aria-hidden=\"true\">📎</span><span class=\"mbv-name\">\(label)</span><span class=\"mbv-size\">\(size)</span></a>"
                + "<a class=\"mbv-dl\" href=\"mboxer-save:\(k)/\(offset + j)\" title=\"Save \(saveName)…\" aria-label=\"Save \(saveName)\">↓</a></span>"
        }.joined()
    }

    /// Each forwarded email as an open inset: labelled From, Date, To, Cc, Subject, its text, its chips, and its own forwards.
    /// `offset` starts after `msg`'s own attachments, following `allAttachments`' order.
    static func forwardedHTML(_ msg: ParsedMessage, card k: Int, options: Options, offset start: Int? = nil) -> String {
        var offset = start ?? msg.attachments.count
        var out = ""
        for fw in msg.forwarded {
            let sender = MIME.displayNames(fw.header("From") ?? "").first ?? String(localized: "unknown sender")
            let date = (fw.root.header("Date").flatMap(MIME.parseDate)).map { Fmt.medium.string(from: $0) }
            let rows = [(String(localized: "From"), fw.header("From")), (String(localized: "Date"), date), (String(localized: "To"), fw.header("To")),
                        (String(localized: "Cc"), fw.header("Cc")), (String(localized: "Subject"), fw.header("Subject"))]
                .compactMap { label, value in value.flatMap { $0.isEmpty ? nil : "<dt>\(label)</dt><dd>\(esc($0))</dd>" } }
                .joined()
            let (body, simple) = bodyHTML(fw, id: "\(k)-fw\(offset)", forward: false, options: options)
            let chips = attachmentChips(fw, card: k, offset: offset)
            let nested = forwardedHTML(fw, card: k, options: options, offset: offset + fw.attachments.count)
            out += """
            <details class="mbv-fw" open aria-label="\(String(localized: "Forwarded email from \(esc(sender))"))">
            <summary class="mbv-fw-head">Forwarded Email\(signedTag(fw))</summary>
            <dl class="mbv-fw-meta">\(rows)</dl>
            <div class="mbv-body mbv-fw-body\(simple ? " mbv-simple" : "")">\(body)</div>
            \(chips.isEmpty ? "" : "<div class=\"mbv-atts\" role=\"group\" aria-label=\"\(String(localized: "Attachments"))\">\(chips)</div>")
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
        case .invitation: kind = String(localized: "Invitation")
        case .cancellation: kind = String(localized: "Cancelled")
        case .reply: kind = String(localized: "Reply")
        }
        let title = ev.title.isEmpty ? String(localized: "(no title)") : ev.title
        var rows: [(String, String)] = []
        if ev.kind == .reply, let who = ev.replier, let answer = ev.answer { rows.append((String(localized: "Answer"), "\(who) \(answer)")) }
        if let w = ev.whenText() { rows.append((String(localized: "When"), w)) }
        if let l = ev.location { rows.append((String(localized: "Where"), l)) }
        if let o = ev.organizer { rows.append((String(localized: "Organizer"), o)) }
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

    /// "Signed" tag beside the sender (S-049); hover explains that Mboxer doesn't check the signature.
    static func signedTag(_ msg: ParsedMessage) -> String {
        guard msg.security == .signed else { return "" }
        let help = "The sender signed this email. Mboxer doesn't check signatures; open it in Mail to verify."
        return " <span class=\"mbv-sig\" title=\"\(esc(help))\">\(sealIcon)Signed</span>"
    }

    /// The sender check as a badge beside the name ("Verified", "Not verified", or "Delivery" when only the route was
    /// recorded) and, toggled by it, a panel: the verdict, each check, then the servers the email passed (S-105, S-106,
    /// S-116). A label for a checkbox, so it opens without page script; Escape closes it (ReaderView). Both read what the
    /// receiving server recorded; Check senders online fills `.mbv-online` afterwards (S-124).
    static func trust(_ msg: ParsedMessage, card k: Int) -> (badge: String, panel: String) {
        let headers = msg.root.headers
        let hops = Trust.route(headers)
        let verdict = Trust.verdict(headers)
        guard verdict != nil || !hops.isEmpty else { return ("", "") }
        let id = "mbv-tt\(k)"
        let badge: String, title: String, note: String
        switch verdict {
        case .verified(let signer)?:
            badge = "<label class=\"mbv-badge mbv-ok\" for=\"\(id)\" title=\"\(String(localized: "Show who signed this email and its route"))\">\(sealIcon)<span class=\"mbv-bt\">\(String(localized: "Verified"))</span></label>"
            title = "<div class=\"mbv-tp-title mbv-ok\">\(sealIcon)\(signer.isEmpty ? String(localized: "Verified") : String(localized: "Verified: signed by \(esc(signer))"))</div>"
            note = signer.isEmpty ? String(localized: "When this email arrived, the receiving server confirmed its signature. Mboxer reads that record.")
                : String(localized: "When this email arrived, the receiving server confirmed its signature from \(esc(signer)). Mboxer reads that record.")
        case .notVerified(let failed)?:
            let checks = failed.formatted(.list(type: .and))
            badge = "<label class=\"mbv-badge mbv-warn\" for=\"\(id)\" title=\"\(String(localized: "Show why this sender isn't verified"))\">\(warnIcon)<span class=\"mbv-bt\">\(String(localized: "Not verified"))</span></label>"
            title = "<div class=\"mbv-tp-title mbv-warn\">\(warnIcon)\(String(localized: "Sender not verified: \(esc(checks)) failed"))</div>"
            note = String(localized: "The sender may not be who it claims to be. When this email arrived, the receiving server's \(esc(checks)) check failed.")
        case nil:
            badge = "<label class=\"mbv-badge\" for=\"\(id)\" title=\"\(String(localized: "Show the servers this email passed"))\">\(routeIcon)<span class=\"mbv-bt\">\(String(localized: "Delivery"))</span></label>"
            title = ""
            note = ""
        }
        let checks = Trust.checks(headers).map { c in
            "<span class=\"mbv-check mbv-\(c.result == "pass" ? "ok" : ["fail", "softfail", "permerror"].contains(c.result) ? "warn" : "none")\">\(c.name) <b>\(esc(c.result))</b></span>"
        }.joined()
        var lastDay: DateComponents?
        let items = hops.map { h -> String in
            guard h.from != nil || h.by != nil || h.date != nil else { return "<li><code>\(esc(h.raw))</code></li>" }
            var meta = h.tls ? lockIcon : ""
            if let d = h.date {   // the date once, then only the time while it stays the same day
                let day = Calendar.current.dateComponents([.year, .month, .day], from: d)
                meta += esc(day == lastDay ? Fmt.time.string(from: d) : Fmt.medium.string(from: d))
                lastDay = day
            }
            if let delay = h.delay, h.isOdd {
                meta += delay < 0 ? " <span class=\"mbv-odd\">earlier than the step before</span>"
                    : " <span class=\"mbv-odd\">\(esc(Self.duration.string(from: delay) ?? "")) later</span>"
            }
            let route = "\(esc(middle(h.from ?? "?"))) → \(esc(middle(h.by ?? "?")))"
            return "<li title=\"\(esc(h.raw))\"><span class=\"mbv-hop\"><span>\(route)</span><span class=\"mbv-hop-meta\">\(meta)</span></span></li>"
        }.joined()
        let route = hops.isEmpty ? "" : """
            <div class="mbv-tp-sub">\(String(inflecting: "Delivery · ^[\(hops.count) server](inflect: true), oldest first"))</div>\
            <ol class="mbv-hops">\(items)</ol>
            """
        let panel = """
            <input type="checkbox" class="mbv-tt" id="\(id)" aria-label="\(String(localized: "Sender check and delivery"))"\(Snapshot.openDelivery ? " checked" : "")>\
            <div class="mbv-tp" role="region" aria-label="\(String(localized: "Sender check and delivery"))">\(title)\
            \(note.isEmpty ? "" : "<p class=\"mbv-tp-note\">\(note)</p>")\
            \(checks.isEmpty ? "" : "<div class=\"mbv-tp-checks\">\(checks)</div>")<p class="mbv-online" id="mbv-on\(k)"></p>\(route)</div>
            """
        return (badge, panel)
    }

    /// The end of the sender panel (S-124): the online check's outcome, or how to turn it on.
    static func online(_ o: OnlineCheck.Outcome?, on: Bool) -> String {
        guard on else {
            let link = "<a href=\"mboxer-privacy:onlineCheck\">\(String(localized: "Check senders online"))</a>"
            return String(localized: "To check this email’s signature again online, turn on \(link) in Settings.")
        }
        guard let o else { return String(localized: "Checking online…") }
        return o.tone.isEmpty ? esc(o.text) : "<span class=\"mbv-\(o.tone)\">\(esc(o.text))</span>"
    }

    /// "duzpr83cu001.outbound.protection.outlook.com" → "duzpr83cu001.ou…ion.outlook.com": the ends name the server.
    static func middle(_ host: String, max: Int = 36) -> String {
        guard host.count > max else { return host }
        let keep = (max - 1) / 2
        return host.prefix(keep) + "…" + host.suffix(max - 1 - keep)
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
    static let routeIcon = "<svg viewBox=\"0 0 16 16\" aria-hidden=\"true\"><circle cx=\"3.5\" cy=\"12.5\" r=\"1.8\"/><circle cx=\"12.5\" cy=\"3.5\" r=\"1.8\"/><path d=\"M5.3 12.5H10a2.5 2.5 0 0 0 0-5H6a2.5 2.5 0 0 1 0-5h4.7\"/></svg>"
    static let lockIcon = "<svg viewBox=\"0 0 16 16\" aria-hidden=\"true\"><rect x=\"3\" y=\"7\" width=\"10\" height=\"7.5\" rx=\"2\"/><path d=\"M5.5 7V5a2.5 2.5 0 0 1 5 0v2\"/></svg>"

    /// Styles for the pieces above; same steps as the card CSS (8/12/16 px, 16 and 12 px radii).
    static let partsCSS = """
    <style>
    .mbv-badge{display:inline-flex;align-items:center;gap:4px;margin-left:8px;padding:0 8px;height:20px;border-radius:999px;vertical-align:1px;
    font-size:11px;font-weight:600;cursor:pointer;color:var(--dim);background:var(--chip);border:1px solid var(--chip-edge)}
    .mbv-badge.mbv-ok{color:#1a7f37;background:rgba(26,127,55,.10);border-color:rgba(26,127,55,.25)}
    .mbv-badge.mbv-warn{color:#b35900;background:rgba(179,89,0,.10);border-color:rgba(179,89,0,.28)}
    .mbv-ok,.mbv-check.mbv-ok b{color:#1a7f37}.mbv-warn,.mbv-odd,.mbv-check.mbv-warn b{color:#b35900}
    @media (prefers-color-scheme:dark){.mbv-ok,.mbv-check.mbv-ok b{color:#3fb950}.mbv-warn,.mbv-odd,.mbv-check.mbv-warn b{color:#f0a040}
    .mbv-badge.mbv-ok{color:#3fb950;background:rgba(63,185,80,.14);border-color:rgba(63,185,80,.3)}
    .mbv-badge.mbv-warn{color:#f0a040;background:rgba(240,160,64,.14);border-color:rgba(240,160,64,.32)}}
    .mbv-badge:hover{filter:brightness(.95)}
    .mbv-card:not([open]) .mbv-badge{display:none}   /* closed cards show the snippet only */
    .mbv-card:has(.mbv-tt:checked) .mbv-badge{box-shadow:inset 0 1px 2px rgba(0,0,0,.18)}
    .mbv-card:has(.mbv-tt:focus-visible) .mbv-badge{outline:3px solid var(--focus);outline-offset:1px}
    .mbv-badge svg,.mbv-tp svg{width:12px;height:12px;flex:0 0 auto;fill:none;stroke:currentColor;stroke-width:1.4;stroke-linecap:round;stroke-linejoin:round}   /* grid: ok icon stroke width */
    .mbv-tt{position:absolute;opacity:0;width:1px;height:1px;margin:0;pointer-events:none}
    .mbv-tt:not(:checked)+.mbv-tp{display:none}
    .mbv-tp{margin:0 16px 12px 60px;padding:12px 16px;border-radius:12px;background:var(--chip);border:1px solid var(--chip-edge);
    font-size:12px;line-height:20px;color:var(--text)}   /* 60px: lines up with the To/Cc labels */
    .mbv-tp-title{display:flex;align-items:center;gap:4px;font-size:13px;font-weight:600}
    .mbv-tp-title svg{width:14px;height:14px}
    .mbv-tp-note{margin:4px 0 8px;color:var(--dim)}
    .mbv-tp-checks{display:flex;flex-wrap:wrap;gap:8px;margin-bottom:12px}
    .mbv-check{padding:0 8px;border-radius:999px;background:var(--hover);color:var(--dim)}
    .mbv-check b{font-weight:600}
    .mbv-tp-sub{font-size:11px;font-weight:600;color:var(--dim)}
    .mbv-online{margin:0 0 12px;color:var(--dim)}.mbv-online a{color:var(--accent,-apple-system-control-accent);text-decoration:none;font-weight:600}.mbv-online:empty{display:none}   /* filled by HTMLView (S-124) */
    .mbv-hops{margin:4px 0 0;padding-left:20px;color:var(--dim)}
    .mbv-hops li{padding:2px 0}
    .mbv-hop{display:flex;flex-wrap:wrap;column-gap:12px;min-width:0}   /* narrow: time and delay wrap under the servers */
    .mbv-hop>span:first-child{flex:1 1 16em;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;color:var(--text)}
    .mbv-hop-meta{flex:0 0 auto;display:inline-flex;align-items:center;gap:4px;white-space:nowrap}
    .mbv-hops code{font-size:11px;word-break:break-all}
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
