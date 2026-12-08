import Foundation
import Testing
@testable import MboxCore

/// The attachments gallery (S-100) and saving from it (S-101), on Tests/Fixtures/gallery.mbox.
struct GalleryTests {
    let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/gallery.mbox").standardizedFileURL

    func items() throws -> (MboxFile, [MessageMeta], [GalleryItem]) {
        let f = try MboxFile(url: fixture)
        let metas = MboxScanner.scan(f.data)
        return (f, metas, try #require(try Gallery.build(f, metas)))
    }

    @Test func listsFilesSkipsLogosAndShowsEachFileOnce() throws {
        let (f, metas, all) = try items()
        #expect(all.count == 12)   // 13 attachments, the 64 px logo left out
        #expect(!all.contains { $0.name == "logo.png" })
        let unique = Gallery.unique(all.sorted { (metas[$0.message].date ?? .distantPast) > (metas[$1.message].date ?? .distantPast) })
        #expect(unique.count == 11)   // beach.png was sent twice
        #expect(unique.first { $0.name == "beach.png" }?.message == 3)   // the newer copy stays
        #expect(all.filter { $0.kind == .photo }.count == 7)
        #expect(Set(all.filter { $0.kind == .document }.map(\.name)) == ["Quote kitchen.pdf", "budget.xlsx", "notes.txt", "Invoice 1042.pdf"])
        #expect(all.filter { $0.kind == .other }.map(\.name) == ["archive.zip"])
        #expect(Dictionary(uniqueKeysWithValues: all.filter { $0.kind == .document }.map { ($0.name, $0.documentType) })
                == ["Quote kitchen.pdf": .pdf, "budget.xlsx": .spreadsheet, "notes.txt": .plainText, "Invoice 1042.pdf": .pdf])
        #expect(all.filter { $0.kind != .document }.allSatisfy { $0.documentType == nil })
        #expect(Gallery.load(for: f, expectedCount: metas.count) == all)   // saved beside the index
        IndexStore.delete(of: [fixture])
    }

    @Test func documentTypesComeFromTheFileName() {   // S-149
        func type(_ name: String) -> GalleryItem.DocumentType? {
            GalleryItem(message: 0, part: 0, name: name, kind: Gallery.kind(name: name, type: ""), size: 0, hash: 0).documentType
        }
        #expect(type("Contract.DOCX") == .text)
        #expect(type("letter.pages") == .text)
        #expect(type("Q3.numbers") == .spreadsheet)
        #expect(type("talk.key") == .presentation)
        #expect(type("slides.odp") == .presentation)
        #expect(type("beach.jpg") == nil)
        #expect(GalleryItem(message: 0, part: 0, name: "readme", kind: Gallery.kind(name: "readme", type: "text/plain"), size: 0, hash: 0).documentType == .plainText)
    }

    @Test func savesFilesDatedLikeTheirEmail() throws {
        let (f, metas, all) = try items()
        defer { IndexStore.delete(of: [fixture]) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gallery-save-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let beaches = all.filter { $0.name == "beach.png" }
        var seen = 0
        let urls = try Gallery.save(beaches + all.filter { $0.name == "city.png" }, from: f, metas: metas, to: dir, progress: { seen = $0 })
        #expect(Set(urls.map(\.lastPathComponent)) == ["beach.png", "beach (2).png", "city.png"])
        #expect(seen == 3)
        let city = try #require(urls.first { $0.lastPathComponent == "city.png" })
        let date = try FileManager.default.attributesOfItem(atPath: city.path)[.modificationDate] as? Date
        #expect(date == metas[7].date)
        #expect(try Data(contentsOf: urls[0]).starts(with: [0x89, 0x50, 0x4E, 0x47]))   // a real PNG
    }
}
