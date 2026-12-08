import Foundation

/// Typed words as a search with filters (S-123): known people become `person:`, dates `after:`/`before:`, and
/// "attachment", "pdf", "foto" `has:attachment`; other words stay words. Italian and English. Rule-based, no model.
public enum SearchIntent {
    /// The query to run for `text`. Text that already uses operators or quotes is returned as is.
    public static func parse(_ text: String, people: People?, now: Date = Date(), calendar: Calendar = .current) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.contains(":") || trimmed.contains("\"") || trimmed.contains(" OR ")
            || trimmed.split(separator: " ").contains(where: { $0.hasPrefix("@") || $0.hasPrefix("-") }) { return trimmed }
        let typed = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        let toks = typed.map(MboxSearch.normalize)
        var persons: [String] = [], words: [String] = [], attachment = false
        var after: Date?, before: Date?
        var i = 0
        while i < toks.count {
            let t = toks[i], next = i + 1 < toks.count ? toks[i + 1] : nil, third = i + 2 < toks.count ? toks[i + 2] : nil
            // dates: two or three words first ("last month", "since march 2024", "prima del 2020")
            if let (r, n) = period(t, next, third, now: now, calendar: calendar) {
                if let a = r.after { after = a }
                if let b = r.before { before = b }
                i += n
                continue
            }
            if attachmentWords.contains(t) { attachment = true; i += 1; continue }
            if stopWords.contains(t) { i += 1; continue }
            if let people, t.count >= 3 || t.contains("@"), isPerson(t, people) {
                if let n = next, isPerson(t + " " + n, people) {   // "anna rossi": one person
                    persons.append(typed[i] + " " + typed[i + 1]); i += 2
                } else {
                    persons.append(typed[i]); i += 1
                }
                continue
            }
            words.append(typed[i]); i += 1
        }
        var parts = persons.map { $0.contains(" ") ? "person:\"\($0)\"" : "person:" + $0 } + words
        if let after { parts.append("after:" + day(after, calendar)) }
        if let before { parts.append("before:" + day(before, calendar)) }
        if attachment { parts.append("has:attachment") }
        return parts.joined(separator: " ")
    }

    /// A whole question, worth the planner when Apple Intelligence is on; short typed words use the rules.
    public static func isQuestion(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespaces).hasSuffix("?") || text.split(whereSeparator: \.isWhitespace).count >= 6
    }

    static let attachmentWords: Set<String> = ["attachment", "attachments", "attached", "allegato", "allegati", "allegata",
        "allegate", "pdf", "photo", "photos", "picture", "pictures", "image", "images", "foto", "immagine", "immagini",
        "document", "documents", "documento", "documenti", "file", "files"]
    static let stopWords: Set<String> = ["from", "to", "by", "about", "with", "the", "a", "an", "of", "in", "on", "for",
        "email", "emails", "mail", "mails", "message", "messages", "any", "all", "da", "di", "del", "della", "dei", "il", "la",
        "lo", "le", "gli", "i", "un", "una", "uno", "per", "con", "su", "sul", "sulla", "messaggio", "messaggi", "e", "and"]

    /// A whole name word (or the address) of someone in the mailbox. "ann" isn't Anna: typing must name them.
    static func isPerson(_ t: String, _ people: People) -> Bool { people.nameWords.contains(t) }

    static let months: [String: Int] = {
        var m: [String: Int] = [:]
        let en = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
        let it = ["gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto", "settembre", "ottobre", "novembre", "dicembre"]
        for (i, n) in en.enumerated() { m[n] = i + 1; m[String(n.prefix(3))] = i + 1 }
        for (i, n) in it.enumerated() { m[n] = i + 1 }
        m["may"] = 5   // "mag" would be ambiguous; English "may" only as a month
        return m
    }()

    struct Range { var after: Date?; var before: Date? }

    /// A period starting at `t`, and how many words it took.
    static func period(_ t: String, _ next: String?, _ third: String?, now: Date, calendar cal: Calendar) -> (Range, Int)? {
        let today = cal.startOfDay(for: now)
        func start(_ c: Calendar.Component, _ d: Date) -> Date { cal.dateInterval(of: c, for: d)!.start }
        func add(_ c: Calendar.Component, _ n: Int, _ d: Date) -> Date { cal.date(byAdding: c, value: n, to: d)! }
        func unit(_ w: String?) -> Calendar.Component? {
            switch w {
            case "week", "settimana": .weekOfYear
            case "month", "mese": .month
            case "year", "anno": .year
            default: nil
            }
        }
        // one named period, as a range
        func named(_ a: String, _ b: String?, _ c: String?) -> (Range, Int)? {
            switch a {
            case "today", "oggi": return (Range(after: today), 1)
            case "yesterday", "ieri": return (Range(after: add(.day, -1, today), before: today), 1)
            default: break
            }
            if a == "last" || a == "this" || a == "questa" || a == "questo" || a == "quest'anno" {
                if a == "quest'anno" { return (Range(after: start(.year, now)), 1) }
                guard let u = unit(b) else { return nil }
                let s = start(u, now)
                return a == "last" ? (Range(after: add(u, -1, s), before: s), 2) : (Range(after: s), 2)
            }
            if let u = unit(a), b == "scorso" || b == "scorsa" {   // "mese scorso", "settimana scorsa"
                let s = start(u, now)
                return (Range(after: add(u, -1, s), before: s), 2)
            }
            if let y = year(a) {
                let s = cal.date(from: DateComponents(year: y, month: 1, day: 1))!
                return (Range(after: s, before: add(.year, 1, s)), 1)
            }
            if let m = months[a], a != "may" || b.flatMap(year) != nil {   // "may" alone is a word
                let thisYear = cal.component(.year, from: now)
                let y = b.flatMap(year) ?? (m <= cal.component(.month, from: now) ? thisYear : thisYear - 1)
                let s = cal.date(from: DateComponents(year: y, month: m, day: 1))!
                return (Range(after: s, before: add(.month, 1, s)), b.flatMap(year) != nil ? 2 : 1)
            }
            return nil
        }
        switch t {
        case "since", "dal", "dalla", "dall", "after", "dopo":
            guard let n = next, let (r, k) = named(n, third, nil) else { return nil }
            return (Range(after: t == "after" || t == "dopo" ? r.before : r.after), k + 1)
        case "before", "prima", "until", "fino":
            var rest = next, after = third, skip = 1
            if (t == "prima" || t == "fino") && (rest == "del" || rest == "di" || rest == "al" || rest == "a") { rest = third; after = nil; skip = 2 }
            guard let n = rest, let (r, k) = named(n, after, nil) else { return nil }
            return (Range(before: t == "until" || t == "fino" ? r.before : r.after), k + skip)
        default:
            return named(t, next, third)
        }
    }

    static func year(_ s: String) -> Int? {
        guard s.count == 4, let y = Int(s), (1970...2100).contains(y) else { return nil }
        return y
    }

    static func day(_ d: Date, _ cal: Calendar) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d/%02d/%02d", c.year!, c.month!, c.day!)
    }
}
