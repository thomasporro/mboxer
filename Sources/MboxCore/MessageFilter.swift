import Foundation

extension MessageMeta {
    /// Messages without a date sort as the oldest.
    public var sortDate: Date { date ?? .distantPast }
}

/// Which messages the list shows: label, then query (header fields plus body-index hits per word),
/// then optionally one row per conversation. Keeps the order of `messages`.
public enum MessageFilter {
    public static func rows(_ messages: [MessageMeta], query: SearchQuery, label: String, hits: [String: Set<Int>],
                            fields: [SearchFields], oneRowPerThread: Bool) -> [MessageMeta] {
        let matches = messages.filter { m in
            (label.isEmpty || m.labels.contains(label))
                && (query.isEmpty || query.matches(fields[m.id]) { hits[$0]?.contains(m.id) == true })
        }
        guard oneRowPerThread else { return matches }
        // One row per conversation: its newest matching message, kept in the current sort order.
        var newest: [String: MessageMeta] = [:]
        for m in matches where (newest[m.thread]?.sortDate ?? .distantPast) <= m.sortDate { newest[m.thread] = m }
        return matches.filter { newest[$0.thread]?.id == $0.id }
    }
}
