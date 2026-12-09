import Foundation

/// Gmail-style search. Words must all match (sender, recipients, subject, attachment names or body);
/// "exact phrase", -exclude, OR, and the operators from: to: cc: bcc: subject: label: category: in: is:
/// is:unreadable has:attachment filename: type: attachment: larger: smaller: size: after: before: older: newer: older_than: newer_than:
/// person: (every address of a person, S-104).
public struct SearchQuery: Sendable {
    public enum Field: Sendable { case text, attachmentText, from, to, subject, name, list, label, category, filename, type, attachment, unreadable, unread, larger, smaller, after, before }

    public struct Term: Sendable {
        public var field: Field
        public var value = ""            // normalized
        public var number = 0            // bytes, for larger/smaller
        public var date = Date.distantPast
        public var negated = false
    }

    /// All groups must match; any term of a group may (OR).
    public private(set) var groups: [[Term]] = []
    public var isEmpty: Bool { groups.isEmpty }
    /// Plain words and phrases, which also need the body index.
    /// The query asks for a label by name (`in:deleted`, `label:deleted`), so the list must not hide those messages.
    public func mentionsLabel(_ key: String) -> Bool { groups.joined().contains { $0.field == .label && $0.value == key } }
    /// Keys for the text indexes: plain words as they are, `attachment:` words after `attachmentPrefix`.
    public var textTerms: [String] {
        Array(Set(groups.joined().compactMap { t in
            t.field == .text ? t.value : t.field == .attachmentText ? Self.attachmentPrefix + t.value : nil
        }))
    }
    public static let attachmentPrefix = "\u{1}"
    /// Positive plain words and phrases to highlight in the reader body, longest first and deduplicated (S-051).
    public var highlightTerms: [String] {
        var seen = Set<String>(), out: [String] = []
        for t in groups.joined() where !t.negated && t.field == .text && !t.value.isEmpty {
            if seen.insert(t.value).inserted { out.append(t.value) }
        }
        return out.sorted { ($0.count, $1) > ($1.count, $0) }
    }

    static let operators: Set<String> = ["from", "to", "cc", "bcc", "deliveredto", "subject", "label", "category", "in", "is",
        "has", "filename", "type", "list", "attachment", "larger", "smaller", "size", "after", "before", "older", "newer", "older_than", "newer_than",
        "person"]

    /// System label keys by the name used in in:/is: (from `SystemLabel`).
    static let systemLabels: [String: [String]] = {
        var d = Dictionary(uniqueKeysWithValues: SystemLabel.all.map { ($0.key, $0.keys) })
        for (alias, key) in SystemLabel.aliases { d[alias] = d[key] }
        return d
    }()
    static let categories: [String: [String]] = [
        "primary": ["personali", "personal", "primary"], "personal": ["personali", "personal"], "social": ["social"],
        "promotions": ["promozioni", "promotions"], "updates": ["aggiornamenti", "updates"], "forums": ["forum", "forums"],
        "purchases": ["acquisti", "purchases"], "travel": ["viaggi", "travel"],
    ]
    /// How Takeout prefixes Gmail's categories ("Categoria: Promozioni"); the sidebar reads it too.
    public static let categoryPrefixes = ["Categoria: ", "Category: ", "Category "]

    /// `people` expands `person:`; without it, or when the person isn't found, `person:x` searches names like `@x`.
    public init(_ s: String, now: Date = Date(), calendar: Calendar = .current, people: People? = nil) {
        var joinNext = false
        for tok in Self.tokens(s) {
            if tok == "OR" || tok == "|" { joinNext = !groups.isEmpty; continue }
            if tok == "AND" { continue }
            let (neg, op, raw) = Self.split(tok)
            if op == "person", !raw.isEmpty, let addresses = people?.addresses(of: raw) {
                // from:a OR to:a OR from:b …; negated, none of them may match (one group each)
                let terms = addresses.map(MboxSearch.normalize).flatMap {
                    [Term(field: .from, value: $0, negated: neg), Term(field: .to, value: $0, negated: neg)]
                }
                if neg { groups += terms.map { [$0] } } else if joinNext { groups[groups.count - 1] += terms } else { groups.append(terms) }
                joinNext = false
                continue
            }
            guard !raw.isEmpty, var term = Self.term(op, raw, now: now, calendar: calendar) else { continue }
            term.negated = term.negated != neg
            if joinNext { groups[groups.count - 1].append(term) } else { groups.append([term]) }
            joinNext = false
        }
    }

