import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

/// Spotlight entries for a mailbox's emails (S-062): subject, sender, recipients and date, never the message text.
/// Each item's identifier is the `mboxer://open` link that shows it, so opening a result needs no lookup.
public enum SpotlightItems {
    /// The group a mailbox's entries are in. Deleting a group also deletes those whose name continues it after a period,
    /// so it has none: `/m/Archive` must not take `/m/Archive.2024` along.
    public static func domain(_ path: String) -> String { path.replacingOccurrences(of: ".", with: "%2E") }

    public static func link(path: String, id: Int) -> URL {
        var c = URLComponents()
        c.scheme = "mboxer"; c.host = "open"
        c.queryItems = [URLQueryItem(name: "path", value: path), URLQueryItem(name: "id", value: String(id))]
        return c.url!
    }

    /// One item per readable, not deleted message; `path` is what the user opened (the domain, replaced on reindex).
    public static func items(path: String, mailbox: String, _ messages: [MessageMeta]) -> [CSSearchableItem] {
        messages.filter { !$0.failed && !$0.isDeleted }.map { m in
            let a = CSSearchableItemAttributeSet(contentType: .emailMessage)
            a.title = m.subject.isEmpty ? "(no subject)" : m.subject
            a.displayName = a.title
            a.authorNames = [m.sender.isEmpty ? m.from : m.sender]
            a.authorEmailAddresses = [emailAddress(m.from)]
            a.recipientNames = MIME.displayNames(m.to)
            a.contentCreationDate = m.date
            a.contentModificationDate = m.date
            a.contentDescription = "\(a.authorNames![0]) · \(mailbox)"
            let item = CSSearchableItem(uniqueIdentifier: link(path: path, id: m.id).absoluteString, domainIdentifier: domain(path), attributeSet: a)
            item.expirationDate = Date(timeIntervalSinceNow: 90 * 86_400)   // as unused indexes (S-059); renewed while the mailbox is opened
            return item
        }
    }
}
