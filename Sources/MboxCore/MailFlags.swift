import Foundation

/// Read, starred and deleted state that mail apps other than Gmail write into the mbox, as labels:
/// "Unread", "Starred", "Deleted", plus Thunderbird's tags. Gmail messages keep their own labels (X-Gmail-Labels).
public enum MailFlags {
    public static let unread = SystemLabel.key("unread")!.names[0], starred = SystemLabel.key("starred")!.names[0],
                      deleted = SystemLabel.key("deleted")!.names[0]

    /// Thunderbird's built-in tags by keyword; other `$` keywords (forwarded, receipts) and junk marks are not tags.
    static let thunderbirdTags = ["$label1": "Important", "$label2": "Work", "$label3": "Personal", "$label4": "To Do", "$label5": "Later"]

    /// Labels for one message from its headers (`get` looks a header up by name). Empty for a message with Gmail labels.
    public static func labels(_ get: (String) -> String?) -> [String] {
        guard get("X-Gmail-Labels") == nil else { return [] }
        var out: [String] = []
        if let raw = get("X-Mozilla-Status"), let bits = Int(raw.trimmingCharacters(in: .whitespaces), radix: 16) {
            // Thunderbird: 0x1 read, 0x4 flagged, 0x8 expunged (deleted, waiting for Compact Folders).
            if bits & 0x1 == 0 { out.append(unread) }
            if bits & 0x4 != 0 { out.append(starred) }
            if bits & 0x8 != 0 { out.append(deleted) }
        } else {
            // Classic mbox (mutt, pine, many others): Status R = read; X-Status F = flagged, D = deleted.
            if let s = get("Status"), !s.contains("R") { out.append(unread) }
            if let x = get("X-Status") {
                if x.contains("F") { out.append(starred) }
                if x.contains("D") { out.append(deleted) }
            }
        }
        for key in (get("X-Mozilla-Keys") ?? "").split(whereSeparator: \.isWhitespace).map(String.init) {
            let lower = key.lowercased()
            let tag = thunderbirdTags[lower] ?? (lower.hasPrefix("$") || lower == "junk" || lower == "nonjunk" ? nil : key)
            if let tag, !out.contains(tag) { out.append(tag) }
        }
        return out
    }

    /// Whether a message with these label keys (`SearchQuery.labelKey`) is unread. Gmail's Takeout marks read mail
    /// "Opened" and writes nothing for unread mail, so a received Gmail message without it is unread; other mail apps
    /// write "Unread". Sent mail, drafts and chats are never unread; a message with no read state isn't either.
    public static func isUnread(keys: [String]) -> Bool {
        if keys.contains(where: { unreadKeys.contains($0) }) { return true }
        if keys.contains(where: { readKeys.contains($0) }) { return false }
        return keys.contains { gmailReceivedKeys.contains($0) }
    }

    static let unreadKeys = Set(SystemLabel.key("unread")!.keys)
    static let readKeys = Set(SystemLabel.key("read")!.keys)
    /// Where Gmail keeps received mail: Inbox, archive, Spam, Trash.
    static let gmailReceivedKeys = Set(SystemLabel.all.filter(\.holdsReceived).flatMap(\.keys))
}

extension MessageMeta {
    /// Unread, as the list shows it and `is:unread` finds it (see `MailFlags.isUnread`).
    public var isUnread: Bool { MailFlags.isUnread(keys: labels.map(SearchQuery.labelKey)) }
    /// Deleted in Thunderbird or another mail app but still in the file: kept out of All Messages.
    public var isDeleted: Bool { labels.contains(MailFlags.deleted) }
}

/// Which states a mailbox records at all, so the list offers only filters that can match (S-044).
public struct RecordedStates: Equatable, Sendable {
    public var unread = false, starred = false, important = false
    public init() {}
    public init(unread: Bool, starred: Bool, important: Bool) { self.unread = unread; self.starred = starred; self.important = important }

    /// `fields` from `SearchFields.all`: label keys are already normalized.
    public init(_ fields: [SearchFields]) {
        let starredKeys = Set(SearchQuery.systemLabels["starred"] ?? []), importantKeys = Set(SearchQuery.systemLabels["important"] ?? [])
        for f in fields {
            if !unread, MailFlags.isUnread(keys: f.labels) || f.labels.contains(where: { MailFlags.readKeys.contains($0) }) { unread = true }
            if !starred, f.labels.contains(where: { starredKeys.contains($0) }) { starred = true }
            if !important, f.labels.contains(where: { importantKeys.contains($0) }) { important = true }
            if unread && starred && important { break }
        }
    }
}
