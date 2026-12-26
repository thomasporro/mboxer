import Foundation

/// Saved indexes live in Application Support, named by the mailbox's size, mtime and a hash of its first 64 KB,
/// so a mailbox that is moved or renamed (mtime kept) reuses its index.
/// Old indexes are deleted when the mailbox at their path changes, and after 90 days unused (`prune`, S-059).
public enum IndexStore {
    static let magic: UInt64 = 0x4D42_5649_4458_3036  // "MBVIDX06": mailing list and mail app (S-154)

    public static var directory: URL {
        // Perf runs (scripts/perf.sh) index into a scratch folder, so a cold run never deletes the user's caches.
        if let dir = ProcessInfo.processInfo.environment["MBOXER_INDEX_DIR"] { return URL(fileURLWithPath: dir, isDirectory: true) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Mboxer/Indexes", isDirectory: true)
    }

    static func fnv(_ bytes: UnsafeRawBufferPointer, _ seed: UInt64 = 0xcbf29ce484222325) -> UInt64 {
        var h = seed
        for b in bytes { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return h
    }

    struct Stamp: Equatable { let size: UInt64, mtime: UInt64, head: UInt64 }

    static func stamp(_ f: MboxFile) throws -> Stamp {
        let s = try fileStamp(f.url)
        let head = f.data.prefix(1 << 16).withUnsafeBytes { fnv($0) }
        return Stamp(size: UInt64(s.size), mtime: s.mtime.bitPattern, head: head)
    }

    /// Base name shared by the message index (.index) and the body index (.body).
    static func baseURL(_ s: Stamp, in dir: URL = directory) -> URL {
        let key = [s.size, s.mtime, s.head].withUnsafeBytes { fnv($0) }
        return dir.appendingPathComponent(String(key, radix: 16))
    }

    static func fileStamp(_ url: URL) throws -> (size: Int, mtime: Double) {
        let a = try FileManager.default.attributesOfItem(atPath: url.path)
        return ((a[.size] as? NSNumber)?.intValue ?? 0, (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
    }

    /// Returns the saved index if this mailbox was indexed before (at any path), otherwise scans once and saves it.
    public static func loadOrBuild(_ f: MboxFile, progress: ((Double, Int) -> Void)? = nil,
                                   isCancelled: () -> Bool = { false }) throws -> (index: MboxIndex, cached: Bool) {
        let path = f.url.resolvingSymlinksInPath().path
        let st = try stamp(f)
        let url = baseURL(st).appendingPathExtension("index")
        removeLegacy(path)
        record(path, base: url.deletingPathExtension().lastPathComponent)
        if let d = try? Data(contentsOf: url), let msgs = decode(d, st) {
            markUsed(url.deletingPathExtension().lastPathComponent)
            return (MboxIndex(path: path, messages: msgs), true)
        }
        let idx = MboxIndex(path: path, messages: MboxScanner.scan(f.data, progress: progress, isCancelled: isCancelled))
        if isCancelled() { throw CancellationError() }   // never cache a partial scan
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? encode(idx.messages, st).write(to: url, options: .atomic)  // a failed cache write only costs a rescan
        return (idx, false)
    }

    /// Message count of a mailbox indexed before, read from its saved index header; nil if it was never indexed (S-057).
    public static func cachedCount(of opened: URL, in dir: URL = directory) -> Int? {
        // A Maildir not opened yet stays uncopied: counting must not write its mail to disk.
        guard let file = Maildir.isMaildir(opened) ? Maildir.savedCopy(of: opened, in: dir, current: true)
            : try? MailboxSource.resolve(opened).file, let f = try? MboxFile(url: file), let st = try? stamp(f),
              let h = try? FileHandle(forReadingFrom: baseURL(st, in: dir).appendingPathExtension("index")) else { return nil }
        defer { try? h.close() }
        guard let d = try? h.read(upToCount: 40), d.count == 40 else { return nil }
        let v = (0 ..< 5).map { i in d.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: i * 8, as: UInt64.self)) } }
        guard v[0] == magic, v[1] == st.size, v[2] == st.mtime, v[3] == st.head else { return nil }
        return Int(v[4])
    }

    // MARK: cleanup (S-059)

    /// Which index each mailbox path last used, so a changed mailbox's old index can be deleted.
    static func manifestURL(_ dir: URL) -> URL { dir.appendingPathComponent("paths.json") }

    /// Held from reading paths.json to writing it back: mailboxes opened at once would drop each other's entries.
    /// Recursive because one delete calls the other.
    // shortcut: this process only; an `mbox` command at the same moment can still drop an entry, until that mailbox is opened again.
    private static let manifestLock = NSRecursiveLock()

    static func readManifest(_ dir: URL) -> [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: manifestURL(dir)))) ?? [:]
    }

    /// Notes that `path` now uses index `base`; the index it used before goes, unless another path still uses it.
    static func record(_ path: String, base: String, in dir: URL = directory) {
        manifestLock.lock(); defer { manifestLock.unlock() }
        var m = readManifest(dir)
        let old = m[path]
        guard old != base else { return }
        m[path] = base
        if let old, !m.values.contains(old) { remove(old, in: dir) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? JSONEncoder().encode(m).write(to: manifestURL(dir), options: .atomic)
    }

    /// An index's age counts from its last use, not its creation.
    static func markUsed(_ base: String, in dir: URL = directory) {
        for ext in ["index", "body", "atts", "ocr", "gallery"] {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: dir.appendingPathComponent(base + "." + ext).path)
        }
    }

    /// Every file of one index: message (.index), body (.body) and attachment (.atts) indexes, and unfinished ones.
    static func files(_ base: String, in dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasPrefix(base + ".") }.map { dir.appendingPathComponent($0) }
    }

    static func remove(_ base: String, in dir: URL) {
        files(base, in: dir).forEach { try? FileManager.default.removeItem(at: $0) }
    }

    /// Names of the indexes of these mailboxes (files or Apple Mail folders), whatever path they were indexed at.
    static func bases(of opened: [URL], in dir: URL) -> Set<String> {
        Set(opened.compactMap { u in
            guard let file = Maildir.savedCopy(of: u, in: dir) ?? (Maildir.isMaildir(u) ? nil : try? MailboxSource.resolve(u).file), let f = try? MboxFile(url: file), let st = try? stamp(f) else { return nil }
            return baseURL(st, in: dir).lastPathComponent
        })
    }

    private static func fileSize(_ u: URL) -> Int64 { Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }

    /// Whether what the user opened is read from Mboxer's own copy of the mail (unpacked from an archive, or made from a
    /// Maildir): the copy goes with its index, and may be the last one.
    public static func isCopy(_ opened: URL, in dir: URL = directory) -> Bool {
        !Archive.unpackedTogether(with: opened, in: dir).isEmpty || Maildir.isCopy(Maildir.savedCopy(of: opened, in: dir) ?? opened, in: dir)
    }

    /// The mailboxes whose index goes when these are deleted: themselves, and every other one unpacked from the same archive.
    public static func deletedTogether(with opened: [URL], in dir: URL = directory) -> [URL] {
        var seen = Set<String>()
        return opened.flatMap { u in
            let all = Archive.unpackedTogether(with: u, in: dir)
            return all.isEmpty ? [u] : all
        }.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    /// Bytes that deleting the indexes of these mailboxes frees (S-089).
    public static func size(of opened: [URL], in dir: URL = directory) -> Int64 {
        let all = deletedTogether(with: opened, in: dir)
        let copies = all.filter { isCopy($0, in: dir) }.map { Maildir.savedCopy(of: $0, in: dir) ?? $0 }
        return (bases(of: all, in: dir).flatMap { files($0, in: dir) } + copies).reduce(0) { $0 + fileSize($1) }
    }

    /// Deletes the indexes of these mailboxes, and Mboxer's own copies of the mail (`deletedTogether`, `isCopy`) (S-089).
    public static func delete(of opened: [URL], in dir: URL = directory) {
        manifestLock.lock(); defer { manifestLock.unlock() }
        let opened = deletedTogether(with: opened, in: dir), gone = bases(of: opened, in: dir)
        gone.forEach { remove($0, in: dir) }
        opened.forEach {
            Archive.deleteUnpacked(holding: $0, in: dir)   // a Takeout unpacked from a .zip (S-098)
            Maildir.deleteCopy(Maildir.copyURL($0, in: dir), in: dir)
        }
        let m = readManifest(dir)
        var kept = m.filter { !gone.contains($0.value) }
        for path in opened.flatMap({ recordedPaths(of: $0, in: dir) }) {   // changed or removed since: its index has another name
            if let old = kept.removeValue(forKey: path), !kept.values.contains(old) { remove(old, in: dir) }
        }
        if kept.count != m.count { try? JSONEncoder().encode(kept).write(to: manifestURL(dir), options: .atomic) }
    }

    /// One mailbox's index on this Mac, for Settings (S-130).
    public struct Stored: Identifiable, Equatable, Sendable {
        public let path: String   // the mailbox file it was made from
        public let bytes: Int64
        public var id: String { path }
    }

    /// Every mailbox with an index here, biggest first. Paths sharing one index (a moved file) count it once each.
    public static func stored(in dir: URL = directory) -> [Stored] {
        readManifest(dir).compactMap { path, base in
            let file = URL(fileURLWithPath: path)
            let bytes = files(base, in: dir).reduce(isCopy(file, in: dir) ? fileSize(file) : 0) { $0 + fileSize($1) }
            return bytes > 0 ? Stored(path: path, bytes: bytes) : nil
        }
        .sorted { ($0.bytes, $1.path) > ($1.bytes, $0.path) }
    }

    /// Deletes the index made from `path` (unless another path still uses it) and forgets the path; the mailbox stays, unless it is
    /// Mboxer's own copy (`isCopy`).
    public static func delete(path: String, in dir: URL = directory) {
        manifestLock.lock(); defer { manifestLock.unlock() }
        let together = deletedTogether(with: [URL(fileURLWithPath: path)], in: dir)
        if together.count > 1 { return delete(of: together, in: dir) }
        var m = readManifest(dir)
        guard let base = m.removeValue(forKey: path) else { return }
        if !m.values.contains(base) { remove(base, in: dir) }
        Archive.deleteUnpacked(holding: URL(fileURLWithPath: path), in: dir)
        Maildir.deleteCopy(URL(fileURLWithPath: path), in: dir)
        try? JSONEncoder().encode(m).write(to: manifestURL(dir), options: .atomic)
    }

    /// Deletes every mailbox's photo and scan text (Settings turned it off, S-099).
    public static func deleteImageText(in dir: URL = directory) {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        files.filter { $0.lastPathComponent.contains("." + BodyIndex.Kind.images.rawValue) }.forEach { try? FileManager.default.removeItem(at: $0) }
    }

    /// Deletes indexes unused for `maxAge` (a deleted mailbox, or one moved and not opened since: it rescans once).
    /// Unfinished index files go after a day. Returns how many indexes it deleted. A mailbox's own path is never checked: a moved mailbox keeps its index.
    @discardableResult
    public static func prune(maxAge: TimeInterval = 90 * 86_400, now: Date = Date(), in dir: URL = directory) -> Int {
        let fm = FileManager.default
        let unpacked = Archive.prune(maxAge: maxAge, now: now, in: dir) + Maildir.prune(maxAge: maxAge, now: now, in: dir)
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return unpacked }
        var newest: [String: Date] = [:]
        for f in files where !["paths.json", "Unpacked", "Maildir"].contains(f.lastPathComponent)
            && !f.lastPathComponent.hasPrefix("people") {   // people.json and copies of it that could not be read
            let base = String(f.lastPathComponent.prefix { $0 != "." })
            let d = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            // Left by an index build that was killed (BodyIndex.build); one still running wrote to its file just now.
            if f.lastPathComponent.hasSuffix(".tmp") || f.lastPathComponent.hasSuffix(".tmp.offsets") {
                if now.timeIntervalSince(d) > 86_400 { try? fm.removeItem(at: f) }
                continue
            }
            newest[base] = max(newest[base] ?? .distantPast, d)
        }
        let old = Set(newest.filter { now.timeIntervalSince($0.value) > maxAge }.keys)
        guard !old.isEmpty else { return unpacked }
        old.forEach { remove($0, in: dir) }
        manifestLock.lock(); defer { manifestLock.unlock() }
        let m = readManifest(dir).filter { !old.contains($0.value) }
        try? JSONEncoder().encode(m).write(to: manifestURL(dir), options: .atomic)
        return old.count + unpacked
    }

    /// Which of these mailboxes (as opened) no longer have an index here, so their Spotlight entries go too: deleted in the
    /// app or with `mbox indexes rm`, or unused for too long.
    public static func withoutIndex(_ opened: [String], in dir: URL = directory) -> [String] {
        let indexed = readManifest(dir)
        return opened.filter { recordedPaths(of: URL(fileURLWithPath: $0), in: dir).allSatisfy { indexed[$0] == nil } }
    }

    /// The paths an index of this mailbox can be recorded under, that is the file read: itself, the mbox of an Apple Mail
    /// folder, or a Maildir's copy.
    private static func recordedPaths(of opened: URL, in dir: URL) -> [String] {
        [opened, opened.appendingPathComponent("mbox"), Maildir.copyURL(opened, in: dir)].map { $0.resolvingSymlinksInPath().path }
    }

    /// Indexes before M4 were JSON named by a hash of the path.
    static func removeLegacy(_ path: String) {
        var h: UInt64 = 0xcbf29ce484222325
        for b in path.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        let base = directory.appendingPathComponent(String(h, radix: 16))
        for ext in ["json", "body"] { try? FileManager.default.removeItem(at: base.appendingPathExtension(ext)) }
    }

    // MARK: binary format
    // magic | size | mtime | head | count, then per message: offset, length, flags (1 failed, 2 has date), [date],
    // from, subject, thread, sender, to, list, mailer, labels, attachments. Integers are little-endian u64, strings u32 length + UTF-8.

    static func encode(_ ms: [MessageMeta], _ s: Stamp) -> Data {
        var d = Data()
        func u64(_ v: UInt64) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func str(_ v: String) {
            let b = Array(v.utf8)
            withUnsafeBytes(of: UInt32(b.count).littleEndian) { d.append(contentsOf: $0) }
            d.append(contentsOf: b)
        }
        func list(_ v: [String]) { u64(UInt64(v.count)); v.forEach(str) }
        for v in [magic, s.size, s.mtime, s.head, UInt64(ms.count)] { u64(v) }
        for m in ms {
            u64(UInt64(m.offset)); u64(UInt64(m.length))
            d.append((m.failed ? 1 : 0) | (m.date != nil ? 2 : 0))
            if let t = m.date { u64(t.timeIntervalSince1970.bitPattern) }
            for v in [m.from, m.subject, m.thread, m.sender, m.to, m.list, m.mailer] { str(v) }
            list(m.labels); list(m.attachments)
        }
        return d
    }

    struct Truncated: Error {}

    /// nil when the data is not an index of this exact mailbox (or is damaged).
    static func decode(_ d: Data, _ s: Stamp) -> [MessageMeta]? {
        d.withUnsafeBytes { raw -> [MessageMeta]? in
            var i = 0
            func take(_ n: Int) throws -> Int {
                guard n >= 0, i + n <= raw.count else { throw Truncated() }
                defer { i += n }
                return i
            }
            func u64() throws -> UInt64 { UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: try take(8), as: UInt64.self)) }
            func str() throws -> String {
                let n = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: try take(4), as: UInt32.self)))
                let at = try take(n)
                return String(decoding: UnsafeRawBufferPointer(rebasing: raw[at ..< at + n]), as: UTF8.self)
            }
            func list() throws -> [String] {
                let n = try u64()
                guard n < 1 << 20 else { throw Truncated() }
                return try (0 ..< n).map { _ in try str() }
            }
            do {
                guard try u64() == magic, try u64() == s.size, try u64() == s.mtime, try u64() == s.head else { return nil }
                let count = Int(try u64())
                guard count <= raw.count else { return nil }
                var out: [MessageMeta] = []
                out.reserveCapacity(count)
                for id in 0 ..< count {
                    let offset = Int(try u64()), length = Int(try u64())
                    let flags = raw[try take(1)]
                    let date = flags & 2 != 0 ? Date(timeIntervalSince1970: Double(bitPattern: try u64())) : nil
                    let from = try str(), subject = try str(), thread = try str(), sender = try str(), to = try str()
                    let mailingList = try str(), mailer = try str()
                    out.append(MessageMeta(id: id, offset: offset, length: length, date: date, from: from, subject: subject,
                                           labels: try list(), failed: flags & 1 != 0, thread: thread, sender: sender,
                                           to: to, attachments: try list(), list: mailingList, mailer: mailer))
                }
                return i == raw.count ? out : nil
            } catch { return nil }
        }
    }
}
