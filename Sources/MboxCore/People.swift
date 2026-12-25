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
    /// Every whole name word, pair of adjacent name words, and address, folded: what `SearchIntent` calls a person.
    let nameWords: Set<String>
    /// The mailbox owner's row in `persons` (S-146): pinned first on the People page, not ranked among the others.
    public let me: Person.ID?
    let owner: String?

    public init(_ messages: [MessageMeta] = [], fixes: PeopleFixes = PeopleFixes()) {
        var byAddress: [String: (name: String, address: String, sent: Int, received: Int, last: Date?, years: [Int: Int], names: Set<String>)] = [:]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let sentLabels = Set(SystemLabel.key("sent")?.names ?? [])
        var sentFrom: [String: Int] = [:]   // From addresses of Sent mail: the owner's
        func add(_ list: String, sent: Bool, date: Date?, year: Int?, mine: Bool = false) {
            for (name, address) in MIME.addresses(list) where address.contains("@") {
                let k = address.lowercased()
                if mine { sentFrom[k, default: 0] += 1 }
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
            add(m.from, sent: true, date: m.date, year: year, mine: m.labels.contains(where: sentLabels.contains))
            add(m.to, sent: false, date: m.date, year: year)
        }
        all = byAddress.values.map {
            Person(name: $0.name, address: $0.address, sent: $0.sent, received: $0.received, last: $0.last, perYear: $0.years,
                   nameKey: MboxSearch.normalize($0.name), addressKey: $0.address.lowercased(), names: $0.names.count)
        }
        .sorted(by: Self.mostFirst)
        persons = Self.grouped(all, fixes: fixes)
        nameWords = Self.nameWords(all)
        owner = Self.owner(sentFrom: sentFrom, all: all, messages: messages.count)
        me = Self.me(in: persons, owner: owner)
    }

    private init(all: [Person], persons: [Person], nameWords: Set<String>, owner: String?) {
        (self.all, self.persons, self.nameWords, self.owner) = (all, persons, nameWords, owner)
        me = Self.me(in: persons, owner: owner)
    }

    /// The owner's address: the most frequent sender of Sent mail; with no Sent mail (an Apple Mail or Thunderbird
    /// inbox), the address on at least 30 % of the messages' To/Cc/Bcc, as an inbox is addressed to its owner.
    static func owner(sentFrom: [String: Int], all: [Person], messages: Int) -> String? {
        if let top = sentFrom.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) { return top.key }
        guard let top = all.max(by: { ($0.received, $1.addressKey) < ($1.received, $0.addressKey) }),
              messages > 0, top.received * 10 >= messages * 3 else { return nil }
        return top.addressKey
    }

    /// The person holding the owner's address, alone or grouped with the addresses that share their name.
    static func me(in persons: [Person], owner: String?) -> Person.ID? {
        guard let owner else { return nil }
        return persons.first { $0.addressKey == owner || $0.addresses.contains { $0.addressKey == owner } }?.id
    }

    static func nameWords(_ all: [Person]) -> Set<String> {
        var out = Set<String>()
        for p in all {
            out.insert(p.addressKey)
            let w = p.nameKey.split(separator: " ")
            for (i, x) in w.enumerated() {
                out.insert(String(x))
                if i > 0 { out.insert(w[i - 1] + " " + x) }
            }
        }
        return out
    }

    /// The same addresses grouped again after a hand fix: no messages are read (S-103).
    public func regrouped(_ fixes: PeopleFixes) -> People { People(all: all, persons: Self.grouped(all, fixes: fixes), nameWords: nameWords, owner: owner) }

    static func mostFirst(_ a: Person, _ b: Person) -> Bool { (a.messages, b.address) > (b.messages, a.address) }

    /// Addresses that share a display name of two or more words (in any order, accents and case folded) become one
    /// person. Role addresses (`info@`, `noreply@`, …) and addresses seen under 3+ names (shared inboxes) stay apart.
    /// Hand fixes come last: a split address stays alone, a merged one joins the person it was dropped on.
    public static func grouped(_ all: [Person], fixes: PeopleFixes = PeopleFixes()) -> [Person] {
        var key: [Int: String] = [:]
        for (i, p) in all.enumerated() where p.names < 3 && !isRole(p.addressKey) && !fixes.split.contains(p.addressKey) {
            key[i] = groupKey(p.nameKey)
        }
        if !fixes.merged.isEmpty {
            let index = Dictionary(all.enumerated().map { ($1.addressKey, $0) }, uniquingKeysWith: { a, _ in a })
            for a in fixes.merged.keys.sorted() {
                guard let i = index[a], let target = fixes.root(of: a), let j = index[target] else { continue }
                let k = key[j] ?? "=" + target
                key[j] = k
                key[i] = k
            }
        }
        var groups: [String: [Int]] = [:]
        for (i, k) in key { groups[k, default: []].append(i) }
        var out: [Person] = [], taken = Set<Int>()
        for (key, members) in groups where members.count > 1 {
            let members = members.sorted()   // `all` order: most messages first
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

    /// The lowercased addresses of the people `typed` names (folded name contains it, or an exact address), for
    /// `person:`. Nil when nobody matches, or more than `limit` people do (a half-typed name): then it searches names.
    public func addresses(of typed: String, limit: Int = 20) -> [String]? {
        let q = MboxSearch.normalize(typed), address = typed.lowercased()
        guard !q.isEmpty else { return nil }
        var out: [String] = [], found = 0
        for p in persons {
            let members = p.addresses.isEmpty ? [p] : p.addresses
            guard members.contains(where: { $0.addressKey == address }) || MboxSearch.contains(p.nameKey, q)
                    || members.contains(where: { MboxSearch.contains($0.nameKey, q) }) else { continue }
            found += 1
            if found > limit { return nil }
            out += members.map(\.addressKey)
        }
        return out.isEmpty ? nil : out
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

    /// Every person sorted by one column, ties by address; the owner (`me`) first whatever the column. Compares precomputed folded keys, so 20,000 people sort in a few ms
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
        let mine = persons.filter { $0.id == me }, others = persons.filter { $0.id != me }
        return mine + (ascending ? others.sorted(by: less) : others.sorted { less($1, $0) })
    }

    /// People whose name (or address, unless `byName`) contains `typed`; a word starting with it ranks first,
    /// then the most messages in that role.
    /// `grouped` suggests from `persons` (for `person:`), otherwise one address at a time.
    public func suggest(_ typed: String, role: Role, byName: Bool = false, grouped: Bool = false, limit: Int = 8) -> [Person] {
        let q = MboxSearch.normalize(typed)
        func count(_ p: Person) -> Int { role == .sender ? p.sent : role == .recipient ? p.received : p.sent + p.received }
        func startsWord(_ p: Person) -> Bool {
            p.nameKey.hasPrefix(q) || p.nameKey.contains(" " + q) || (!byName && p.addressKey.hasPrefix(q))
        }
        let hits = (grouped ? persons : all).filter { p in
            count(p) > 0 && (byName ? !p.nameKey.isEmpty : true)
                && (q.isEmpty || MboxSearch.contains(p.nameKey, q) || (!byName && MboxSearch.contains(p.addressKey, q)))
        }
        if q.isEmpty { return Array(hits.sorted { count($0) > count($1) }.prefix(limit)) }
        return Array(hits.sorted { (startsWord($0) ? 1 : 0, count($0)) > (startsWord($1) ? 1 : 0, count($1)) }.prefix(limit))
    }
}

/// The word being typed at the end of a query when it asks for a person: `from:`, `to:`, `cc:`, `bcc:`, `person:` or `@`.
public struct PeopleCompletion: Equatable, Sendable {
    public let role: People.Role
    public let byName: Bool
    public var grouped = false   // `person:`: suggest people, not addresses (S-104)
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
        } else if lower.hasPrefix("person:") {
            (role, byName, prefix, grouped) = (.anyone, true, neg + "person:", true)
            word = word.dropFirst("person:".count)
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

/// Hand fixes to the People grouping (S-103). Saved as `people.json` beside the indexes, never in a mailbox, so they
/// survive a reindex and apply to every mailbox. Addresses are stored lowercased.
public struct PeopleFixes: Codable, Equatable, Sendable {
    /// Addresses kept out of any person.
    public var split: Set<String> = []
    /// Address → the address of the person it was merged into.
    public var merged: [String: String] = [:]

    public init() {}

    public mutating func split(_ address: String) {
        let a = address.lowercased()
        merged[a] = nil
        split.insert(a)
    }

    public mutating func merge(_ address: String, into other: String) {
        let a = address.lowercased(), b = other.lowercased()
        guard a != b, root(of: b) != a else { return }   // no loops
        split.remove(a)
        merged[a] = b
    }

    /// The address a chain of merges ends at.
    func root(of address: String) -> String? {
        var a = merged[address], seen: Set<String> = [address]
        while let b = a, let next = merged[b], seen.insert(b).inserted { a = next }
        return a
    }

    public static var url: URL { IndexStore.directory.appendingPathComponent(fileName) }
    static let fileName = "people.json"

    public static func load(from url: URL = url) -> PeopleFixes {
        (try? JSONDecoder().decode(Self.self, from: Data(contentsOf: url))) ?? PeopleFixes()
    }

    public func save(to url: URL = url) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // `load` reads a file it can't make sense of as no fixes: keep that file instead of writing over it.
        if FileManager.default.fileExists(atPath: url.path), (try? JSONDecoder().decode(Self.self, from: Data(contentsOf: url))) == nil {
            try FileManager.default.moveItem(at: url, to: url.deletingLastPathComponent().appendingPathComponent("people-unreadable-\(UUID().uuidString).json"))
        }
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}
