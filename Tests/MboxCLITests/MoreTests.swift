import Foundation
import Testing
@testable import MboxCLI
import MboxCore

// S-142: what the app learned after M8, for agents.

@Test func filesListsTheGalleryByKindOncePerFile() throws {
    let all = mbox("files", "--limit", "0", box: "gallery.mbox")
    #expect(all.code == 0)
    #expect(all.out.hasPrefix("# 13 files"))   // the files inside holiday.zip (S-152) stay out: `n` names the zip
    #expect(all.out.contains("photo\tcity.png"))
    let docs = mbox("files", "--kind", "document", "--limit", "0", box: "gallery.mbox").out
    #expect(docs.contains("Invoice 1042.pdf") && !docs.contains("city.png") && !docs.contains("Menu.pdf"))
    #expect(mbox("files", "--kind", "song", box: "gallery.mbox").code == 2)
    let j = try json(mbox("files", "--kind", "photo", "--limit", "1", "--json", box: "gallery.mbox"))
    #expect((j["rows"] as? [[String: Any]])?.first?["kind"] as? String == "photo")
}

@Test func trustReadsTheVerdictAndTheRoute() throws {
    let r = mbox("trust", "0")
    #expect(r.out.hasPrefix("# 0 verified: signed by example.com"))
    #expect(r.out.contains("checks: SPF pass, DKIM pass, DMARC pass"))
    let j = try json(mbox("trust", "0", "--json"))
    #expect(j["verdict"] as? String == "verified")
    #expect((j["route"] as? [[String: Any]])?.count == 2)
}

@Test func indexesListAndDeleteOnlyWithYes() {
    #expect(mbox("indexes").out.hasPrefix("# "))
    #expect(mbox("indexes", "rm", "/nowhere/missing.mbox").code == 3)   // not found
}

@Test func takeoutArchivesOpenLikeTheirMailbox() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mbox-zip-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.copyItem(at: fixtures.appendingPathComponent("sample.mbox"), to: dir.appendingPathComponent("All mail.mbox"))
    let zip = Process()
    zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    zip.currentDirectoryURL = dir
    zip.arguments = ["-q", "takeout.zip", "All mail.mbox"]
    try zip.run(); zip.waitUntilExit()
    let archive = dir.appendingPathComponent("takeout.zip")
    defer { if let f = Archive.unpacked(archive) { IndexStore.delete(path: f.path); try? FileManager.default.removeItem(at: f) } }
    let r = CLI.run(["--box", archive.path, "count"], env: [:], prefs: MemoryPrefs(), openURL: { _ in })
    #expect(r.code == 0)
    #expect(r.out == mbox("count").out)

    // Its index goes with the unpacked mailbox: the size counts both, and the words say so.
    let file = try #require(Archive.unpacked(archive)).appendingPathComponent("All mail.mbox").resolvingSymlinksInPath()
    let bytes = Int64(try #require(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize))
    #expect(try #require(IndexStore.stored().first { $0.path == file.path }).bytes > bytes)
    #expect(IndexStore.size(of: [file]) > bytes)
    #expect(mbox("indexes", "rm", file.path).out.contains("and that mailbox, unpacked from an archive"))
    #expect(FileManager.default.fileExists(atPath: file.path))   // only with --yes
    #expect(mbox("indexes", "rm", file.path, "--yes").out.hasSuffix("the archive is untouched"))
    #expect(!FileManager.default.fileExists(atPath: file.path) && FileManager.default.fileExists(atPath: archive.path))
}
