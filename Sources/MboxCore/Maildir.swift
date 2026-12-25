import Foundation

/// A Maildir folder (`cur`, `new`, `tmp`; one file per email), as mutt, Dovecot, mbsync and offlineimap write it
/// (S-153). It is copied once into an mbox in the index cache, with its flags as the `Status`/`X-Status` headers
/// `MailFlags` reads, and copied again when its file names change (a new email, or a flag changed); the copy then opens
/// like any mbox. The Maildir itself is only read.
public enum Maildir {
    /// A folder holding `cur` or `new`.
    public static func isMaildir(_ url: URL) -> Bool {
        MailboxSource.isFolder(url.appendingPathComponent("cur")) || MailboxSource.isFolder(url.appendingPathComponent("new"))
    }

    /// The Maildir, then its Maildir++ subfolders (`.Sent`, `.Archive.2024`), each opened as its own mailbox.
    public static func mailboxes(_ root: URL) -> [URL] {
        let subs = ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(".") && isMaildir($0) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return [root] + subs
    }

    /// "Sent" for `.Sent`, "Archive/2024" for `.Archive.2024`, the folder's own name for the top one.
    public static func name(_ url: URL) -> String {
        let n = url.lastPathComponent
        return n.hasPrefix(".") ? n.dropFirst().replacingOccurrences(of: ".", with: "/") : n
    }

