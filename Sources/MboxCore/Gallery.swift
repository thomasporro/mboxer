import Foundation
import ImageIO

/// One attachment in the gallery (S-100): which message and part it is, and enough to filter, sort and dedupe it
/// without reading the mailbox again.
public struct GalleryItem: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: Int, Codable, Sendable, CaseIterable { case photo, document, other }
    public let message: Int    // MessageMeta.id
    public let part: Int       // index in ParsedMessage.allAttachments
    public let name: String
    public let kind: Kind
    public let size: Int
    public let hash: UInt64    // of the first and last 64 KB and the size: equal files sent again share it
    /// A file inside a .zip attachment (S-152): its place in the zip, and the zip's name. nil for the attachment itself.
    public var entry: Int? = nil
    public var zip: String? = nil
    public var id: Int64 { Int64(message) << 32 | Int64(part) << 16 | Int64(entry.map { $0 + 1 } ?? 0) }

    /// What a document is (S-149), from its file name; nil for photos and other files.
    public enum DocumentType: Int, CaseIterable, Sendable {
        case pdf, text, spreadsheet, presentation, plainText

        /// For a file already known to be a document.
        // shortcut: the MIME type isn't saved, so a document without a known extension (text/*, mostly) is Plain Text;
        // save the type in GalleryItem (and bump Gallery.version) if Office files without extensions turn up
        init(document name: String) { self = Self.byExtension[(name as NSString).pathExtension.lowercased()] ?? .plainText }

        /// Every extension that makes a file a document, and its type: the one list `Gallery.kind` reads too.
        static let byExtension: [String: DocumentType] = [
            "pdf": .pdf,
            "doc": .text, "docx": .text, "odt": .text, "rtf": .text, "pages": .text,
            "xls": .spreadsheet, "xlsx": .spreadsheet, "ods": .spreadsheet, "csv": .spreadsheet, "numbers": .spreadsheet,
            "ppt": .presentation, "pptx": .presentation, "odp": .presentation, "key": .presentation,
            "txt": .plainText,
        ]

        /// From a file name alone (search, S-150): nil unless the name says it's a document.
        public init?(fileName: String) {
            guard Gallery.kind(name: fileName, type: "") == .document else { return nil }
            self.init(document: fileName)
        }

        /// The word after `type:` in Search (S-150).
        public static let searchWords: [String: DocumentType] =
            ["pdf": .pdf, "document": .text, "spreadsheet": .spreadsheet, "presentation": .presentation, "text": .plainText]
    }
    public var documentType: DocumentType? { kind == .document ? DocumentType(document: name) : nil }
}

/// Every attachment of a mailbox, built once in the background and saved beside its index (`.gallery`).
public enum Gallery {
    static let version = 2   // 2: files inside .zip attachments (S-152)
    /// Images smaller than this on their short side are logos, icons and spacers: left out.
    static let minPhotoSide = 120

    struct Saved: Codable { var version: Int; var size: Int; var mtime: Double; var count: Int; var items: [GalleryItem] }

    static func url(for f: MboxFile) throws -> URL {
        try IndexStore.baseURL(IndexStore.stamp(f)).appendingPathExtension("gallery")
    }

    public static func load(for f: MboxFile, expectedCount: Int) -> [GalleryItem]? {
        guard let st = try? IndexStore.fileStamp(f.url), let d = try? Data(contentsOf: url(for: f)),
              let s = try? PropertyListDecoder().decode(Saved.self, from: d),
              s.version == version, s.size == st.size, s.mtime == st.mtime, s.count == expectedCount else { return nil }
        return s.items
    }

    public static func kind(name: String, type: String) -> GalleryItem.Kind {
        let ext = (name as NSString).pathExtension.lowercased()
        let t = type.lowercased()
        if t.hasPrefix("image/") || ["jpg", "jpeg", "png", "heic", "heif", "gif", "tif", "tiff", "webp", "bmp"].contains(ext) { return .photo }
        if t == "application/pdf" || t.hasPrefix("text/") || t.contains("officedocument") || t.contains("msword") || t.contains("opendocument")
            || GalleryItem.DocumentType.byExtension[ext] != nil {
            return .document
        }
        return .other
    }

    /// Reads every message with attachments (all cores, like the text indexes) and saves the list. nil if cancelled.
    public static func build(_ f: MboxFile, _ metas: [MessageMeta], progress: ((Double) -> Void)? = nil,
                             isCancelled: @escaping @Sendable () -> Bool = { false }) throws -> [GalleryItem]? {
        let st = try IndexStore.fileStamp(f.url)
        let withAttachments = metas.filter { !$0.attachments.isEmpty }
        var all: [GalleryItem] = []
        var start = 0
        while start < withAttachments.count {
            if isCancelled() { return nil }
            let end = min(start + 256, withAttachments.count)
            var found = [[GalleryItem]](repeating: [], count: end - start)
            found.withUnsafeMutableBufferPointer { buf in
                let b = buf, s = start
                DispatchQueue.concurrentPerform(iterations: end - start) { i in
                    let m = withAttachments[s + i]
                    let msg = ParsedMessage(data: f.rawMessage(m), forDisplay: false)
                    b[i] = msg.allAttachments.enumerated().flatMap { j, part in items(part, message: m.id, index: j) }
                }
            }
            all += found.joined()
            start = end
            progress?(Double(start) / Double(max(withAttachments.count, 1)))
        }
        let saved = Saved(version: version, size: st.size, mtime: st.mtime, count: metas.count, items: all)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try? encoder.encode(saved).write(to: url(for: f), options: .atomic)   // a failed write only costs a rebuild
        return all
    }

