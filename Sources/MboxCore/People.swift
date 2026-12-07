import Foundation

/// Someone who sent or received messages in the mailbox.
public struct Person: Hashable, Sendable, Identifiable {
    public let name, address: String
    /// Messages from them, and messages to them (To, Cc, Bcc).
    public let sent, received: Int
    /// Their newest message, and how many messages each year (People page, S-075).
    public var last: Date? = nil
    public var perYear: [Int: Int] = [:]
    /// Every address of someone who wrote from several (S-102), most messages first; empty for one address.
    public var addresses: [Person] = []
    public var messages: Int { sent + received }
    public var id: String { group.isEmpty ? address : People.groupPrefix + group }
    let nameKey, addressKey: String   // folded, for matching
    var names = 0      // different display names seen with this address, up to 3
    var group = ""     // the name key its addresses share, when grouped
}

/// Everyone in the mailbox, for search suggestions. Built once per mailbox (off the main thread).
public struct People: Sendable {
    public enum Role: Sendable { case sender, recipient, anyone }
    /// One row per address: `from:` and `to:` completion stay literal.
    public let all: [Person]
    /// One row per person: addresses that share a name grouped (People page, S-102).
    public let persons: [Person]
    static let groupPrefix = "person:"

    public init(_ messages: [MessageMeta] = []) {
        var byAddress: [String: (name: String, address: String, sent: Int, received: Int, last: Date?, years: [Int: Int], names: Set<String>)] = [:]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        func add(_ list: String, sent: Bool, date: Date?, year: Int?) {
            for (name, address) in MIME.addresses(list) where address.contains("@") {
                let k = address.lowercased()
                var p = byAddress[k] ?? (name, address, 0, 0, nil, [:], [])
                if p.name.isEmpty { p.name = name }
                if p.names.count < 3, !name.isEmpty { p.names.insert(name.lowercased()) }
                if sent { p.sent += 1 } else { p.received += 1 }
                if let date, p.last.map({ date > $0 }) ?? true { p.last = date }
                if let year { p.years[year, default: 0] += 1 }
                byAddress[k] = p
            }
        }
        for m in messages {
            let year = m.date.map { calendar.component(.year, from: $0) }
            add(m.from, sent: true, date: m.date, year: year)
            add(m.to, sent: false, date: m.date, year: year)
        }
        all = byAddress.values.map {
            Person(name: $0.name, address: $0.address, sent: $0.sent, received: $0.received, last: $0.last, perYear: $0.years,
                   nameKey: MboxSearch.normalize($0.name), addressKey: $0.address.lowercased(), names: $0.names.count)
        }
        .sorted(by: Self.mostFirst)
        persons = Self.grouped(all)
    }

    static func mostFirst(_ a: Person, _ b: Person) -> Bool { (a.messages, b.address) > (b.messages, a.address) }

    /// Addresses that share a display name of two or more words (in any order, accents and case folded) become one
    /// person. Role addresses (`info@`, `noreply@`, …) and addresses seen under 3+ names (shared inboxes) stay apart.
    public static func grouped(_ all: [Person]) -> [Person] {
        var groups: [String: [Int]] = [:]
        for (i, p) in all.enumerated() where p.names < 3 && !isRole(p.addressKey) {
            if let k = groupKey(p.nameKey) { groups[k, default: []].append(i) }
        }
        var out: [Person] = [], taken = Set<Int>()
        for (key, members) in groups where members.count > 1 {
            taken.formUnion(members)
            let parts = members.map { all[$0] }   // `all` is most messages first, so the first is the main address
            var perYear: [Int: Int] = [:]
            for p in parts { perYear.merge(p.perYear, uniquingKeysWith: +) }
            let top = parts[0]
            out.append(Person(name: top.name, address: top.address, sent: parts.reduce(0) { $0 + $1.sent },
                              received: parts.reduce(0) { $0 + $1.received }, last: parts.compactMap(\.last).max(),
                              perYear: perYear, addresses: parts, nameKey: top.nameKey, addressKey: top.addressKey, group: key))
        }
        out += all.indices.lazy.filter { !taken.contains($0) }.map { all[$0] }
        return out.sorted(by: mostFirst)
    }

    /// "Rossi, Mario" and "mario rossi" give the same key; one word ("Mario") or an address as a name gives none.
    static func groupKey(_ folded: String) -> String? {
        guard !folded.contains("@") else { return nil }
        let words: [Substring] = folded.split(whereSeparator: { !$0.isLetter }).filter { $0.count > 1 }
        return words.count >= 2 ? words.sorted().joined(separator: " ") : nil
    }

