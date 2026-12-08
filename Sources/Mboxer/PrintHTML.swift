import Foundation
import MboxCore

/// The PDF's page: a printed-email document, not the reader's cards. A document header, then each email oldest first
/// with labelled From/To/Cc/Bcc/Date rows, its attachments and its full text (quoted history included, nothing folded).
enum PrintHTML {
    static func esc(_ s: String) -> String { MIME.escapeHTML(s) }

    static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .long
        f.timeStyle = .short
        return f
    }()
    static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .long
        return f
    }()

    static func subject(_ items: [ConversationItem]) -> String {
        let s = items.last?.msg.header("Subject")?.trimmingCharacters(in: .whitespaces) ?? ""
        return s.isEmpty ? String(localized: "(no subject)") : s
    }

    static func build(_ items: [ConversationItem], mailbox: String, exported: Date = Date()) -> String {
        let title = subject(items)
        let kind = items.count > 1 ? String(inflecting: "Conversation · ^[\(items.count) message](inflect: true)") : String(localized: "Message")
        var out = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src data:; style-src 'unsafe-inline'; font-src data:\">"
        out += css
        out += """
        <header class="p-doc"><h1>\(esc(title))</h1>
        <p>\(esc(kind)) · \(esc(mailbox)) · Exported \(esc(dayFormat.string(from: exported)))</p></header>
        """
        for it in items {   // oldest first: a document reads top to bottom
            out += message(it, docSubject: title)
        }
        return out
    }

    static func message(_ it: ConversationItem, docSubject: String) -> String {
        let root = it.msg.root
        var rows: [(String, String)] = []
        rows.append((String(localized: "From"), people(root.header("From") ?? it.meta.from)))
        for (h, label) in [("To", String(localized: "To")), ("Cc", String(localized: "Cc")), ("Bcc", String(localized: "Bcc"))] {
            if let raw = root.header(h), !raw.isEmpty { rows.append((label, people(raw))) }
        }
        rows.append((String(localized: "Date"), esc(it.meta.date.map { dateFormat.string(from: $0) } ?? String(localized: "Unknown"))))
        let subject = it.msg.header("Subject") ?? ""
        if !subject.isEmpty && subject != docSubject { rows.append((String(localized: "Subject"), esc(subject))) }
        let atts = it.msg.attachments.filter { p in
            !(p.contentID.map { !$0.isEmpty && (it.msg.html ?? "").contains("cid:\($0)") } ?? false)
        }
        if !atts.isEmpty {
            rows.append((String(localized: "Attachments"), atts.map { p in
                "\(esc(p.isTNEF ? String(localized: "winmail.dat (Outlook formatting)") : p.displayName)) <span class=\"p-dim\">(\(ByteCountFormatter.string(fromByteCount: Int64(p.approximateSize), countStyle: .file)))</span>"
            }.joined(separator: "<br>")))
        }
        let meta = rows.map { "<tr><th>\($0.0)</th><td>\($0.1)</td></tr>" }.joined()
        return "<article class=\"p-msg\"><table class=\"p-head\">\(meta)</table>\(ConversationHTML.eventHTML(it.msg.event))"
            + "<div class=\"p-body\">\(body(it.msg))</div>\(forwarded(it.msg))</article>"
    }

    static func body(_ msg: ParsedMessage) -> String {
        if msg.security == .encrypted {
            return "<p class=\"p-dim\">\(String(localized: "This email is encrypted. Mboxer can't read it. Export it as an email file (.eml) and open it in Mail with your key."))</p>"
        } else if let h = msg.displayHTML, !h.isEmpty {
            return HTMLBalance.balance(h)   // stays inside its own article (S-064)
        } else if let t = msg.plainText, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "<pre>\(esc(t))</pre>"
        }
        return "<p class=\"p-dim\"><i>(no text)</i></p>"
    }

    /// Forwarded emails as insets, as the reader shows them (S-066): labelled headers, attachments, text, their own forwards.
    static func forwarded(_ msg: ParsedMessage) -> String {
        msg.forwarded.map { fw in
            var rows: [(String, String)] = [("From", people(fw.header("From") ?? ""))]
            if let d = fw.root.header("Date").flatMap(MIME.parseDate) { rows.append((String(localized: "Date"), esc(dateFormat.string(from: d)))) }
            for (h, label) in [("To", String(localized: "To")), ("Cc", String(localized: "Cc"))] { if let raw = fw.header(h), !raw.isEmpty { rows.append((label, people(raw))) } }
            if let s = fw.header("Subject"), !s.isEmpty { rows.append((String(localized: "Subject"), esc(s))) }
            if !fw.attachments.isEmpty { rows.append((String(localized: "Attachments"), fw.attachments.map { esc($0.displayName) }.joined(separator: "<br>"))) }
            let meta = rows.map { "<tr><th>\($0.0)</th><td>\($0.1)</td></tr>" }.joined()
            return "<section class=\"p-fw\"><div class=\"p-fw-head\">\(String(localized: "Forwarded Email"))</div><table class=\"p-head\">\(meta)</table>"
                + "\(ConversationHTML.eventHTML(fw.event))<div class=\"p-body\">\(body(fw))</div>\(forwarded(fw))</section>"
        }.joined()
    }

    /// "Anna Rossi <anna@example.com>, Bruno <b@x.it>": every recipient with the address, nothing folded.
    static func people(_ raw: String) -> String {
        let entries = addressEntries(raw)
        guard !entries.isEmpty else { return esc(MIME.decodeWords(raw)) }
        return entries.map { e in
            e.addr == e.name || e.addr.isEmpty ? esc(e.name)
                : "\(esc(e.name)) <span class=\"p-dim\">&lt;\(esc(e.addr))&gt;</span>"
        }.joined(separator: ", ")
    }

    static let css = """
    <style>
    :root{color-scheme:light}
    html,body{margin:0;padding:0;background:#fff;color:#1d1d1f;font:12px/1.45 -apple-system,"Helvetica Neue",sans-serif}
    html,body{margin:0!important;padding:0!important;width:auto!important;max-width:none!important}   /* an email's own <body style> merges here */
    .p-doc{padding:0 0 12px;border-bottom:2px solid #1d1d1f;margin-bottom:20px}
    .p-doc h1{font:700 20px/1.25 -apple-system,sans-serif;margin:0 0 4px}
    .p-doc p{margin:0;color:#5e5e63;font-size:11px}
    .p-msg{margin:0 0 28px}
    .p-msg+.p-msg{border-top:1px solid #c7c7cc;padding-top:20px}
    .p-head{border-collapse:collapse;width:100%;margin:0 0 12px;font-size:11px;line-height:16px}
    .p-head th{text-align:right;vertical-align:top;color:#5e5e63;font-weight:500;width:72px;padding:0 12px 0 0;white-space:nowrap}
    .p-head td{color:#1d1d1f;overflow-wrap:anywhere}
    .p-head tr:first-child td{font-weight:600}
    .p-dim{color:#6e6e73;font-weight:400}
    .p-body{overflow-wrap:anywhere}
    .p-body pre{white-space:pre-wrap;font:inherit;margin:0}
    .p-body img{max-width:100%!important;height:auto!important}
    .p-body table{max-width:100%!important}
    .p-body blockquote{margin:8px 0;padding-left:12px;border-left:2px solid #c7c7cc;color:#3a3a3c}
    .p-fw{margin:14px 0 0;padding:10px 12px;border:1px solid #d1d1d6;border-radius:8px;break-inside:avoid-page}
    .p-fw-head{font-weight:600;font-size:11px;color:#5e5e63;margin:0 0 6px}
    .mbv-event{display:flex;gap:12px;margin:0 0 12px;padding:10px 12px;border:1px solid #d1d1d6;border-radius:8px;break-inside:avoid}
    .mbv-ev-cancel .mbv-ev-title{text-decoration:line-through}
    .mbv-ev-tile{width:44px;text-align:center;border:1px solid #d1d1d6;border-radius:6px;padding:2px 0;flex:none}
    .mbv-ev-tile span{display:block;font-size:9px;font-weight:600;color:#c0392b}
    .mbv-ev-tile b{display:block;font-size:18px;line-height:22px}
    .mbv-ev-kind{font-size:10px;font-weight:600;color:#5e5e63;text-transform:uppercase}
    .mbv-ev-title{font-weight:600;font-size:13px;margin:0 0 4px}
    .mbv-ev-meta{display:grid;grid-template-columns:auto 1fr;gap:0 10px;margin:0;font-size:11px}
    .mbv-ev-meta dt{color:#5e5e63} .mbv-ev-meta dd{margin:0}
    </style>
    """
}
