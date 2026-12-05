import Foundation

extension MessageMeta {
    /// Messages without a date sort as the oldest.
    public var sortDate: Date { date ?? .distantPast }
}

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

/// Which messages the list shows: label, then query (header fields plus body-index hits per word),
/// then optionally one row per conversation. Keeps the order of `messages`.
public enum MessageFilter {
    public static func rows(_ messages: [MessageMeta], query: SearchQuery, label: String, hits: [String: Set<Int>],
                            fields: [SearchFields], oneRowPerThread: Bool) -> [MessageMeta] {
        var keep = [Bool](repeating: false, count: messages.count)
        keep.withUnsafeMutableBufferPointer { buf in
            let b = buf, chunk = 512
            DispatchQueue.concurrentPerform(iterations: (messages.count + chunk - 1) / chunk) { c in
                for i in c * chunk ..< min((c + 1) * chunk, messages.count) {
                    let m = messages[i]
                    b[i] = (label.isEmpty || m.labels.contains(label))
                        && (query.isEmpty || query.matches(fields[m.id]) { hits[$0]?.contains(m.id) == true })
                }
            }
        }
        let matches = messages.indices.filter { keep[$0] }.map { messages[$0] }
        guard oneRowPerThread else { return matches }
        // One row per conversation: its newest matching message, kept in the current sort order.
        var newest: [String: MessageMeta] = [:]
        for m in matches where (newest[m.thread]?.sortDate ?? .distantPast) <= m.sortDate { newest[m.thread] = m }
        return matches.filter { newest[$0.thread]?.id == $0.id }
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