    public func matches(_ f: SearchFields, body: (String) -> Bool) -> Bool {
        groups.allSatisfy { g in g.contains { $0.matches(f, body) != $0.negated } }
    }

    /// One attachment against the `type:` terms (S-150), so the Attachments page shows the PDFs, not every file of
    /// the emails that have one. Groups with other terms were already checked on the email.
    public func matchesDocument(_ type: GalleryItem.DocumentType?) -> Bool {
        groups.allSatisfy { g in !g.allSatisfy { $0.field == .type } || g.contains { $0.isType(type) != $0.negated } }
    }

    // MARK: tokens

    /// Whitespace-separated tokens; quoted runs (also after "op:") stay together. Parentheses are ignored.
    public static func tokens(_ s: String) -> [String] {
        var out: [String] = [], cur = "", quoted = false
        for ch in s {
            if ch == "\"" { quoted.toggle(); cur.append(ch); continue }
            if !quoted, ch.isWhitespace || ch == "(" || ch == ")" {
                if !cur.isEmpty { out.append(cur); cur = "" }
                continue
            }
            cur.append(ch)
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    /// (negated, lowercased operator if known, value without quotes).
    public static func split(_ token: String) -> (negated: Bool, op: String?, value: String) {
        var t = Substring(token), neg = false
        if t.hasPrefix("-"), t.count > 1 { neg = true; t = t.dropFirst() }
        if t.hasPrefix("@") { return (neg, "@", t.dropFirst().replacingOccurrences(of: "\"", with: "")) }   // @name
        if let c = t.firstIndex(of: ":"), !t[..<c].contains("\""), operators.contains(t[..<c].lowercased()) {
            return (neg, t[..<c].lowercased(), t[t.index(after: c)...].replacingOccurrences(of: "\"", with: ""))
        }
        return (neg, nil, t.replacingOccurrences(of: "\"", with: ""))
    }

    /// The query with every token using one of `ops` removed, then `add` appended.
    public static func replacing(_ ops: Set<String>, in q: String, with add: String?) -> String {
        var toks = tokens(q).filter { split($0).op.map { !ops.contains($0) } ?? true }
        if let add { toks.append(add) }
        return toks.joined(separator: " ")
    }

    /// Adds the token, or removes it if present (case-insensitive).
    public static func toggling(_ token: String, in q: String) -> String {
        let toks = tokens(q)
        let rest = toks.filter { $0.caseInsensitiveCompare(token) != .orderedSame }
        return (rest.count == toks.count ? toks + [token] : rest).joined(separator: " ")
    }

    public static func contains(_ token: String, in q: String) -> Bool {
        tokens(q).contains { $0.caseInsensitiveCompare(token) == .orderedSame }
    }

    // MARK: terms

    static func labelKey(_ s: String) -> String {
        MboxSearch.normalize(s).replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "/", with: "-")
    }

    static func term(_ op: String?, _ raw: String, now: Date, calendar: Calendar) -> Term? {
        let v = MboxSearch.normalize(raw)
        switch op {
        case nil: return Term(field: .text, value: v)
        case "from": return Term(field: .from, value: v)
        case "@", "person": return Term(field: .name, value: v)
        case "to", "cc", "bcc", "deliveredto": return Term(field: .to, value: v)
        case "subject": return Term(field: .subject, value: v)
        case "filename": return Term(field: .filename, value: v)
        case "list": return Term(field: .list, value: v)   // the mailing list's List-Id (S-154)
        case "type":   // a document type (S-150): type:pdf, type:spreadsheet…
            return GalleryItem.DocumentType.searchWords[v].map { Term(field: .type, number: $0.rawValue) }
        case "attachment": return Term(field: .attachmentText, value: v)   // words inside attachments (S-074)
        case "label": return Term(field: .label, value: labelKey(raw))
        case "category": return Term(field: .category, value: labelKey(raw))
        case "in", "is":
            let k = labelKey(raw)
            if k == "anywhere" || k == "all" { return nil }
            if k == "unread" { return Term(field: .unread) }                  // MailFlags.isUnread: Gmail, Thunderbird, Status
            if k == "read" { return Term(field: .unread, negated: true) }
            if k == "unreadable" { return Term(field: .unreadable) }   // headers could not be read
            return Term(field: .label, value: k)
        case "has":
            return v == "attachment" || v == "attachments" ? Term(field: .attachment) : nil
        case "larger", "size", "smaller":
            guard let n = bytes(raw) else { return nil }
            return Term(field: op == "smaller" ? .smaller : .larger, number: n)
        case "after", "newer", "before", "older":
            guard let d = date(raw) else { return nil }
            return Term(field: op == "after" || op == "newer" ? .after : .before, date: d)
        case "older_than", "newer_than":
            guard let d = relative(raw, now: now, calendar: calendar) else { return nil }
            return Term(field: op == "newer_than" ? .after : .before, date: d)
        default: return nil
        }
    }

    /// "5M", "500K", "1.5MB", "1000".
    static func bytes(_ s: String) -> Int? {
        let m = s.lowercased().trimmingCharacters(in: .whitespaces)
        guard let r = m.range(of: #"^([0-9]+(?:\.[0-9]+)?)\s*([kmg]?)b?$"#, options: .regularExpression) else { return nil }
        let t = String(m[r])
        let digits = t.prefix { $0.isNumber || $0 == "." }
        guard let n = Double(digits) else { return nil }
        let unit = t.dropFirst(digits.count).trimmingCharacters(in: .whitespaces).first
        let mult: Double = unit == "k" ? 1024 : unit == "m" ? 1_048_576 : unit == "g" ? 1_073_741_824 : 1
        return Int(n * mult)
    }

    static let dateFormats = ["yyyy/MM/dd", "yyyy-MM-dd", "yyyy/M/d", "yyyy-M-d", "MM/dd/yyyy", "M/d/yyyy"]

    /// yyyy/mm/dd, yyyy-mm-dd, mm/dd/yyyy (Gmail's formats) or Unix seconds; local midnight.
    static func date(_ s: String) -> Date? {
        if s.count >= 9, s.allSatisfy(\.isNumber), let t = TimeInterval(s) { return Date(timeIntervalSince1970: t) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.isLenient = false
        for fmt in dateFormats {
            f.dateFormat = fmt
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    /// "7d", "2w", "3m", "1y" before now.
    static func relative(_ s: String, now: Date, calendar: Calendar) -> Date? {
        guard let unit = s.lowercased().last, let n = Int(s.dropLast()) else { return nil }
        let c: Calendar.Component
        switch unit { case "h": c = .hour; case "d": c = .day; case "w": c = .weekOfYear; case "m": c = .month; case "y": c = .year; default: return nil }
        return calendar.date(byAdding: c, value: -n, to: now)
    }

    static func categoryName(_ l: String) -> String? {
        categoryPrefixes.first { l.hasPrefix($0) }.map { String(l.dropFirst($0.count)) }
    }
}

extension SearchQuery.Term {
    func isType(_ t: GalleryItem.DocumentType?) -> Bool { t?.rawValue == number }

    func matches(_ f: SearchFields, _ body: (String) -> Bool) -> Bool {
        func has(_ field: String) -> Bool { MboxSearch.contains(field, value) }
        return switch field {
        case .text: has(f.from) || has(f.to) || has(f.subject) || has(f.files) || body(value)
        case .attachmentText: body(SearchQuery.attachmentPrefix + value)
        case .from: has(f.from)
        case .to: has(f.to)
        case .subject: has(f.subject)
        case .name: has(f.names)
        case .filename: has(f.files)
        case .list: has(f.list)
        // normalize joins the names with spaces: each name's last word carries its extension
        case .type: f.files.split(separator: " ").contains { isType(GalleryItem.DocumentType(fileName: String($0))) }
        case .attachment: f.hasAttachment
        case .unreadable: f.failed
        case .unread: MailFlags.isUnread(keys: f.labels)
        case .label:
            f.labels.contains { $0 == value || SearchQuery.systemLabels[value]?.contains($0) == true }
        case .category:
            f.categories.contains { $0 == value || SearchQuery.categories[value]?.contains($0) == true }
        case .larger: f.size > number
        case .smaller: f.size < number
        case .after: (f.date ?? .distantPast) >= date
        case .before: f.date.map { $0 < date } ?? false
        }
    }
}

/// A message's searchable header data, folded once when the mailbox opens.
public struct SearchFields: Sendable {
    public let from, to, subject, files, list: String
    /// Sender and recipient names, never addresses, one per line, for @name.
    public let names: String
    public let labels, categories: [String]
    public let size: Int
    public let date: Date?
    public let hasAttachment: Bool
    public let failed: Bool

    /// Fields of every message, on all cores (folding 21k headers takes ~0.5 s on one).
    public static func all(_ ms: [MessageMeta]) -> [SearchFields] {
        var out = [SearchFields?](repeating: nil, count: ms.count)
        out.withUnsafeMutableBufferPointer { buf in
            let b = buf
            DispatchQueue.concurrentPerform(iterations: ms.count) { b[$0] = SearchFields(ms[$0]) }
        }
        return out.map { $0! }
    }

    public init(_ m: MessageMeta) {
        from = MboxSearch.normalize(m.from)
        to = MboxSearch.normalize(m.to)
        subject = MboxSearch.normalize(m.subject)
        files = MboxSearch.normalize(m.attachments.joined(separator: "\n"))
        list = MboxSearch.normalize(m.list)
        names = MIME.addresses(m.from + ", " + m.to).map { MboxSearch.normalize($0.name) }.joined(separator: "\n")
        labels = m.labels.map(SearchQuery.labelKey)
        categories = m.labels.compactMap(SearchQuery.categoryName).map(SearchQuery.labelKey)
        size = m.length
        date = m.date
        hasAttachment = !m.attachments.isEmpty
        failed = m.failed
    }
}

/// Gmail's "search options" panel as fields, turned into a query (and filled back from one).
public struct SearchForm: Equatable, Sendable {
    public var from = "", to = "", subject = "", words = "", without = "", inAttachments = ""
    public var sizeLarger = true
    public var size: Double?
    public var sizeUnit = "M"   // "M", "K" or "" (bytes)
    public var withinDays = 0   // 0: any time
    public var date = Date()
    public var attachment = false

    public init() {}

    /// Fields from a query; parts the form has no field for stay in `words`.
    public init(_ q: String) {
        var words: [String] = [], without: [String] = []
        for tok in SearchQuery.tokens(q) {
            let (neg, op, v) = SearchQuery.split(tok)
            switch (neg, op) {
            case (false, "from"?) where from.isEmpty: from = v
            case (false, "to"?) where to.isEmpty: to = v
            case (false, "subject"?) where subject.isEmpty: subject = v
            case (false, "attachment"?) where inAttachments.isEmpty: inAttachments = v
            case (false, "has"?) where v.lowercased().hasPrefix("attachment"): attachment = true
            case (false, "larger"?), (false, "size"?), (false, "smaller"?):
                let m = v.lowercased()
                let digits = m.prefix { $0.isNumber || $0 == "." }
                if let n = Double(digits) {
                    size = n
                    sizeLarger = op != "smaller"
                    let u = m.dropFirst(digits.count).first
                    sizeUnit = u == "k" ? "K" : u == "m" ? "M" : ""
                } else { words.append(tok) }
            case (true, nil): without.append(v.contains(" ") ? "\"\(v)\"" : v)
            default: words.append(tok)
            }
        }
        self.words = words.joined(separator: " ")
        self.without = without.joined(separator: " ")
    }

    public func query(calendar: Calendar = .current) -> String {
        func q(_ s: String) -> String {
            let t = s.trimmingCharacters(in: .whitespaces)
            return t.contains(" ") && !t.hasPrefix("\"") ? "\"\(t)\"" : t
        }
        var parts: [String] = []
        if !from.trimmingCharacters(in: .whitespaces).isEmpty { parts.append("from:" + q(from)) }
        if !to.trimmingCharacters(in: .whitespaces).isEmpty { parts.append("to:" + q(to)) }
        if !subject.trimmingCharacters(in: .whitespaces).isEmpty { parts.append("subject:" + q(subject)) }
        if !inAttachments.trimmingCharacters(in: .whitespaces).isEmpty { parts.append("attachment:" + q(inAttachments)) }
        let w = words.trimmingCharacters(in: .whitespaces)
        if !w.isEmpty { parts.append(w) }
        parts += SearchQuery.tokens(without).map { "-" + $0 }
        if let size, size > 0 {
            let n = size == size.rounded() ? String(Int(size)) : String(size)
            parts.append((sizeLarger ? "larger:" : "smaller:") + n + sizeUnit)
        }
        if attachment { parts.append("has:attachment") }
        if withinDays > 0 {
            let day = calendar.startOfDay(for: date)
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy/MM/dd"
            if let a = calendar.date(byAdding: .day, value: -withinDays, to: day),
               let b = calendar.date(byAdding: .day, value: withinDays + 1, to: day) {
                parts.append("after:" + f.string(from: a))
                parts.append("before:" + f.string(from: b))
            }
        }
        return parts.joined(separator: " ")
    }
}
