import AppKit
import Testing
@testable import MboxCore

/// Words in a photo and in a scanned PDF are found; logos are skipped (S-099).
struct ImageTextTests {
    /// GitHub's macOS VMs set CI, and Vision throws there.
    static let canReadText = ProcessInfo.processInfo.environment["CI"] == nil

    /// Black words on white, drawn as pixels (no text layer), `w` × `h`.
    static func picture(_ words: String, w: Int = 1_200, h: Int = 400) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let font = NSFont.systemFont(ofSize: CGFloat(h) / 5, weight: .bold)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: [.font: font, .foregroundColor: NSColor.black]))
        ctx.textPosition = CGPoint(x: CGFloat(w) / 20, y: CGFloat(h) / 2.5)
        CTLineDraw(line, ctx)
        return ctx.makeImage()!
    }

    static func png(_ image: CGImage) -> Data {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
    }

    /// A one-page PDF holding only a picture, as a scanner writes it.
    static func scannedPDF(_ words: String) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 204)
        let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        ctx.beginPDFPage(nil)
        ctx.draw(picture(words), in: box)
        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }

    static func message(_ parts: [(name: String, type: String, data: Data)]) -> ParsedMessage {
        ParsedMessage(data: Data(raw(parts).utf8), forDisplay: false)
    }

    static func raw(_ parts: [(name: String, type: String, data: Data)]) -> String {
        var s = "From a@b Mon Jan 1 00:00:00 2024\r\nFrom: a@b\r\nSubject: scans\r\nMIME-Version: 1.0\r\n"
        s += "Content-Type: multipart/mixed; boundary=XX\r\n\r\n--XX\r\nContent-Type: text/plain\r\n\r\nsee attached\r\n"
        for p in parts {
            s += "--XX\r\nContent-Type: \(p.type); name=\"\(p.name)\"\r\nContent-Disposition: attachment; filename=\"\(p.name)\"\r\n"
            s += "Content-Transfer-Encoding: base64\r\n\r\n\(p.data.base64EncodedString(options: .lineLength76Characters))\r\n"
        }
        s += "--XX--\r\n"
        return s
    }

    /// The app reads photos in `mbox _read-images` so Vision's models go when it quits (S-148): the helper writes the
    /// index the app then loads, reading only what Settings asks for. Needs `swift build` to have built `mbox`.
    @Test(.enabled(if: canReadText)) func helperProcessWritesTheIndex() throws {
        let mbox = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../.build/debug/mbox").standardized
        guard FileManager.default.isExecutableFile(atPath: mbox.path) else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("helper-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("photos.mbox")
        try Data((Self.raw([("receipt.png", "image/png", Self.png(Self.picture("IKEA RECEIPT 4521")))])
                  + Self.raw([("scan.pdf", "application/pdf", Self.scannedPDF("PLUMBER QUOTE"))])).utf8).write(to: url)
        let f = try MboxFile(url: url)
        defer { IndexStore.delete(of: [url]) }
        let (idx, _) = try IndexStore.loadOrBuild(f)
        #expect(idx.messages.count == 2)
        // The helper, then (no helper: snapshot builds) this process: the same index either way.
        for helper in [mbox, nil] {
            try? FileManager.default.removeItem(at: BodyIndex.url(for: f, .images))   // this mailbox's only
            let seen = Flag()
            let images = try #require(ImageTextHelper.read(f, idx.messages, photos: true, scans: false, helper: helper,
                                                           progress: { _ in seen.set() }, isCancelled: { false }))
            #expect(images.matches("ikea").contains(0))
            #expect(images.matches("plumber").isEmpty)   // scans were off
            #expect(seen.isSet)
        }
    }

    @Test(.enabled(if: canReadText)) func photoAndScanAreReadLogoIsSkipped() throws {
        let msg = Self.message([
            ("receipt.png", "image/png", Self.png(Self.picture("IKEA RECEIPT 4521"))),
            ("scan.pdf", "application/pdf", Self.scannedPDF("PLUMBER QUOTE")),
            ("logo.png", "image/png", Self.png(Self.picture("LOGO", w: 150, h: 60))),
        ])
        let text = MboxSearch.normalize(try msg.recognizedText())
        #expect(text.contains("ikea"))
        #expect(text.contains("4521"))
        #expect(text.contains("plumber"))
        #expect(!text.contains("logo"))   // under 200 px: not read
        #expect(msg.attachmentText.isEmpty)   // none of them has a text layer: S-074 finds nothing

        // Settings reads photos and scanned documents separately (S-148)
        let photos = MboxSearch.normalize(try msg.recognizedText(photos: true, scans: false))
        #expect(photos.contains("ikea") && !photos.contains("plumber"))
        let scans = MboxSearch.normalize(try msg.recognizedText(photos: false, scans: true))
        #expect(scans.contains("plumber") && !scans.contains("ikea"))
        #expect(try msg.recognizedText(photos: false, scans: false).isEmpty)
    }

    @Test func aPDFWithTextIsLeftToAttachmentSearch() throws {
        let pdf = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 300, height: 100)
        let ctx = CGContext(consumer: CGDataConsumer(data: pdf)!, mediaBox: &box, nil)!
        ctx.beginPDFPage(nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Invoice Lisbon", attributes: [.font: NSFont.systemFont(ofSize: 20)]))
        ctx.textPosition = CGPoint(x: 10, y: 40)
        CTLineDraw(line, ctx)
        ctx.endPDFPage(); ctx.closePDF()
        let msg = Self.message([("invoice.pdf", "application/pdf", pdf as Data)])
        #expect(try msg.recognizedText().isEmpty)
        #expect(msg.attachmentText.contains("Lisbon"))
    }
}