    /// The attachment, then the photos and documents inside it when it is a .zip.
    static func items(_ part: MimePart, message: Int, index: Int) -> [GalleryItem] {
        guard part.mimeType.lowercased() != "message/rfc822" else { return [] }   // forwarded emails list their own parts
        let data = part.decodedData()
        guard !data.isEmpty, let me = item(data, name: part.displayName, type: part.mimeType, message: message, part: index) else { return [] }
        let type = part.mimeType.lowercased()
        let isZip = (me.name as NSString).pathExtension.lowercased() == "zip" || type.hasSuffix("/zip") || type.hasSuffix("zip-compressed")
        return [me] + (isZip ? zipItems(data, zip: me.name, message: message, part: index) : [])
    }

    /// Photos and documents packed in a .zip attachment (S-152). Folders, Mac metadata, nested zips and other files stay
    /// inside; an encrypted or damaged zip gives none, so it shows only as itself.
    static func zipItems(_ data: Data, zip: String, message: Int, part: Int) -> [GalleryItem] {
        guard let entries = try? Archive.zipEntries(data) else { return [] }
        return entries.enumerated().compactMap { i, e in
            let path = e.name.split(separator: "/")
            guard i < 0xFFFF, !e.name.hasSuffix("/"), let file = path.last.map(String.init), !file.hasPrefix("."),
                  !path.contains("__MACOSX"), kind(name: file, type: "") != .other,
                  let d = try? Archive.zipData(data, e), !d.isEmpty else { return nil }
            return item(d, name: file, type: "", message: message, part: part, entry: i, zip: zip)
        }
    }

    /// The file's bytes: the attachment, or the file inside its .zip.
    public static func data(_ item: GalleryItem, in parts: [MimePart]) -> Data? {
        guard parts.indices.contains(item.part) else { return nil }
        let d = parts[item.part].decodedData()
        guard let entry = item.entry else { return d }
        guard let entries = try? Archive.zipEntries(d), entries.indices.contains(entry) else { return nil }
        return try? Archive.zipData(d, entries[entry])
    }

    static func item(_ data: Data, name: String, type: String, message: Int, part: Int, entry: Int? = nil, zip: String? = nil) -> GalleryItem? {
        let kind = kind(name: name, type: type)
        if kind == .photo {
            guard let src = CGImageSourceCreateWithData(data as CFData, nil),
                  let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int,
                  min(w, h) >= minPhotoSide else { return nil }
        }
        return GalleryItem(message: message, part: part, name: name, kind: kind, size: data.count, hash: fingerprint(data), entry: entry, zip: zip)
    }

    /// FNV-1a of the size, first 64 KB and last 64 KB: cheap on big files, and two different files rarely share all three.
    static func fingerprint(_ d: Data) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325 ^ UInt64(d.count)
        d.withUnsafeBytes { raw in
            let n = raw.count, edge = 64 << 10
            for r in [0 ..< min(n, edge), max(min(n, edge), n - edge) ..< n] {
                for i in r { h = (h ^ UInt64(raw[i])) &* 0x100000001b3 }
            }
        }
        return h
    }

    /// Each file once: the first of equal ones in `items`' order (pass them newest first to keep the newest copy).
    public static func unique(_ items: [GalleryItem]) -> [GalleryItem] {
        var seen = Set<[UInt64]>()
        return items.filter { seen.insert([UInt64($0.size), $0.hash]).inserted }
    }
}

extension Gallery {
    /// Copies the files out to `dir` (S-101): each email parsed once, clashing names numbered, and each file dated like
    /// its email so Finder and Photos sort them by when they were sent. Returns the files written; stops when cancelled.
    public static func save(_ items: [GalleryItem], from f: MboxFile, metas: [MessageMeta], to dir: URL,
                            progress: (Int) -> Void = { _ in }, isCancelled: () -> Bool = { false }) throws -> [URL] {
        var urls: [URL] = []
        for (message, group) in Dictionary(grouping: items, by: \.message).sorted(by: { $0.key < $1.key }) {
            if isCancelled() { break }
            let parts = ParsedMessage(data: f.rawMessage(metas[message]), forDisplay: false).allAttachments
            for item in group {
                guard let bytes = data(item, in: parts) else { continue }
                let url = Exporter.uniqueURL(in: dir, name: Exporter.safeName(item.name, fallback: "attachment"))
                try bytes.write(to: url, options: .withoutOverwriting)
                if let date = metas[message].date {
                    try? FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: url.path)
                }
                urls.append(url)
            }
            progress(urls.count)
        }
        return urls
    }
}
