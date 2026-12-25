import Compression
import Foundation

/// Google Takeout arrives as a .zip or .tgz, and mailboxes are often kept as .mbox.gz (S-098). Their mailboxes are
/// unpacked once, streamed in 1 MB blocks, into a folder in the index cache named by the archive's size and date;
/// the next open finds that folder and opens at once. The archive itself is only read.
public enum Archive {
    enum Kind { case zip, tgz, gz }

    static func kind(_ url: URL) -> Kind? {
        let name = url.lastPathComponent.lowercased()
        if name.hasSuffix(".zip") { return .zip }
        if name.hasSuffix(".tgz") || name.hasSuffix(".tar.gz") { return .tgz }
        if name.hasSuffix(".gz") { return .gz }
        return nil
    }

    public static func isArchive(_ url: URL) -> Bool { kind(url) != nil && !MailboxSource.isFolder(url) }

    /// Shown while unpacking and as the folder's name: "takeout-20261207T101010Z-001" for "takeout-…-001.zip".
    public static func displayName(_ url: URL) -> String {
        let n = url.lastPathComponent
        for ext in [".tar.gz", ".tgz", ".zip", ".gz"] where n.lowercased().hasSuffix(ext) { return String(n.dropLast(ext.count)) }
        return n
    }

    public struct Failure: LocalizedError {
        public let message: String
        public var errorDescription: String? { message }
    }

    static func root(_ dir: URL) -> URL { dir.appendingPathComponent("Unpacked", isDirectory: true) }

    /// The cache folder for this archive: changes when the archive's size or date changes.
    static func folder(for archive: URL, in dir: URL) throws -> URL {
        let st = try IndexStore.fileStamp(archive)
        var h: UInt64 = 0xcbf29ce484222325
        for b in archive.lastPathComponent.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return root(dir).appendingPathComponent("\(st.size)-\(Int(st.mtime))-\(String(h, radix: 16))", isDirectory: true)
    }

