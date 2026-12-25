import AppKit
import ImageIO
import PDFKit
import Vision

extension MimePart {
    /// Photos smaller than this on their short side are logos, spacers and signatures: no text worth finding.
    static let minImageSide = 200
    /// Recognition runs on a copy at most this many pixels on its long side: enough for receipts, far less work.
    static let maxImageSide = 2_048
    /// A scanned PDF is read up to this page; long scans are rare and slow.
    static let maxScannedPages = 20

    var isPDF: Bool { mimeType.lowercased() == "application/pdf" || (displayName as NSString).pathExtension.lowercased() == "pdf" }

    /// Text recognised in a photo or a scanned (image-only) PDF, for search (S-099). nil for anything else.
    /// Throws when Vision itself fails, which is not the same as a photo without words.
    public func recognizedText(_ recognize: (CGImage) throws -> String? = MimePart.recognize) throws -> String? {
        let type = mimeType.lowercased()
        let ext = (displayName as NSString).pathExtension.lowercased()
        let data = decodedData()
        guard !data.isEmpty, data.count <= Self.maxTextBytes else { return nil }
        if isPDF {
            // Has text: S-074 reads it. Page by page, stopping at the first with text: the whole document's text of a
            // 17 MB PDF took 250 MB at once (S-148).
            guard let pdf = PDFDocument(data: data), !pdf.isLocked, !(0 ..< pdf.pageCount).contains(where: { i in
                autoreleasepool { !(pdf.page(at: i)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            }) else { return nil }
            let pages = try (0 ..< min(pdf.pageCount, Self.maxScannedPages)).compactMap { i -> String? in
                try autoreleasepool {
                    guard let page = pdf.page(at: i) else { return nil }
                    let box = page.bounds(for: .mediaBox).size
                    let scale = CGFloat(Self.maxImageSide) / max(box.width, box.height, 1)
                    let image = page.thumbnail(of: NSSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
                    return try image.cgImage(forProposedRect: nil, context: nil, hints: nil).flatMap { try Self.read($0, recognize) }
                }
            }
            return pages.isEmpty ? nil : pages.joined(separator: "\n")
        }
        guard type.hasPrefix("image/") || ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff"].contains(ext),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              min(w, h) >= Self.minImageSide else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,   // phone photos are stored sideways
            kCGImageSourceThumbnailMaxPixelSize: min(max(w, h), Self.maxImageSide),
        ]
        return try CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).flatMap { try Self.read($0, recognize) }
    }

    /// Reads one image. After an error it tries a picture of a word: when that fails as well, Vision is failing (busy, or
    /// its models didn't load) and the error is thrown, so the caller reads this image another time. When only this image
    /// keeps failing, it counts as having no words, so it can't hold up the rest.
    private static func read(_ image: CGImage, _ recognize: (CGImage) throws -> String?) throws -> String? {
        for _ in 0 ..< 3 {
            do { return try recognize(image) } catch { _ = try recognize(probe) }
        }
        return nil
    }

    /// A word, not a blank page: Vision loads its language files only when it finds text.
    private static let probe: CGImage = {
        let ctx = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        let word = NSAttributedString(string: "Hello", attributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black])
        ctx.textPosition = CGPoint(x: 30, y: 35)
        CTLineDraw(CTLineCreateWithAttributedString(word), ctx)
        return ctx.makeImage()!
    }()

    /// The Mac's preferred languages that Vision reads, then English. Detecting the language instead loaded a model
    /// for each one it met: 2,500 messages peaked 150–300 MB higher, and ran slower (S-148). Empty: detect.
    /// Settings › Privacy › Read every language: detect instead, for mail in alphabets the Mac doesn't list.
    public static let everyLanguageKey = "readEveryLanguage"
    /// Read from the app's preferences, so `mbox` (another process) reads photos the same way.
    static var everyLanguage: Bool { CFPreferencesCopyAppValue(everyLanguageKey as CFString, "local.mboxer" as CFString) as? Bool ?? false }
    static let languages: [String] = {
        let supported = (try? VNRecognizeTextRequest().supportedRecognitionLanguages()) ?? []
        var out: [String] = []
        for p in Locale.preferredLanguages + ["en-US"] {
            let code = Locale(identifier: p).language.languageCode?.identifier ?? p
            if let s = supported.first(where: { $0 == p || $0 == code || $0.hasPrefix(code + "-") }), !out.contains(s) { out.append(s) }
        }
        return out
    }()

    /// On-device text recognition (Vision; macOS 10.15+, so it runs on every macOS the app supports).
    // shortcut: VNRecognizeTextRequest only; RecognizeDocumentsRequest (macOS 26) also reads tables, add it if people ask.
    public static func recognize(_ image: CGImage) throws -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        if everyLanguage || languages.isEmpty { request.automaticallyDetectsLanguage = true } else { request.recognitionLanguages = languages }
        try VNImageRequestHandler(cgImage: image).perform([request])
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }
}

extension ParsedMessage {
    /// Text recognised in every photo and scanned PDF, forwarded emails' attachments included.
    /// Only photos, or only scanned PDFs: Settings turns each on and off (S-148).
    public func recognizedText(photos: Bool = true, scans: Bool = true,
                               _ recognize: (CGImage) throws -> String? = MimePart.recognize) throws -> String {
        try allAttachments.filter { $0.isPDF ? scans : photos }
            .compactMap { try $0.recognizedText(recognize) }.joined(separator: "\n")
    }
}
