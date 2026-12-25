import Foundation

/// What the Export menu offers (S-068), from how many rows are selected and how many emails the reader shows.
public enum ExportChoice: Equatable, Sendable {
    /// Nothing selected, the reader still loading, or an export running.
    case unavailable
    /// Several rows: email files only.
    case selectedRows
    /// One conversation of `count` emails: the whole conversation or one message, as PDF or email files.
    case conversation(count: Int)
    /// One email: PDF or email file.
    case message

    public init(selected: Int, shown: Int, exporting: Bool) {
        if exporting || selected == 0 || (selected == 1 && shown == 0) { self = .unavailable }
        else if selected > 1 { self = .selectedRows }
        else if shown > 1 { self = .conversation(count: shown) }
        else { self = .message }
    }

    public func help(conversations: Bool) -> String {
        switch self {
        case .selectedRows: conversations ? String(localized: "Save the selected conversations as .eml files")
            : String(localized: "Save the selected messages as .eml files")
        case .conversation: String(localized: "Save the whole conversation or one of its messages as a PDF or .eml files")
        case .message, .unavailable: String(localized: "Save this message as a PDF, or as an .eml file that Mail can open")
        }
    }
}

/// Stale-result guard: each request takes a ticket, and only the newest ticket's result is used, so a slow result never
/// replaces a newer one (S-068).
public struct Latest: Sendable {
    public private(set) var ticket = 0
    public init() {}
    public mutating func next() -> Int { ticket += 1; return ticket }
    public func isCurrent(_ t: Int) -> Bool { t == ticket }
}

/// One email across every open mailbox, for caches they share: ids start at 0 in each mailbox.
public struct MessageKey: Hashable, Sendable {
    let file: URL, offset: Int, length: Int
    public init(_ meta: MessageMeta, in file: URL) { self.file = file; offset = meta.offset; length = meta.length }
}