    /// The unpacked folder if this archive was unpacked before; marks it used so cleanup keeps it.
    public static func unpacked(_ archive: URL, in dir: URL = IndexStore.directory) -> URL? {
        guard let f = try? folder(for: archive, in: dir), FileManager.default.fileExists(atPath: f.path) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: f.path)
        return f
    }

    /// Unpacks every mailbox of `archive` and returns the folder holding them. A cancelled or failed unpack leaves nothing.
    public static func unpack(_ archive: URL, in dir: URL = IndexStore.directory, progress: (Double) -> Void = { _ in },
                              isCancelled: () -> Bool = { false }) throws -> URL {
        if let done = unpacked(archive, in: dir) { return done }
        guard let kind = kind(archive) else { throw Failure(message: "“\(archive.lastPathComponent)” isn't a .zip, .tgz or .gz archive.") }
        let final = try folder(for: archive, in: dir)
        let partial = final.appendingPathExtension("partial")
        let fm = FileManager.default
        try? fm.removeItem(at: partial)
        try fm.createDirectory(at: partial, withIntermediateDirectories: true)
        do {
            let data = try Data(contentsOf: archive, options: .alwaysMapped)
            var out = Output(dir: partial)
            switch kind {
            case .zip: try unzip(data, into: &out, progress: progress, isCancelled: isCancelled)
            case .tgz: try untar(data, into: &out, progress: progress, isCancelled: isCancelled)
            case .gz:
                try out.begin(mailboxName(displayName(archive)) ?? displayName(archive))   // "Inbox.mbox.gz" → "Inbox"
                try gunzip(data, progress: progress, isCancelled: isCancelled) { try out.write($0) }
                try out.end()
            }
            if isCancelled() { throw CancellationError() }
            guard out.count > 0 else {
                throw Failure(message: "“\(archive.lastPathComponent)” holds no mailboxes. A Google Takeout of Mail has a Mail folder with .mbox files.")
            }
            try? fm.removeItem(at: final)
            try fm.moveItem(at: partial, to: final)
            return final
        } catch {
            try? fm.removeItem(at: partial)
            throw error
        }
    }

    /// The unpacked folder that holds `mailbox`, if it came from an archive.
    private static func folder(holding mailbox: URL, in dir: URL) -> URL? {
        let r = root(dir).standardizedFileURL.path + "/"
        let p = mailbox.standardizedFileURL.path
        guard p.hasPrefix(r), let first = p.dropFirst(r.count).split(separator: "/").first else { return nil }
        return root(dir).appendingPathComponent(String(first))
    }

    /// Every mailbox unpacked from the archive `mailbox` came from, itself included; empty if it didn't come from one.
    /// They go together: a folder missing one would still look like the whole archive.
    static func unpackedTogether(with mailbox: URL, in dir: URL) -> [URL] {
        guard let f = folder(holding: mailbox, in: dir) else { return [] }
        return (try? FileManager.default.contentsOfDirectory(at: f, includingPropertiesForKeys: [.fileSizeKey]))?
            .filter { $0.pathExtension == "mbox" } ?? []   // not Finder's .DS_Store
    }

    /// Deletes the unpacked copy that holds `mailbox`, if it is one (Delete Cache, S-089).
    static func deleteUnpacked(holding mailbox: URL, in dir: URL) {
        if let f = folder(holding: mailbox, in: dir) { try? FileManager.default.removeItem(at: f) }
    }

    /// Deletes unpacked archives not opened for `maxAge` (S-059). Returns how many.
    @discardableResult
    static func prune(maxAge: TimeInterval, now: Date, in dir: URL) -> Int {
        let fm = FileManager.default
        let all = (try? fm.contentsOfDirectory(at: root(dir), includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let old = all.filter { u in
            let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            return now.timeIntervalSince(d) > (u.pathExtension == "partial" ? 86_400 : maxAge)   // a partial one may be unpacking now
        }
        old.forEach { try? fm.removeItem(at: $0) }
        return old.count
    }

    // MARK: output

    /// Writes unpacked mailboxes into the folder, one file each; names that clash get " 2", " 3".
    struct Output {
        let dir: URL
        var count = 0
        var handle: FileHandle?
        var buffer = Data()

        init(dir: URL) { self.dir = dir }

        mutating func begin(_ name: String) throws {
            var file = dir.appendingPathComponent(name + ".mbox")
            var n = 2
            while FileManager.default.fileExists(atPath: file.path) { file = dir.appendingPathComponent("\(name) \(n).mbox"); n += 1 }
            FileManager.default.createFile(atPath: file.path, contents: nil)
            handle = try FileHandle(forWritingTo: file)
            count += 1
        }

        mutating func write(_ d: Data) throws {
            if buffer.isEmpty, d.count >= 1 << 20 { return try handle?.write(contentsOf: d) ?? () }   // already a full block
            buffer.append(d)
            if buffer.count >= 1 << 20 { try flush() }
        }

        mutating func flush() throws {
            guard !buffer.isEmpty else { return }
            try handle?.write(contentsOf: buffer)
            buffer.removeAll(keepingCapacity: true)
        }

        mutating func end() throws {
            try flush()
            try handle?.close()
            handle = nil
        }
    }

    /// Mailbox entries: `Mail/Inbox.mbox`, or the `mbox` file of an Apple Mail `Name.mbox` folder. Returns its name.
    static func mailboxName(_ path: String) -> String? {
        let parts = path.split(separator: "/")
        // Archives made on a Mac carry `._name` resource forks (tar) and a `__MACOSX` folder (zip): not mail.
        guard let last = parts.last, !last.hasPrefix("._"), !parts.contains("__MACOSX") else { return nil }
        if last.lowercased().hasSuffix(".mbox") { return String(last.dropLast(5)) }
        if last == "mbox", parts.count > 1, parts[parts.count - 2].lowercased().hasSuffix(".mbox") { return String(parts[parts.count - 2].dropLast(5)) }
        return nil
    }

    // MARK: deflate

    static let block = 1 << 20

    /// Decompresses raw DEFLATE from `data[range]` in 1 MB blocks; returns how many input bytes the stream used.
    @discardableResult
    static func inflate(_ data: Data, from start: Int, count: Int? = nil, done: Int = 0, total: Int, progress: (Double) -> Void,
                        isCancelled: () -> Bool, _ sink: (Data) throws -> Void) throws -> Int {
        let end = count.map { start + $0 } ?? data.count
        return try withoutActuallyEscaping(sink) { sink in
            let filter = try OutputFilter(.decompress, using: .zlib, bufferCapacity: block) { chunk in
                if let chunk { try sink(chunk) }
            }
            try data.withUnsafeBytes { (all: UnsafeRawBufferPointer) in
                var pos = start
                while pos < end {   // slices of the mapped archive: no copy
                    if isCancelled() { throw CancellationError() }
                    let n = min(block, end - pos)
                    try filter.write(UnsafeRawBufferPointer(rebasing: all[pos ..< pos + n]))
                    pos += n
                    progress(Double(done + pos - start) / Double(max(total, 1)))
                }
            }
            try filter.finalize()
            return end - start
        }
    }

    // MARK: gzip

    /// The DEFLATE stream of a gzip file starts after its header (RFC 1952).
    static func gzipBody(_ d: Data) throws -> Int {
        func byte(_ i: Int) -> UInt8 { d[d.startIndex + i] }
        guard d.count > 18, byte(0) == 0x1f, byte(1) == 0x8b, byte(2) == 8 else { throw Failure(message: "This .gz file is damaged.") }
        let flags = byte(3)
        var p = 10
        if flags & 4 != 0 { p += 2 + Int(byte(p)) + Int(byte(p + 1)) << 8 }   // FEXTRA
        if flags & 8 != 0 { while p < d.count, byte(p) != 0 { p += 1 }; p += 1 }   // FNAME
        if flags & 16 != 0 { while p < d.count, byte(p) != 0 { p += 1 }; p += 1 }   // FCOMMENT
        if flags & 2 != 0 { p += 2 }   // FHCRC
        guard p < d.count else { throw Failure(message: "This .gz file is damaged.") }
        return p
    }

    // shortcut: reads the first gzip member only and skips its CRC; Takeout and `gzip` write one member.
    static func gunzip(_ data: Data, progress: (Double) -> Void, isCancelled: () -> Bool, _ sink: (Data) throws -> Void) throws {
        let start = try gzipBody(data)
        try inflate(data, from: start, total: data.count, progress: progress, isCancelled: isCancelled, sink)
    }

    // MARK: tar

    /// Streams the tar inside a .tgz, writing its mailbox entries (ustar, GNU long names and pax paths).
    static func untar(_ data: Data, into out: inout Output, progress: (Double) -> Void, isCancelled: () -> Bool) throws {
        var t = TarReader()
        try gunzip(data, progress: progress, isCancelled: isCancelled) { chunk in try t.feed(chunk, &out) }
        try out.end()
    }

    struct TarReader {
        var header = Data()
        var remaining = 0, padding = 0
        var writing = false
        var longName: String?
        var meta: Data?   // a GNU long name ('L') or pax header ('x') being read
        var metaIsPax = false

        mutating func feed(_ chunk: Data, _ out: inout Output) throws {
            var i = chunk.startIndex
            while i < chunk.endIndex {
                if remaining > 0 {
                    let n = min(remaining, chunk.endIndex - i)
                    let part = chunk[i ..< i + n]
                    if writing { try out.write(Data(part)) } else if meta != nil { meta!.append(part) }
                    remaining -= n; i += n
                    if remaining == 0 { try finishEntry(&out) }
                } else if padding > 0 {
                    let n = min(padding, chunk.endIndex - i)
                    padding -= n; i += n
                } else {
                    let n = min(512 - header.count, chunk.endIndex - i)
                    header.append(chunk[i ..< i + n]); i += n
                    if header.count == 512 { try startEntry(&out); header.removeAll(keepingCapacity: true) }
                }
            }
        }

        mutating func startEntry(_ out: inout Output) throws {
            let h = [UInt8](header)
            guard h.contains(where: { $0 != 0 }) else { return }   // the end blocks
            func str(_ r: Range<Int>) -> String { String(decoding: h[r].prefix { $0 != 0 }, as: UTF8.self) }
            let size: Int
            if h[124] & 0x80 != 0 { size = h[125 ..< 136].reduce(0) { $0 << 8 | Int($1) } }   // GNU base-256
            else { size = Int(str(124 ..< 136).trimmingCharacters(in: .whitespaces), radix: 8) ?? 0 }
            let type = h[156]
            var name = str(0 ..< 100)
            if str(257 ..< 262) == "ustar", !str(345 ..< 500).isEmpty { name = str(345 ..< 500) + "/" + name }
            if let l = longName { name = l; longName = nil }
            remaining = size
            padding = (512 - size % 512) % 512
            if type == UInt8(ascii: "L") || type == UInt8(ascii: "x") { meta = Data(); metaIsPax = type == UInt8(ascii: "x"); writing = false }
            else if type == 0 || type == UInt8(ascii: "0"), let m = Archive.mailboxName(name) { try out.begin(m); writing = true }
            if remaining == 0 { try finishEntry(&out) }
        }

        mutating func finishEntry(_ out: inout Output) throws {
            if writing { try out.end(); writing = false }
            guard let m = meta else { return }
            meta = nil
            let text = String(decoding: m, as: UTF8.self)
            if metaIsPax {   // "<len> key=value\n" records; only the path matters (extended attributes don't)
                longName = text.split(separator: "\n").first { $0.contains(" path=") }
                    .map { String($0[$0.range(of: " path=")!.upperBound...]) }
            } else {
                longName = String(text.prefix { $0 != "\0" })
            }
        }
    }

    // MARK: zip

    struct ZipEntry { var name: String; var method: Int; var compressed: Int; var size: Int; var offset: Int; var flags = 0 }

    /// Entries from the central directory, Zip64 included (Takeouts over 4 GB).
    static func zipEntries(_ d: Data) throws -> [ZipEntry] {
        let bad = Failure(message: "This .zip file is damaged or incomplete. Download it from Google Takeout again.")
        func u16(_ i: Int) -> Int { Int(d[d.startIndex + i]) | Int(d[d.startIndex + i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        func u64(_ i: Int) -> Int { u32(i) | u32(i + 4) << 32 }
        guard d.count >= 22 else { throw bad }
        var eocd = d.count - 22
        let floor = max(0, d.count - 22 - 65_535)
        while eocd >= floor, u32(eocd) != 0x0605_4b50 { eocd -= 1 }
        guard eocd >= floor else { throw bad }
        var count = u16(eocd + 10), cd = u32(eocd + 16)
        if eocd >= 20, u32(eocd - 20) == 0x0706_4b50 {   // Zip64 locator
            let z = u64(eocd - 12)
            guard z + 56 <= d.count, u32(z) == 0x0606_4b50 else { throw bad }
            count = u64(z + 32); cd = u64(z + 48)
        }
        var entries: [ZipEntry] = []
        var p = cd
        for _ in 0 ..< count {
            guard p + 46 <= d.count, u32(p) == 0x0201_4b50 else { throw bad }
            let nameLen = u16(p + 28), extraLen = u16(p + 30), commentLen = u16(p + 32)
            guard p + 46 + nameLen + extraLen <= d.count else { throw bad }
            var e = ZipEntry(name: String(decoding: d[d.startIndex + p + 46 ..< d.startIndex + p + 46 + nameLen], as: UTF8.self),
                             method: u16(p + 10), compressed: u32(p + 20), size: u32(p + 24), offset: u32(p + 42), flags: u16(p + 8))
            var x = p + 46 + nameLen
            let xEnd = x + extraLen
            while x + 4 <= xEnd {   // Zip64 extra field: the 0xFFFFFFFF fields, in order
                let id = u16(x), len = u16(x + 2)
                if id == 1 {
                    var f = x + 4
                    if e.size == 0xFFFF_FFFF { e.size = u64(f); f += 8 }
                    if e.compressed == 0xFFFF_FFFF { e.compressed = u64(f); f += 8 }
                    if e.offset == 0xFFFF_FFFF { e.offset = u64(f) }
                }
                x += 4 + len
            }
            entries.append(e)
            p = xEnd + commentLen
        }
        return entries
    }

    /// Where an entry's data starts, after its local header.
    static func entryStart(_ d: Data, _ e: ZipEntry) throws -> Int {
        func u16(_ i: Int) -> Int { Int(d[d.startIndex + i]) | Int(d[d.startIndex + i + 1]) << 8 }
        guard e.offset + 30 <= d.count, u16(e.offset) == 0x4b50, u16(e.offset + 2) == 0x0403 else {
            throw Failure(message: "This .zip file is damaged or incomplete. Download it from Google Takeout again.")
        }
        let start = e.offset + 30 + u16(e.offset + 26) + u16(e.offset + 28)
        guard start + e.compressed <= d.count else { throw Failure(message: "This .zip file is incomplete. Download it from Google Takeout again.") }
        return start
    }

    static let zipEntryLimit = 256 << 20

    /// One entry of a small .zip in memory (a file inside an attachment, S-152): stored or deflated, not encrypted.
    static func zipData(_ d: Data, _ e: ZipEntry) throws -> Data {
        guard e.flags & 1 == 0, e.method == 0 || e.method == 8 else { throw Failure(message: "“\(e.name)” can't be read from its .zip.") }
        let start = try entryStart(d, e)
        if e.method == 0 { return d.subdata(in: d.startIndex + start ..< d.startIndex + start + e.compressed) }
        let tooBig = Failure(message: "“\(e.name)” is too big to show from its .zip.")
        guard e.size <= zipEntryLimit else { throw tooBig }
        var out = Data(capacity: e.size)
        try inflate(d, from: start, count: e.compressed, total: e.compressed, progress: { _ in }, isCancelled: { false }) {
            guard out.count + $0.count <= zipEntryLimit else { throw tooBig }   // a zip bomb lies about its size
            out.append($0)
        }
        return out
    }

    static func unzip(_ d: Data, into out: inout Output, progress: (Double) -> Void, isCancelled: () -> Bool) throws {
        let mailboxes = try zipEntries(d).compactMap { e in mailboxName(e.name).map { (e, $0) } }
        let total = mailboxes.reduce(0) { $0 + $1.0.compressed }
        var done = 0
        for (e, name) in mailboxes {
            let start = try entryStart(d, e)
            try out.begin(name)
            switch e.method {
            case 0:   // stored: copy in blocks
                var p = start
                while p < start + e.compressed {
                    if isCancelled() { throw CancellationError() }
                    let n = min(block, start + e.compressed - p)
                    try out.write(d.subdata(in: p ..< p + n)); p += n
                    progress(Double(done + p - start) / Double(max(total, 1)))
                }
            case 8:
                try inflate(d, from: start, count: e.compressed, done: done, total: total, progress: progress, isCancelled: isCancelled) { try out.write($0) }
            default:
                throw Failure(message: "“\(name)” is compressed in a way Mboxer can't read. Unzip it in Finder, then open the .mbox file.")
            }
            try out.end()
            done += e.compressed
        }
    }
}
