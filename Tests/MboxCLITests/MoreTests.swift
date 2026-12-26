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

@Test func indexesListAndDeleteOnlyWithYes() throws {
    #expect(mbox("indexes", "rm", "/nowhere/missing.mbox").code == 3)   // not found
    let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("mbox-rm-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    // Its own bytes: an index is shared by identical mailboxes, and other tests read the fixture's.
    let box = dir.appendingPathComponent("mine.mbox")
    try Data("From a@x Tue Sep 01 14:59:05 +0000 2026\nFrom: a@x\nSubject: \(UUID().uuidString)\n\nhi\n".utf8).write(to: box)
    defer { IndexStore.delete(path: box.path) }
    func listed() -> Bool { mbox("indexes").out.contains(box.path) }
    #expect(CLI.run(["--box", box.path, "count"], env: [:], prefs: MemoryPrefs(), openURL: { _ in }).code == 0)
    #expect(listed())
    #expect(mbox("indexes", "rm", box.path).out.hasPrefix("would delete "))
    #expect(listed())
    #expect(mbox("indexes", "rm", box.path, "--yes").out.hasPrefix("deleted "))
    #expect(!listed())
    #expect(FileManager.default.fileExists(atPath: box.path))   // the mailbox stays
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
    #expect(mbox("indexes", "rm", file.path).out.contains(" and that copy of the mail"))
    #expect(FileManager.default.fileExists(atPath: file.path))   // only with --yes
    #expect(mbox("indexes", "rm", file.path, "--yes").out.hasSuffix("the original archive or Maildir is untouched"))
    #expect(!FileManager.default.fileExists(atPath: file.path) && FileManager.default.fileExists(atPath: archive.path))

    // Mailboxes of one archive go together: said before, and none left behind half deleted.
    try FileManager.default.copyItem(at: fixtures.appendingPathComponent("inside.mbox"), to: dir.appendingPathComponent("Sent.mbox"))
    let more = Process()
    more.executableURL = zip.executableURL
    more.currentDirectoryURL = dir
    more.arguments = ["-q", "takeout.zip", "Sent.mbox"]
    try more.run(); more.waitUntilExit()
    let folder = try Archive.unpack(archive)
    let both = ["All mail.mbox", "Sent.mbox"].map { folder.appendingPathComponent($0).resolvingSymlinksInPath().path }
    for p in both { #expect(CLI.run(["--box", p, "count"], env: [:], prefs: MemoryPrefs(), openURL: { _ in }).code == 0) }
    #expect(mbox("indexes", "rm", both[1]).out.contains("all 2 mailboxes unpacked from its archive"))
    let one = [URL(fileURLWithPath: both[0])]   // the app deletes by what it opened, here one of the two
    #expect(IndexStore.isCopy(one[0]) && IndexStore.size(of: one) == IndexStore.size(of: both.map { URL(fileURLWithPath: $0) }))
    IndexStore.delete(of: one)
    #expect(IndexStore.stored().allSatisfy { !both.contains($0.path) })
    _ = try Archive.unpack(archive)
    for p in both { #expect(CLI.run(["--box", p, "count"], env: [:], prefs: MemoryPrefs(), openURL: { _ in }).code == 0) }
    #expect(mbox("indexes", "rm", both[1], "--yes").code == 0)
    #expect(!FileManager.default.fileExists(atPath: folder.path))
    #expect(IndexStore.stored().allSatisfy { !both.contains($0.path) })
}