    /// The emails: every file in `cur` and `new` (`tmp` holds deliveries still being written), oldest name first.
    static func files(_ url: URL) -> [(url: URL, new: Bool)] {
        ["cur", "new"].flatMap { sub in
            ((try? FileManager.default.contentsOfDirectory(at: url.appendingPathComponent(sub), includingPropertiesForKeys: nil,
                                                           options: .skipsHiddenFiles)) ?? [])
                .filter { !MailboxSource.isFolder($0) }
                .map { (url: $0, new: sub == "new") }
        }.sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }   // names start with the delivery time
    }

    static func root(_ dir: URL) -> URL { dir.appendingPathComponent("Maildir", isDirectory: true) }

    /// Where the copy of this Maildir lives in the cache: named after the folder, stable while it stays put.
    static func copyURL(_ url: URL, in dir: URL) -> URL {
        var h: UInt64 = 0xcbf29ce484222325
        for b in url.standardizedFileURL.path.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return root(dir)
            .appendingPathComponent("\(Exporter.safeName(name(url), fallback: "Maildir"))-\(String(h, radix: 16)).mbox")
    }

    /// The copy made earlier, if there is one; never makes it. `current`: only if the emails' file names haven't changed since.
    public static func savedCopy(of url: URL, in dir: URL = IndexStore.directory, current: Bool = false) -> URL? {
        let out = copyURL(url, in: dir)
        guard FileManager.default.fileExists(atPath: out.path) else { return nil }
        return !current || (try? String(contentsOf: out.appendingPathExtension("list"), encoding: .utf8)) == listing(files(url)) ? out : nil
    }

    static func isCopy(_ file: URL, in dir: URL) -> Bool {
        file.resolvingSymlinksInPath().deletingLastPathComponent().path == root(dir).resolvingSymlinksInPath().path
    }

    /// Deletes this copy (a full copy of the mail) and what belongs to it. Does nothing for a file that isn't a copy.
    static func deleteCopy(_ copy: URL, in dir: URL) {
        guard isCopy(copy, in: dir) else { return }
        for u in [copy, copy.appendingPathExtension("list"), copy.appendingPathExtension("partial")] { try? FileManager.default.removeItem(at: u) }
    }

    /// Deletes copies not opened for `maxAge`, and unfinished ones after a day. Returns how many copies.
    static func prune(maxAge: TimeInterval, now: Date, in dir: URL) -> Int {
        let all = (try? FileManager.default.contentsOfDirectory(at: root(dir), includingPropertiesForKeys: nil)) ?? []
        func age(_ u: URL) -> TimeInterval? {
            (try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate] as? Date).map { now.timeIntervalSince($0) }
        }
        for u in all where u.pathExtension == "partial" && (age(u) ?? 0) > 86_400 { try? FileManager.default.removeItem(at: u) }
        let old = all.filter { u in
            // `mbox(for:)` touches the list at every use; the copy keeps its date, which names its index
            u.pathExtension == "mbox" && min(age(u) ?? 0, age(u.appendingPathExtension("list")) ?? .infinity) > maxAge
        }
        old.forEach { deleteCopy($0, in: dir) }
        return old.count
    }

    private static func listing(_ files: [(url: URL, new: Bool)]) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for f in files { for b in ((f.new ? "n/" : "c/") + f.url.lastPathComponent + "\n").utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 } }
        return "\(files.count) \(String(h, radix: 16))"
    }

    /// The mbox copy of `url`: made, or made again when its emails' file names changed since the last copy.
    public static func mbox(for url: URL, in dir: URL = IndexStore.directory) throws -> URL {
        let out = copyURL(url, in: dir), listURL = out.appendingPathExtension("list")
        let files = files(url)
        let list = listing(files)
        let fm = FileManager.default
        if fm.fileExists(atPath: out.path), (try? String(contentsOf: listURL, encoding: .utf8)) == list {
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: listURL.path)   // used now: `prune` keeps it
            return out
        }

        try fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        let partial = out.appendingPathExtension("partial")
        fm.createFile(atPath: partial.path, contents: nil)
        do {
            let handle = try FileHandle(forWritingTo: partial)
            var buffer = Data()
            for f in files {
                guard let d = try? Data(contentsOf: f.url) else { continue }   // removed while copying
                let date = (try? f.url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
                buffer.append(record(d, name: f.url.lastPathComponent, new: f.new, date: date))
                if buffer.count >= 1 << 20 { try handle.write(contentsOf: buffer); buffer.removeAll(keepingCapacity: true) }
            }
            try handle.write(contentsOf: buffer)
            try handle.close()
            try? fm.removeItem(at: out)
            try fm.moveItem(at: partial, to: out)
            try list.write(to: listURL, atomically: true, encoding: .utf8)
        } catch {
            try? fm.removeItem(at: partial)
            throw error
        }
        return out
    }

    /// One email as an mbox record. Flags are the letters after `:2,` (`!2,` where `:` can't be in a file name):
    /// S seen, F flagged, T trashed; mail in `new` is unseen. Replied and draft have no label to become.
    static func record(_ d: Data, name: String, new: Bool, date: Date) -> Data {
        let info = (name.range(of: ":2,", options: .backwards) ?? name.range(of: "!2,", options: .backwards)).map { name[$0.upperBound...] } ?? ""
        var head = "From MAILER-DAEMON \(asctime.string(from: date))\n"
        head += "Status: \(info.contains("S") && !new ? "RO" : "O")\n"   // first, so it wins over a stale one in the file
        let x = (info.contains("F") ? "F" : "") + (info.contains("T") ? "D" : "")
        if !x.isEmpty { head += "X-Status: \(x)\n" }
        var out = Data(head.utf8)
        var body = d[...]
        if body.starts(with: "From ".utf8) {   // an envelope line some tools keep: ours replaces it
            body = body.firstIndex(of: 10).map { body[($0 + 1)...] } ?? body[body.endIndex...]
        }
        // A body line starting "From " would split the email in two: mbox writers quote it as ">From ".
        let needle = Data("\nFrom ".utf8)
        var pos = body.startIndex
        while let r = body.range(of: needle, in: pos ..< body.endIndex) {
            out.append(body[pos ... r.lowerBound])
            out.append(UInt8(ascii: ">"))
            pos = r.lowerBound + 1
        }
        out.append(body[pos...])
        if out.last != 10 { out.append(10) }
        out.append(10)
        return out
    }

    private static let asctime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "EEE MMM dd HH:mm:ss yyyy"
        return f
    }()
}
