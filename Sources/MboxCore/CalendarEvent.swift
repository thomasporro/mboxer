import Foundation

/// The first event of an iCalendar invitation (RFC 5545): what, when, where, who, and whether it is an invitation,
/// a cancellation or someone's reply.
public struct CalendarEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case invitation, cancellation, reply }
    public var kind: Kind = .invitation
    public var title = ""
    public var start: Date?
    public var end: Date?
    public var allDay = false
    public var location: String?
    public var organizer: String?
    /// For a reply: who answered and how ("accepted", "declined", "might attend").
    public var replier: String?
    public var answer: String?

    /// nil when the text has no VEVENT.
    public static func parse(_ ics: String) -> CalendarEvent? {
        var ev = CalendarEvent()
        var method = "", status = "", inEvent = false, found = false
        for line in unfold(ics) {
            let (name, params, value) = split(line)
            if name == "BEGIN", value.uppercased() == "VEVENT" { if found { break }; inEvent = true; found = true; continue }
            if name == "END", value.uppercased() == "VEVENT" { inEvent = false; continue }
            if name == "METHOD" { method = value.uppercased() }
            guard inEvent else { continue }
            switch name {
            case "SUMMARY": ev.title = unescape(value)
            case "LOCATION": ev.location = unescape(value).nilIfEmpty
            case "STATUS": status = value.uppercased()
            case "ORGANIZER": ev.organizer = person(params, value)
            case "DTSTART":
                ev.allDay = params["VALUE"]?.uppercased() == "DATE" || value.count == 8
                ev.start = date(value, tzid: params["TZID"])
            case "DTEND": ev.end = date(value, tzid: params["TZID"])
            case "ATTENDEE" where ev.answer == nil:
                switch params["PARTSTAT"]?.uppercased() {
                case "ACCEPTED": ev.answer = "accepted"
                case "DECLINED": ev.answer = "declined"
                case "TENTATIVE": ev.answer = "might attend"
                default: continue
                }
                ev.replier = person(params, value)
            default: break
            }
        }
        guard found else { return nil }
        ev.kind = method == "CANCEL" || status == "CANCELLED" ? .cancellation : method == "REPLY" ? .reply : .invitation
        if ev.kind != .reply { ev.replier = nil; ev.answer = nil }
        return ev
    }

    /// "Wed, 9 Dec 2026, 09:00–10:00", "Wed, 9 Dec 2026, all day" (en_GB; the day format follows the locale), "9 Dec – 11 Dec 2026"; nil without a start.
    public func whenText(locale: Locale = .current, timeZone: TimeZone = .current) -> String? {
        guard let start else { return nil }
        func f(_ template: String) -> DateFormatter {
            let d = DateFormatter()
            d.locale = locale
            d.timeZone = allDay ? TimeZone(identifier: "UTC")! : timeZone   // all-day dates are calendar days, not instants
            d.setLocalizedDateFormatFromTemplate(template)
            return d
        }
        let day = f("EEE d MMM yyyy"), time = f("jj:mm")
        let cal = { () -> Calendar in var c = Calendar(identifier: .gregorian); c.timeZone = day.timeZone; return c }()
        if allDay {
            // DTEND of an all-day event is the day after the last day.
            let last = end.flatMap { cal.date(byAdding: .day, value: -1, to: $0) }.flatMap { $0 > start ? $0 : nil }
            guard let last else { return "\(day.string(from: start)), all day" }
            return "\(f("d MMM").string(from: start)) – \(f("d MMM yyyy").string(from: last))"
        }
        guard let end, end > start else { return "\(day.string(from: start)), \(time.string(from: start))" }
        if cal.isDate(start, inSameDayAs: end) {
            return "\(day.string(from: start)), \(time.string(from: start))–\(time.string(from: end))"
        }
        return "\(day.string(from: start)), \(time.string(from: start)) – \(day.string(from: end)), \(time.string(from: end))"
    }

    // MARK: parsing

    /// Lines with folding undone (a line starting with a space or tab continues the previous one).
    static func unfold(_ s: String) -> [String] {
        var out: [String] = []
        for raw in s.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            if let f = raw.first, f == " " || f == "\t", !out.isEmpty { out[out.count - 1] += raw.dropFirst() } else { out.append(String(raw)) }
        }
        return out
    }

    /// "NAME;P=a;Q=\"b:c\":value" → ("NAME", ["P": "a", "Q": "b:c"], "value").
    static func split(_ line: String) -> (String, [String: String], String) {
        var quoted = false, colon: String.Index?
        for i in line.indices {
            if line[i] == "\"" { quoted.toggle() } else if line[i] == ":" && !quoted { colon = i; break }
        }
        guard let colon else { return (line.uppercased(), [:], "") }
        let head = line[..<colon].split(separator: ";")
        var params: [String: String] = [:]
        for p in head.dropFirst() {
            let kv = p.split(separator: "=", maxSplits: 1)
            if kv.count == 2 { params[kv[0].uppercased()] = kv[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
        }
        return ((head.first.map(String.init) ?? "").uppercased(), params, String(line[line.index(after: colon)...]))
    }

    static func unescape(_ s: String) -> String {
        var out = "", esc = false
        for ch in s {
            if esc { out.append(ch == "n" || ch == "N" ? "\n" : ch); esc = false } else if ch == "\\" { esc = true } else { out.append(ch) }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// The CN name, else the address without "mailto:".
    static func person(_ params: [String: String], _ value: String) -> String? {
        if let cn = params["CN"], !cn.isEmpty { return unescape(cn) }
        let v = value.replacingOccurrences(of: "mailto:", with: "", options: .caseInsensitive)
        return v.isEmpty ? nil : v
    }

    /// 20261209 (a day), 20261209T080000Z (UTC), 20261209T090000 with a TZID (that zone; an unknown zone, such as
    /// Outlook's Windows names, falls back to the Mac's own), or floating (the Mac's own zone).
    static func date(_ v: String, tzid: String?) -> Date? {
        let digits = v.filter(\.isNumber)
        var c = DateComponents()
        guard digits.count >= 8, let y = Int(digits.prefix(4)), let mo = Int(digits.dropFirst(4).prefix(2)),
              let d = Int(digits.dropFirst(6).prefix(2)) else { return nil }
        c.year = y; c.month = mo; c.day = d
        var cal = Calendar(identifier: .gregorian)
        if digits.count >= 14, let h = Int(digits.dropFirst(8).prefix(2)), let mi = Int(digits.dropFirst(10).prefix(2)),
           let s = Int(digits.dropFirst(12).prefix(2)) {
            c.hour = h; c.minute = mi; c.second = s
            cal.timeZone = v.hasSuffix("Z") ? TimeZone(identifier: "UTC")! : tzid.flatMap(TimeZone.init(identifier:)) ?? .current
        } else {
            cal.timeZone = TimeZone(identifier: "UTC")!   // a calendar day: kept in UTC, shown in UTC (whenText)
        }
        return cal.date(from: c)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
