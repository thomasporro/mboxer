import Foundation

extension MessageMeta {
    /// Messages without a date sort as the oldest.
    public var sortDate: Date { date ?? .distantPast }
    /// Calendar year in the user's time zone; nil for messages without a date (S-058).
    public var year: Int? { date.map { yearCalendar.component(.year, from: $0) } }
}

private let yearCalendar = Calendar.current   // fetched once: Calendar.current per message slowed filtering

/// The address inside "Name <addr>", or the whole value.
public func emailAddress(_ raw: String) -> String {
    guard let a = raw.firstIndex(of: "<"), let b = raw[a...].firstIndex(of: ">") else {
        return raw.trimmingCharacters(in: .whitespaces)
    }
    return String(raw[raw.index(after: a) ..< b])
}

public struct TopSender: Hashable, Sendable {
    public let name: String, addr: String, count: Int
}

/// Match counts per label (and All Messages) for an active search across the whole mailbox (S-050).
public struct SearchCounts: Equatable, Sendable {
    public let all: Int
    public let labels: [String: Int]
    public var years: [Int: Int] = [:]
    public init(all: Int = 0, labels: [String: Int] = [:], years: [Int: Int] = [:]) { self.all = all; self.labels = labels; self.years = years }
}

/// Which messages the list shows: label, then query (header fields plus body-index hits per word),
/// then optionally one row per conversation. Keeps the order of `messages`.
public enum MessageFilter {
    /// `year` keeps only that year's messages (S-058), like a mailbox: deleted ones stay hidden.
    public static func rows(_ messages: [MessageMeta], query: SearchQuery, label: String, year: Int? = nil, hits: [String: Set<Int>],
                            fields: [SearchFields], oneRowPerThread: Bool) -> [MessageMeta] {
        // One core on purpose: on all cores the threads contend on the shared query and rows' reference counts
        // and it ran 2x slower (11 vs 5 ms on 21k messages).
        // All Messages leaves out messages deleted in Thunderbird or another mail app, unless the search asks for them.
        let hideDeleted = label.isEmpty && !query.mentionsLabel("deleted")
        let matches = messages.filter { m in
            (label.isEmpty ? !(hideDeleted && m.isDeleted) : m.labels.contains(label))
                && (year == nil || m.year == year)
                && (query.isEmpty || query.matches(fields[m.id]) { hits[$0]?.contains(m.id) == true })
        }
        guard oneRowPerThread else { return matches }
        // One row per conversation: its newest matching message, kept in the current sort order.
        var newest: [String: MessageMeta] = [:]
        for m in matches where (newest[m.thread]?.sortDate ?? .distantPast) <= m.sortDate { newest[m.thread] = m }
        return matches.filter { newest[$0.thread]?.id == $0.id }
    }

    /// Match counts per label across the whole mailbox for an active search (ignoring the currently selected label).
    public static func labelCounts(_ messages: [MessageMeta], query: SearchQuery, hits: [String: Set<Int>],
                                   fields: [SearchFields]) -> SearchCounts {
        guard !query.isEmpty else { return SearchCounts() }
        let hideDeleted = !query.mentionsLabel("deleted")
        var all = 0
        var byLabel: [String: Int] = [:], byYear: [Int: Int] = [:]
        for m in messages where query.matches(fields[m.id], body: { hits[$0]?.contains(m.id) == true }) {
            if !(hideDeleted && m.isDeleted) {
                all += 1
                if let y = m.year { byYear[y, default: 0] += 1 }
            }
            for l in m.labels { byLabel[l, default: 0] += 1 }
        }
        return SearchCounts(all: all, labels: byLabel, years: byYear)
    }

    /// Messages per year, newest year first; undated and deleted messages are left out (S-058).
    public static func yearCounts(_ messages: [MessageMeta]) -> [(year: Int, count: Int)] {
        var c: [Int: Int] = [:]
        for m in messages where !m.isDeleted { if let y = m.year { c[y, default: 0] += 1 } }
        return c.sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
    }

    /// Most frequent senders (by lowercased address) among `rows`; ties by address.
    public static func topSenders(_ rows: [MessageMeta], limit: Int = 10) -> [TopSender] {
        var counts: [String: (name: String, n: Int)] = [:]
        for m in rows {
            let a = emailAddress(m.from).lowercased()
            counts[a] = (m.sender, (counts[a]?.n ?? 0) + 1)
        }
        return counts.map { TopSender(name: $0.value.name, addr: $0.key, count: $0.value.n) }
            .sorted { ($0.count, $1.addr) > ($1.count, $0.addr) }
            .prefix(limit).map { $0 }
    }
}