    static let roles: Set<String> = ["info", "support", "help", "admin", "contact", "hello", "office", "team", "sales",
                                     "billing", "service", "news", "newsletter", "marketing", "alerts", "updates",
                                     "postmaster", "mailer-daemon", "bounce", "reply", "notifications", "notification"]

    static func isRole(_ address: String) -> Bool {
        let local = address.prefix { $0 != "@" }
        return roles.contains(String(local)) || ["noreply", "no-reply", "donotreply", "do-not-reply", "notif"].contains { local.contains($0) }
    }

    /// A row of `persons`, or one of their addresses.
    public func find(_ id: Person.ID) -> Person? {
        for p in persons {
            if p.id == id { return p }
            if let a = p.addresses.first(where: { $0.id == id }) { return a }
        }
        return nil
    }

    /// Columns of the People page (S-090).
    public enum Sort: String, CaseIterable, Sendable { case name, address, messages, sent, received, last }

    /// Every person sorted by one column, ties by address. Compares precomputed folded keys, so 20,000 people sort in a few ms
    /// where a localized compare took far longer.
    public func sorted(by column: Sort, ascending: Bool) -> [Person] {
        func less(_ a: Person, _ b: Person) -> Bool {
            switch column {
            case .name:
                let x = a.nameKey.isEmpty ? a.addressKey : a.nameKey, y = b.nameKey.isEmpty ? b.addressKey : b.nameKey
                return x != y ? x < y : a.addressKey < b.addressKey
            case .address: return a.addressKey < b.addressKey
            case .messages: return (a.messages, b.addressKey) < (b.messages, a.addressKey)
            case .sent: return (a.sent, b.addressKey) < (b.sent, a.addressKey)
            case .received: return (a.received, b.addressKey) < (b.received, a.addressKey)
            case .last: return ((a.last ?? .distantPast), b.addressKey) < ((b.last ?? .distantPast), a.addressKey)
            }
        }
        return ascending ? persons.sorted(by: less) : persons.sorted { less($1, $0) }
    }

    /// People whose name (or address, unless `byName`) contains `typed`; a word starting with it ranks first,
    /// then the most messages in that role.
    public func suggest(_ typed: String, role: Role, byName: Bool = false, limit: Int = 8) -> [Person] {
        let q = MboxSearch.normalize(typed)
        func count(_ p: Person) -> Int { role == .sender ? p.sent : role == .recipient ? p.received : p.sent + p.received }
        func startsWord(_ p: Person) -> Bool {
            p.nameKey.hasPrefix(q) || p.nameKey.contains(" " + q) || (!byName && p.addressKey.hasPrefix(q))
        }
        let hits = all.filter { p in
            count(p) > 0 && (byName ? !p.nameKey.isEmpty : true)
                && (q.isEmpty || MboxSearch.contains(p.nameKey, q) || (!byName && MboxSearch.contains(p.addressKey, q)))
        }
        if q.isEmpty { return Array(hits.sorted { count($0) > count($1) }.prefix(limit)) }
        return Array(hits.sorted { (startsWord($0) ? 1 : 0, count($0)) > (startsWord($1) ? 1 : 0, count($1)) }.prefix(limit))
    }
}

/// The word being typed at the end of a query when it asks for a person: `from:`, `to:`, `cc:`, `bcc:` or `@`.
public struct PeopleCompletion: Equatable, Sendable {
    public let role: People.Role
    public let byName: Bool
    public let typed: String
    let head, prefix: String   // query before the word; "-from:", "@", …

    public init?(_ query: String) {
        guard let last = SearchQuery.tokens(query).last, query.hasSuffix(last) else { return nil }   // nil after a space
        var word = Substring(last), neg = ""
        if word.hasPrefix("-") { neg = "-"; word = word.dropFirst() }
        let lower = word.lowercased()
        if lower.hasPrefix("@") {
            (role, byName, prefix) = (.anyone, true, neg + "@")
            word = word.dropFirst()
        } else if let op = ["from", "to", "cc", "bcc"].first(where: { lower.hasPrefix($0 + ":") }) {
            (role, byName, prefix) = (op == "from" ? .sender : .recipient, false, neg + op + ":")
            word = word.dropFirst(op.count + 1)
        } else { return nil }
        typed = word.replacingOccurrences(of: "\"", with: "")
        head = String(query.dropLast(last.count))
    }

    /// The query with the word replaced by the person, then a space to keep typing.
    public func completed(with p: Person) -> String {
        let value = byName ? (p.name.contains(" ") ? "\"\(p.name)\"" : p.name) : p.address
        return head + prefix + value + " "
    }
}