/// Stopping halfway keeps what was read: the next build starts where it stopped (S-099).
@Test func imageTextResumesWhereItStopped() throws {
    var mbox = ""
    for i in 0 ..< 40 {
        let png = ImageTextTests.png(ImageTextTests.picture("WORD\(i)X", w: 600, h: 200))
        mbox += "From a@b Mon Jan 1 00:00:00 2024\r\nFrom: a@b\r\nSubject: \(i)\r\nMIME-Version: 1.0\r\n"
        mbox += "Content-Type: multipart/mixed; boundary=XX\r\n\r\n--XX\r\nContent-Type: image/png; name=\"p.png\"\r\n"
        mbox += "Content-Disposition: attachment; filename=\"p.png\"\r\nContent-Transfer-Encoding: base64\r\n\r\n"
        mbox += png.base64EncodedString(options: .lineLength76Characters) + "\r\n--XX--\r\n\r\n"
    }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("resume-\(UUID().uuidString).mbox")
    try Data(mbox.utf8).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let f = try MboxFile(url: url)
    let (idx, _) = try IndexStore.loadOrBuild(f)
    defer { IndexStore.delete(of: [url]) }
    #expect(idx.messages.count == 40)

    // Vision throws on GitHub's VMs, which rightly ends a build: a stand-in reads there.
    let read: @Sendable (CGImage) throws -> String? = { image in
        ImageTextTests.canReadText ? try MimePart.recognize(image) : "WORD \(image.width)"
    }
    let stop = Flag()
    let first = try BodyIndex.build(f, idx.messages, kind: .images, recognize: read, progress: { _ in stop.set() }, isCancelled: { stop.isSet })
    #expect(first == nil)   // stopped after the first 32 messages
    var progress: [Double] = []
    let done = try #require(try BodyIndex.build(f, idx.messages, kind: .images, recognize: read, progress: { progress.append($0) }))
    #expect(progress == [1.0])   // only the last 8 were read this time
    let resumed = (done.data, done.offsets)
    try FileManager.default.removeItem(at: BodyIndex.url(for: f, .images))
    let fresh = try #require(try BodyIndex.build(f, idx.messages, kind: .images, recognize: read))
    #expect(fresh.data == resumed.0 && fresh.offsets == resumed.1)   // same as reading all 40 in one go
    #expect(!fresh.matches("word").isEmpty)
}

/// Vision failing is not "no words": nothing is saved for those photos and the next build reads them. A single photo
/// Vision can't take doesn't stop the others.
@Test func aVisionErrorIsNotSavedAsNoText() throws {
    struct Broken: Error {}
    let photo = { (w: Int) in ImageTextTests.raw([("p.png", "image/png", ImageTextTests.png(ImageTextTests.picture("X", w: w, h: 300)))]) + "\r\n" }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("vision-\(UUID().uuidString).mbox")
    try Data((photo(400) + photo(500)).utf8).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let f = try MboxFile(url: url)
    let (idx, _) = try IndexStore.loadOrBuild(f)
    defer { IndexStore.delete(of: [url]) }
    #expect(throws: Broken.self) { try BodyIndex.build(f, idx.messages, kind: .images, recognize: { _ in throw Broken() }) }
    #expect(BodyIndex.load(for: f, expectedCount: 2, kind: .images) == nil)

    let done = try #require(try BodyIndex.build(f, idx.messages, kind: .images, recognize: { image in
        if image.width == 400 { throw Broken() }   // only this one
        return image.width == 500 ? "harbour" : nil
    }))
    #expect(done.matches("harbour") == [1])
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}
