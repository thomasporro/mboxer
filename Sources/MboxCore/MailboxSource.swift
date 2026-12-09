import Foundation

/// Where a mailbox came from, guessed from the first messages' headers and the files around it.
public enum MailboxSource: String, Sendable, CaseIterable {
    case gmail, appleMail, thunderbird, maildir, other

    /// Window subtitle: "From Gmail".
    public var subtitle: String {
        switch self {
        case .gmail: String(localized: "From Gmail")
        case .appleMail: String(localized: "From Apple Mail")
        case .thunderbird: String(localized: "From Thunderbird")
        case .maildir: String(localized: "From Maildir")
        case .other: String(localized: "From another mail app")
        }
    }

    /// How much of the file detection reads: enough for the first messages' headers, small enough to stay instant.
    public static let headBytes = 64 * 1024

    /// `opened` is what the user opened (a `.mbox` folder for Apple Mail); `file` is the mbox file read; `head` its first bytes.
    /// Gmail headers win: an Apple Mail or Thunderbird copy of a Takeout file is still Gmail's labels and threads.
    public static func detect(opened: URL, file: URL, head: Data) -> MailboxSource {
        let headers = headerNames(head.prefix(headBytes))
        if headers.contains("x-gm-thrid") || headers.contains("x-gmail-labels") { return .gmail }
        if Maildir.isMaildir(opened) { return .maildir }
        if isAppleMailFolder(opened) || (file.lastPathComponent == "mbox" && isAppleMailFolder(file.deletingLastPathComponent())) {
            return .appleMail
        }
        if headers.contains("x-mozilla-status") || FileManager.default.fileExists(atPath: file.path + ".msf") { return .thunderbird }
        return .other
    }

    /// The mailbox's name, without reading it (see `resolve`).
    public static func name(_ opened: URL) -> String {
        if Maildir.isMaildir(opened) { return Maildir.name(opened) }
        if opened.lastPathComponent == "mbox", isAppleMailFolder(opened.deletingLastPathComponent()) {
            return opened.deletingLastPathComponent().deletingPathExtension().lastPathComponent
        }
        return opened.deletingPathExtension().lastPathComponent
    }

    /// The mbox file to read for what the user opened, and the mailbox's name: an Apple Mail `Name.mbox` folder reads its
    /// `mbox` file and is named "Name"; the `mbox` file inside one is named after the folder; a Maildir reads its copy
    /// in the cache, made or refreshed here (S-153); any other file is itself.
    public static func resolve(_ opened: URL) throws -> (file: URL, name: String) {
        if Maildir.isMaildir(opened) { return (try Maildir.mbox(for: opened), Maildir.name(opened)) }
        var dir: ObjCBool = false
        let name = opened.deletingPathExtension().lastPathComponent
        if FileManager.default.fileExists(atPath: opened.path, isDirectory: &dir), dir.boolValue {
            let inner = opened.appendingPathComponent("mbox")
            var innerDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: inner.path, isDirectory: &innerDir), !innerDir.boolValue else {
                throw NotAMailbox(name: opened.lastPathComponent)
            }
            return (inner, name)
        }
        if opened.lastPathComponent == "mbox", isAppleMailFolder(opened.deletingLastPathComponent()) {
            return (opened, opened.deletingLastPathComponent().deletingPathExtension().lastPathComponent)
        }
        return (opened, name)
    }

    /// The mailboxes to open for what the user opened (S-057): a file or an Apple Mail export is itself; any other folder
    /// lists its mbox files and Apple Mail exports, and those of its subfolders one level down, sorted by name.
    public static func mailboxes(in opened: URL) -> [URL] {
        if Maildir.isMaildir(opened) { return Maildir.mailboxes(opened) }
        guard isFolder(opened), !isAppleMailFolder(opened) else { return [opened] }
        func children(_ dir: URL) -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
        return children(opened).flatMap { url -> [URL] in
            if isAppleMailFolder(url) { return [url] }
            if Maildir.isMaildir(url) { return Maildir.mailboxes(url) }
            if isFolder(url) { return children(url).filter { isAppleMailFolder($0) || startsLikeMbox($0) } }
            return startsLikeMbox(url) ? [url] : []
        }
    }

    static func isFolder(_ url: URL) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
    }

    /// A plain file whose first line is an mbox "From " separator.
    static func startsLikeMbox(_ url: URL) -> Bool {
        guard !isFolder(url), let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        return (try? h.read(upToCount: 5)) == Data("From ".utf8)
    }

    /// A folder that isn't an Apple Mail export.
    public struct NotAMailbox: LocalizedError {
        public let name: String
        public var errorDescription: String? {
            "“\(name)” isn't a mailbox. Choose an .mbox file, or a folder exported with Apple Mail's Mailbox › Export Mailbox…."
        }
    }

    /// A folder named `*.mbox` (Apple Mail's Mailbox › Export Mailbox… writes one, with an `mbox` file inside).
    static func isAppleMailFolder(_ url: URL) -> Bool {
        var dir: ObjCBool = false
        return url.pathExtension.lowercased() == "mbox" && FileManager.default.fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
    }

    /// Lowercased header names of the messages in `d`: lines between a "From " separator and the blank line after it
    /// (body lines that look like headers don't count).
    static func headerNames(_ d: Data) -> Set<String> {
        var names = Set<String>()
        var inHeader = false
        for line in d.split(separator: 10, omittingEmptySubsequences: false) {
            let l = line.last == 13 ? line.dropLast() : line[...]
            if l.starts(with: "From ".utf8) { inHeader = true; continue }
            if l.isEmpty { inHeader = false; continue }
            guard inHeader, let first = l.first, first != 32, first != 9, let colon = l.firstIndex(of: 58) else { continue }
            let name = l[l.startIndex ..< colon]
            guard !name.isEmpty, name.count <= 40, name.allSatisfy({ $0 > 32 && $0 < 127 }) else { continue }
            names.insert(String(decoding: name, as: UTF8.self).lowercased())
        }
        return names
    }
}
