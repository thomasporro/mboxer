import Compression
import Foundation
import Testing
@testable import MboxCore

/// The attachments gallery (S-100) and saving from it (S-101), on Tests/Fixtures/gallery.mbox.
@Suite(.serialized) struct GalleryTests {   // they delete the same fixture's index
    let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/gallery.mbox").standardizedFileURL

    func items() throws -> (MboxFile, [MessageMeta], [GalleryItem]) {
        let f = try MboxFile(url: fixture)
        let metas = MboxScanner.scan(f.data)
        return (f, metas, try #require(try Gallery.build(f, metas)))
    }

    @Test func listsFilesSkipsLogosAndShowsEachFileOnce() throws {
        let (f, metas, all) = try items()
        #expect(all.count == 16)   // 15 attachments, the 64 px logo left out, and 2 files inside holiday.zip
        #expect(!all.contains { $0.name == "logo.png" })
        let unique = Gallery.unique(all.sorted { (metas[$0.message].date ?? .distantPast) > (metas[$1.message].date ?? .distantPast) })
        #expect(unique.count == 15)   // beach.png was sent twice
        #expect(unique.first { $0.name == "beach.png" }?.message == 3)   // the newer copy stays
        #expect(all.filter { $0.kind == .photo }.count == 8)
        #expect(Set(all.filter { $0.kind == .document }.map(\.name)) == ["Quote kitchen.pdf", "budget.xlsx", "notes.txt", "Invoice 1042.pdf", "Menu.pdf"])
        #expect(all.filter { $0.kind == .other }.map(\.name) == ["archive.zip", "holiday.zip", "locked.zip"])
        #expect(Dictionary(uniqueKeysWithValues: all.filter { $0.kind == .document }.map { ($0.name, $0.documentType) })
                == ["Quote kitchen.pdf": .pdf, "budget.xlsx": .spreadsheet, "notes.txt": .plainText, "Invoice 1042.pdf": .pdf, "Menu.pdf": .pdf])
        #expect(all.filter { $0.kind != .document }.allSatisfy { $0.documentType == nil })
        #expect(Gallery.load(for: f, expectedCount: metas.count) == all)   // saved beside the index
        IndexStore.delete(of: [fixture])
    }

    @Test func showsThePhotosAndDocumentsInsideAZip() throws {   // S-152
        let (f, metas, all) = try items()
        defer { IndexStore.delete(of: [fixture]) }
        let inZip = all.filter { $0.zip != nil }
        // a folder, __MACOSX, .DS_Store, a 48 px icon, a nested zip and a .md stay inside; locked.zip is encrypted
        #expect(Set(inZip.map(\.name)) == ["harbour.png", "Menu.pdf"])
        #expect(inZip.allSatisfy { $0.zip == "holiday.zip" && $0.message == 8 })
        let zipItem = try #require(all.first { $0.name == "holiday.zip" })
        #expect(zipItem.entry == nil && inZip.allSatisfy { $0.part == zipItem.part })
        #expect(Set(all.map(\.id)).count == all.count)   // the zip and its files each have their own id

        let parts = ParsedMessage(data: f.rawMessage(metas[8]), forDisplay: false).allAttachments
        let harbour = try #require(inZip.first { $0.name == "harbour.png" })
        let png = try #require(Gallery.data(harbour, in: parts))   // deflated
        #expect(png.starts(with: [0x89, 0x50, 0x4E, 0x47]) && png.count == harbour.size)
        #expect(try #require(Gallery.data(inZip.first { $0.name == "Menu.pdf" }!, in: parts)).starts(with: Array("%PDF".utf8)))   // stored

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gallery-zip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let urls = try Gallery.save(inZip, from: f, metas: metas, to: dir)
        #expect(Set(urls.map(\.lastPathComponent)) == ["harbour.png", "Menu.pdf"])   // the files, not the zip
    }

    @Test func aZipBombIsCutOff() throws {
        var zip = Data([0x50, 0x4B, 3, 4]) + Data(count: 26)   // a local header with no name, then the deflated bytes
        let deflate = try OutputFilter(.compress, using: .zlib) { if let d = $0 { zip.append(d) } }
        let zeros = Data(count: 1 << 20)
        for _ in 0 ... Archive.zipEntryLimit >> 20 { try deflate.write(zeros) }   // 1 MB over the limit
        try deflate.finalize()
        #expect(zip.count < 2 << 20)
        // The first says it is too big, so nothing is read; the second lies, so only counting the bytes that come out stops it.
        for (size, compressed) in [(Archive.zipEntryLimit + 1, 0), (10, zip.count - 30)] {
            let e = Archive.ZipEntry(name: "big.bin", method: 8, compressed: compressed, size: size, offset: 0)
            let error = #expect(throws: Archive.Failure.self) { try Archive.zipData(zip, e) }
            #expect(error?.message.contains("too big") == true)
        }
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
