import Foundation

/// What a Quick Look preview of a mailbox shows (S-061): read from the saved index when there is one, else from the
/// first and last MB of the file, so a 4 GB mailbox previews at once.
public struct MailboxSummary: Sendable {
    public var name: String
    public var source: MailboxSource
    public var bytes: Int
    /// Exact when the mailbox was indexed or is small enough to scan; nil otherwise.
    public var count: Int?
    public var first: Date?
    public var last: Date?
    /// Newest messages first, at most ten.
    public var newest: [MessageMeta]

    static let sample = 1 << 20
    static let scanWhole = 64 << 20

    /// `indexDir` is where the app keeps its indexes (a Quick Look extension passes the real path, outside its sandbox).
    public static func make(opened: URL, indexDir: URL = IndexStore.directory) throws -> MailboxSummary {
        let (fileURL, name) = try MailboxSource.resolve(opened)
        let f = try MboxFile(url: fileURL)
        let source = MailboxSource.detect(opened: opened, file: fileURL, head: f.data.prefix(MailboxSource.headBytes))
        var s = MailboxSummary(name: name, source: source, bytes: f.data.count, count: nil, first: nil, last: nil, newest: [])
        let all: [MessageMeta]
        if let st = try? IndexStore.stamp(f),
           let d = try? Data(contentsOf: IndexStore.baseURL(st, in: indexDir).appendingPathExtension("index")),
           let ms = IndexStore.decode(d, st) {
            all = ms
            s.count = ms.count
        } else if f.data.count <= scanWhole {
            all = MboxScanner.scan(f.data)
            s.count = all.count
        } else {
            all = MboxScanner.scan(f.data.prefix(sample)) + MboxScanner.scan(tail(f.data))
        }
        let dated = all.compactMap(\.date)
        s.first = dated.min()
        s.last = dated.max()
        s.newest = Array(all.filter { !$0.isDeleted }.sorted { $0.sortDate > $1.sortDate }.prefix(10))
        return s
    }

    /// The last MB of the file, starting at a message separator.
    static func tail(_ d: Data) -> Data {
        let start = d.startIndex + max(0, d.count - sample)
        let chunk = d[start...]
        guard let r = chunk.firstRange(of: Data("\nFrom ".utf8)) else { return Data() }
        return Data(chunk[(r.lowerBound + 1)...])
    }
}
