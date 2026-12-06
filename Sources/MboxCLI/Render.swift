import Foundation
import MboxCore

/// How `show` and `thread` print one message.
enum Render {
    struct Shown {
        var text: String
        var json: [String: Any]
    }

    /// The event an email carries (text/calendar part or .ics attachment).
    static func event(of p: ParsedMessage) -> CalendarEvent? { event(in: p.root) }

    /// From the MIME tree alone (no body decoding): fast enough to run over every candidate in a big mailbox.
    static func event(in root: MimePart) -> CalendarEvent? {
        var ics: MimePart?
        root.walk { part in
            guard ics == nil else { return }
            if part.mimeType == "text/calendar" || part.mimeType == "application/ics"
                || part.filename?.lowercased().hasSuffix(".ics") == true { ics = part }
        }
        return ics.flatMap { CalendarEvent.parse($0.decodedText()) }
    }

    static func event(_ e: CalendarEvent) -> String {
        let kind = e.kind == .invitation ? "invitation" : e.kind == .cancellation ? "cancelled" : "reply"
        var when = Fmt.minute(e.start)
        if e.allDay { when = Fmt.day(e.start) + (e.end.map { $0.timeIntervalSince(e.start ?? $0) > 86_400 ? ".." + Fmt.day($0.addingTimeInterval(-1)) : "" } ?? "") }
        else if let end = e.end { when += Fmt.day(end) == Fmt.day(e.start) ? "-" + Fmt.formatter("HH:mm").string(from: end) : ".." + Fmt.minute(end) }
        var parts = [kind, "\"\(e.title)\"", when]
        if let l = e.location, !l.isEmpty { parts.append("at " + l) }
        if let o = e.organizer, !o.isEmpty { parts.append("by " + o) }
        if let who = e.replier, let a = e.answer { parts.append("\(who) \(a)") }
        return parts.joined(separator: ", ")
    }

    static func eventJSON(_ e: CalendarEvent) -> [String: Any] {
        ["kind": "\(e.kind)", "title": e.title, "start": Fmt.iso(e.start), "end": Fmt.iso(e.end), "allDay": e.allDay,
         "location": e.location ?? NSNull(), "organizer": e.organizer ?? NSNull(), "answer": e.answer ?? NSNull()]
    }

    /// Pictures shown inside the HTML (cid: images): listed by `atts`, left out of the short `Att:` line.
    static func isInline(_ part: MimePart) -> Bool {
        part.contentID != nil && part.mimeType.hasPrefix("image/")
            && part.header("Content-Disposition")?.lowercased().hasPrefix("attachment") != true
    }

    /// Attachments as "1 invoice.pdf 120K; 3 photo.jpg 2.1M (+2 inline)".
    static func attLine(_ atts: [MimePart]) -> String? {
        let listed = atts.enumerated().filter { !isInline($0.element) }
        let inline = atts.count - listed.count
        guard !atts.isEmpty else { return nil }
        var s = listed.map { "\($0.offset + 1) \($0.element.displayName) \(Fmt.size($0.element.approximateSize))" }.joined(separator: "; ")
        if inline > 0 { s += (s.isEmpty ? "" : " ") + "(+\(inline) inline)" }
        return s
    }

    static func attJSON(_ atts: [MimePart]) -> [[String: Any]] {
        atts.enumerated().map { ["n": $0.offset + 1, "name": $0.element.displayName, "type": $0.element.mimeType,
                                 "size": $0.element.approximateSize, "inline": isInline($0.element)] }
    }

    /// One message: compact headers, then its text. `brief` (threads) keeps only a `## id date sender` line on top.
    static func message(_ m: MessageMeta, _ p: ParsedMessage, _ o: TextOptions, max: Int, from: Int, brief: Bool) -> Shown {
        var head: [String] = []
        let atts = p.allAttachments
        if brief {
            head.append("## \(m.id) \(Fmt.minute(m.date)) \(Fmt.sender(m))")
        } else {
            head.append("#\(m.id) \(Fmt.minute(m.date))")
            head.append("From: \(m.from)")
            if let to = p.header("To"), !to.isEmpty { head.append("To: " + Fmt.names(to)) }
            if let cc = p.header("Cc"), !cc.isEmpty { head.append("Cc: " + Fmt.names(cc)) }
            head.append("Subject: " + Fmt.subject(m.subject))
            if !m.labels.isEmpty { head.append("Labels: " + m.labels.joined(separator: ", ")) }
        }
        if let a = attLine(atts) { head.append("Att: " + a) }
        let ev = event(of: p)
        if let ev { head.append("Event: " + event(ev)) }
        switch p.security {
        case .signed: head.append("Signed")
        case .encrypted: head.append("Encrypted: no readable text")
        default: break
        }

        var r = TextRender.body(p, subject: m.subject, o)
        // Forwarded emails carry the content of a "Fwd:" message: show them under it.
        for fw in p.forwarded {
            let b = TextRender.body(fw, subject: "Fwd:", TextOptions(quotes: true, fullLinks: o.fullLinks, shortLink: o.shortLink), links: r.links)
            let fwHead = ["From", "Date", "Subject"].compactMap { k in fw.header(k).map { "\(k): \($0)" } }.joined(separator: "\n")
            r.text += "\n\n---- forwarded\n" + fwHead + "\n\n" + b.text
            r.links = b.links
            r.shortened += b.shortened
        }
        let (body, cut) = TextRender.clip(r.text, max: max, from: from)
        var notes: [String] = []
        if r.quotesCut { notes.append("quoted history cut: --quotes") }
        if r.shortened > 0 { notes.append("\(r.shortened) links shortened: mbox links \(m.id)") }
        if let cut { notes.append(cut) }

        var text = head.joined(separator: "\n")
        if !body.isEmpty { text += (brief ? "\n" : "\n\n") + body }
        if !notes.isEmpty { text += "\n[" + notes.joined(separator: "; ") + "]" }

        var json: [String: Any] = [
            "id": m.id, "date": Fmt.iso(m.date), "from": m.from, "subject": m.subject, "labels": m.labels,
            "to": p.header("To") ?? "", "cc": p.header("Cc") ?? "", "thread": m.thread,
            "attachments": attJSON(atts), "text": body, "links": r.links, "quotesCut": r.quotesCut,
        ]
        if let ev { json["event"] = eventJSON(ev) }
        if p.security != .none { json["security"] = p.security == .signed ? "signed" : "encrypted" }
        if let cut { json["cut"] = cut }
        return Shown(text: text, json: json)
    }
}
