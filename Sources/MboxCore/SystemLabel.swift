import Foundation

/// Gmail's built-in labels and the states other mail apps record, in one table (S-067): the names Takeout writes in
/// each language, the in:/is: search key, the sidebar icon and order, and which of them hold received mail.
/// The sidebar (`GmailLabels`), Search (`SearchQuery.systemLabels`) and `MailFlags` all read it.
public struct SystemLabel: Sendable {
    public enum Role: Sendable { case location, state }
    /// The name used after in: / is:.
    public let key: String
    /// As Takeout writes it (English, Italian), or as MboxViewer names a mail app's flag.
    public let names: [String]
    public let icon: String
    public let role: Role
    /// Where Gmail keeps received mail: a message here without "Opened" is unread.
    public let holdsReceived: Bool

    init(_ key: String, _ names: [String], _ icon: String, _ role: Role, received: Bool = false) {
        self.key = key; self.names = names; self.icon = icon; self.role = role; holdsReceived = received
    }

    /// Names as search label keys (`SearchQuery.labelKey`: lowercased, spaces as dashes).
    public var keys: [String] { names.map(SearchQuery.labelKey) }

    /// In sidebar order.
    public static let all: [SystemLabel] = [
        SystemLabel("inbox", ["Inbox", "Posta in arrivo"], "tray", .location, received: true),
        SystemLabel("starred", ["Starred", "Speciali"], "star", .state),
        SystemLabel("important", ["Important", "Importanti"], "flag", .state),
        SystemLabel("sent", ["Sent", "Posta inviata"], "paperplane", .location),
        SystemLabel("drafts", ["Drafts", "Bozze"], "doc", .location),
        SystemLabel("archived", ["Archived", "Archiviata"], "archivebox", .location, received: true),
        SystemLabel("read", ["Opened", "Aperto"], "envelope.open", .state),
        SystemLabel("unread", ["Unread", "Non letti"], "envelope.badge", .state),
        SystemLabel("chats", ["Chat"], "bubble.left", .location),
        SystemLabel("spam", ["Spam"], "xmark.bin", .location, received: true),
        SystemLabel("trash", ["Trash", "Cestino"], "trash", .location, received: true),
        SystemLabel("deleted", ["Deleted"], "trash.slash", .state),   // deleted in Thunderbird or another app, still in the file
    ]

    /// Other spellings people type after in: / is:.
    static let aliases = ["draft": "drafts", "chat": "chats"]

    public static func named(_ label: String) -> SystemLabel? { all.first { $0.names.contains(label) } }
    public static func key(_ key: String) -> SystemLabel? { all.first { $0.key == (aliases[key] ?? key) } }
}
