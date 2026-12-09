import Foundation

/// Where a mailbox's emails come from (S-154): sender domains, mailing lists and mail apps, and the people who write
/// most and whom the owner writes to most; most emails first.
public struct MailStats: Sendable, Equatable {
    /// `name` is what a row counts (an address for people); `title` the person's name, when known.
    public struct Row: Sendable, Hashable { public let name: String; public let count: Int; public var title = "" }
    public let total: Int
    public let domains, lists, apps, senders, recipients: [Row]
    /// How many different ones there are, beyond the top rows.
    public let domainCount, listCount, peopleCount: Int

    /// `me`: the owner's addresses, lowercased; left out of the people, whose recipients are of the owner's own emails.
    public init(_ ms: [MessageMeta], me: Set<String> = [], top: Int = 20) {
        total = ms.count
        var names: [String: String] = [:]
        func rank(_ counts: [String: Int]) -> [Row] {
            Array(counts.map { Row(name: $0.key, count: $0.value, title: names[$0.key] ?? "") }
                .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }.prefix(top))
        }
        var domain: [String: Int] = [:], list: [String: Int] = [:], app: [String: Int] = [:], from: [String: Int] = [:], to: [String: Int] = [:]
        var people = Set<String>()
        for m in ms {
            let d = Self.domain(m)
            if !d.isEmpty { domain[d, default: 0] += 1 }
            if !m.list.isEmpty { list[m.list, default: 0] += 1 }
            if !m.mailer.isEmpty { app[m.mailer, default: 0] += 1 }
            let sender = MIME.addresses(m.from).first.map { (name: $0.name, address: $0.address.lowercased()) }
            let mine = sender.map { me.contains($0.address) } ?? false
            if let sender, sender.address.contains("@"), !mine {
                from[sender.address, default: 0] += 1
                people.insert(sender.address)
                if names[sender.address] == nil, !sender.name.isEmpty { names[sender.address] = sender.name }
            }
            for r in MIME.addresses(m.to) {
                let a = r.address.lowercased()
                guard a.contains("@"), !me.contains(a) else { continue }
                people.insert(a)
                if mine { to[a, default: 0] += 1 }
                if names[a] == nil, !r.name.isEmpty { names[a] = r.name }
            }
        }
        domains = rank(domain); lists = rank(list); apps = rank(app); senders = rank(from); recipients = rank(to)
        domainCount = domain.count; listCount = list.count; peopleCount = people.count
    }

    /// Stand-in numbers for the page while the real ones are counted: drawn redacted, only their shape shows.
    public static let placeholder = MailStats((0 ..< 24).map { i in
        MessageMeta(id: i, offset: 0, length: 0, date: nil, from: "Someone <p\(i % 6)@site\(i % 6 % 4).example>", subject: "",
                    labels: [], failed: false, to: "q\(i % 4)@placeholder.example", list: "list\(i % 4).example", mailer: "Mail \(i % 3)")
    }, me: ["p0@site0.example"])

    /// "amazon.it" for "Amazon <ship@amazon.it>".
    public static func domain(_ m: MessageMeta) -> String {
        guard let a = MIME.addresses(m.from).first?.address, let at = a.lastIndex(of: "@") else { return "" }
        return a[a.index(after: at)...].lowercased()
    }

    /// "dev.example.org" for `List-Id: "Dev list" <dev.example.org>`.
    static func listID(_ raw: String?) -> String {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return "" }
        if let l = raw.lastIndex(of: "<"), let r = raw.lastIndex(of: ">"), l < r { return raw[raw.index(after: l) ..< r].lowercased() }
        return raw.lowercased()
    }

    /// The app's name without its version: "Microsoft Outlook 16.0" -> "Microsoft Outlook", "Apple Mail (16.0)" ->
    /// "Apple Mail", "Mutt/2.2.12" -> "Mutt"; Thunderbird's browser-style User-Agent -> "Thunderbird".
    static func app(_ raw: String?) -> String {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return "" }
        if raw.localizedCaseInsensitiveContains("thunderbird") { return "Thunderbird" }
        var words = raw.prefix { !"(/;[".contains($0) }.split(separator: " ")
        func isVersion(_ w: Substring) -> Bool {
            w.first?.isNumber == true || (w.count > 1 && (w.first == "v" || w.first == "V") && w.dropFirst().first?.isNumber == true)
        }
        while let w = words.last, isVersion(w) { words.removeLast() }
        return String(MIME.decodeWords(words.joined(separator: " ")).prefix(60))
    }
}
