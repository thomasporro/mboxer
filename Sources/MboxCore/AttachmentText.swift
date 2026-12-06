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
