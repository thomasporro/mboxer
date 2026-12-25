import Foundation

/// A search query (and optional mailbox or label) saved as a sidebar item (S-052).
public struct SavedSearch: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var query: String
    /// "" = All Messages, otherwise the sidebar label name.
    public var label: String

    public init(id: UUID = UUID(), name: String, query: String, label: String = "") {
        self.id = id
        self.name = name
        self.query = query
        self.label = label
    }

    public static func normalizedQuery(_ q: String) -> String {
        q.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Pure persistence and list operations for saved searches, unit-tested in MboxCoreTests.
public enum SavedSearchStore {
    public static func encode(_ items: [SavedSearch]) -> Data? {
        try? JSONEncoder().encode(items)
    }

    public static func decode(_ data: Data?) -> [SavedSearch] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([SavedSearch].self, from: data)) ?? []
    }

    /// Where a stored list that `decode` can't read is kept: it reads as empty, and the next save would write over it.
    /// shortcut: keeps the latest one only, number them if it ever happens twice to someone
    public static let unreadableKey = "savedSearchesUnreadable"

    /// The stored list, if `decode` can't read it.
    public static func unreadable(_ data: Data?) -> Data? {
        data.flatMap { (try? JSONDecoder().decode([SavedSearch].self, from: $0)) == nil ? $0 : nil }
    }

    public static func adding(_ items: [SavedSearch], name: String, query: String, label: String = "") -> [SavedSearch] {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let q = SavedSearch.normalizedQuery(query)
        guard !n.isEmpty, !q.isEmpty else { return items }
        return items + [SavedSearch(name: n, query: q, label: label)]
    }

    public static func renaming(_ items: [SavedSearch], id: UUID, to name: String) -> [SavedSearch] {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return items }
        return items.map { $0.id == id ? SavedSearch(id: $0.id, name: n, query: $0.query, label: $0.label) : $0 }
    }

    public static func removing(_ items: [SavedSearch], id: UUID) -> [SavedSearch] {
        items.filter { $0.id != id }
    }

    public static func matching(_ items: [SavedSearch], query: String, label: String) -> SavedSearch? {
        let q = SavedSearch.normalizedQuery(query)
        guard !q.isEmpty else { return nil }
        return items.first { $0.query == q && $0.label == label }
    }
}
