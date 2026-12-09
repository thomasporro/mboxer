import Foundation

/// Where a mailbox's emails come from (S-154): sender domains, mailing lists and mail apps, most emails first.
public struct MailStats: Sendable, Equatable {
    public struct Row: Sendable, Hashable { public let name: String; public let count: Int }
    public let total: Int
    public let domains, lists, apps: [Row]

    public init(_ ms: [MessageMeta], top: Int = 20) {
        total = ms.count
        func rank(_ key: (MessageMeta) -> String) -> [Row] {
            var counts: [String: Int] = [:]
            for m in ms { let k = key(m); if !k.isEmpty { counts[k, default: 0] += 1 } }
            return Array(counts.map { Row(name: $0.key, count: $0.value) }
                .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }.prefix(top))
        }
        domains = rank(Self.domain)
        lists = rank(\.list)
        apps = rank(\.mailer)
    }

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
