import Foundation

/// Where a mailbox came from, guessed from the first messages' headers and the files around it.
public enum MailboxSource: String, Sendable, CaseIterable {
    case gmail, appleMail, thunderbird, other

    /// Window subtitle: "From Gmail".
    public var subtitle: String {
        switch self {
        case .gmail: "From Gmail"
        case .appleMail: "From Apple Mail"
        case .thunderbird: "From Thunderbird"
        case .other: "From another mail app"
        }
    }

    /// How much of the file detection reads: enough for the first messages' headers, small enough to stay instant.
    public static let headBytes = 64 * 1024

    /// `opened` is what the user opened (a `.mbox` folder for Apple Mail); `file` is the mbox file read; `head` its first bytes.
    /// Gmail headers win: an Apple Mail or Thunderbird copy of a Takeout file is still Gmail's labels and threads.
    public static func detect(opened: URL, file: URL, head: Data) -> MailboxSource {
        let headers = headerNames(head.prefix(headBytes))
        if headers.contains("x-gm-thrid") || headers.contains("x-gmail-labels") { return .gmail }
        if isAppleMailFolder(opened) || (file.lastPathComponent == "mbox" && isAppleMailFolder(file.deletingLastPathComponent())) {
            return .appleMail
        }
        if headers.contains("x-mozilla-status") || FileManager.default.fileExists(atPath: file.path + ".msf") { return .thunderbird }
        return .other
    }

    /// The mbox file to read for what the user opened, and the mailbox's name: an Apple Mail `Name.mbox` folder reads its
    /// `mbox` file and is named "Name"; the `mbox` file inside one is named after the folder; any other file is itself.
    public static func resolve(_ opened: URL) throws -> (file: URL, name: String) {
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
