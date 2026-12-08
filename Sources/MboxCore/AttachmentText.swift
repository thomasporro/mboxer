import AppKit
import PDFKit

extension MimePart {
    /// shortcut: attachments over 25 MB are skipped, as reading their text takes seconds each; raise it if people ask.
    public static let maxTextBytes = 25 << 20

    /// Text inside an attachment, for search (S-074): PDF, Word, RTF, OpenDocument, plain text and HTML. nil when it has
    /// none: images, encrypted or broken files.
    public var documentText: String? {
        let type = mimeType.lowercased()
        let ext = (displayName as NSString).pathExtension.lowercased()
        guard type != "message/rfc822" else { return nil }   // a forwarded email's own parts are listed separately
        let data = decodedData()
        guard !data.isEmpty, data.count <= Self.maxTextBytes else { return nil }
        if type == "text/html" || ["html", "htm"].contains(ext) { return MIME.stripTags(MIME.string(data, charset: params["charset"])) }
        if type.hasPrefix("text/") || ["txt", "csv", "tsv", "md", "json", "xml", "vcf", "ics", "log"].contains(ext) {
            return MIME.string(data, charset: params["charset"])
        }
        if type == "application/pdf" || ext == "pdf" {
            guard let pdf = PDFDocument(data: data), !pdf.isLocked else { return nil }
            return pdf.string.flatMap { $0.isEmpty ? nil : $0 }
        }
        let kind: NSAttributedString.DocumentType?
        switch ext {
        case "rtf": kind = .rtf
        case "doc": kind = .docFormat
        case "docx": kind = .officeOpenXML
        case "odt": kind = .openDocument
        default: kind = type == "application/rtf" || type == "text/rtf" ? .rtf : nil
        }
        // Never the HTML importer here: it must run on the main thread, and this runs on many.
        guard let kind, let a = try? NSAttributedString(data: data, options: [.documentType: kind], documentAttributes: nil) else { return nil }
        return a.string.isEmpty ? nil : a.string
    }
}

extension ParsedMessage {
    /// Text of every attachment that has some, forwarded emails' attachments included.
    public var attachmentText: String { allAttachments.compactMap(\.documentText).joined(separator: "\n") }
}

extension ParsedMessage {
    /// A list row's snippet when the search hit is only inside an attachment (S-147): "📎 Invoice.pdf: …words around
    /// it…", with the range of the word that matched. nil when the message text has a hit, or no attachment does.
    public func attachmentSnippet(_ terms: [String]) -> (text: String, hit: Range<String.Index>)? {
        guard !terms.isEmpty else { return nil }
        let body = MboxSearch.normalize(searchText)
        guard !terms.contains(where: body.contains) else { return nil }
        let firstWords = terms.map { String($0.split(separator: " ").first ?? Substring($0)) }
        for part in allAttachments {
            guard let doc = part.documentText else { continue }
            let folded = MboxSearch.normalize(doc)
            guard terms.contains(where: folded.contains) else { continue }
            let words = doc.split(whereSeparator: \.isWhitespace)
            guard let i = words.firstIndex(where: { w in firstWords.contains { MboxSearch.normalize(String(w)).contains($0) } }) else { continue }
            let from = max(0, i - 6), to = min(words.count, i + 20)
            let head = "📎 \(part.displayName): " + (from > 0 ? "…" : "") + words[from ..< i].joined(separator: " ") + (i > from ? " " : "")
            let text = head + words[i] + (i + 1 < to ? " " : "") + words[(i + 1) ..< to].joined(separator: " ") + (to < words.count ? "…" : "")
            let start = text.index(text.startIndex, offsetBy: head.count)
            return (text, start ..< text.index(start, offsetBy: words[i].count))
        }
        return nil
    }
}
