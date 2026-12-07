import Foundation
import Testing
@testable import MboxCore

/// Takeout archives made with the system's own zip, tar and gzip, unpacked and compared byte for byte (S-098).
struct ArchiveTests {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("archive-tests-\(UUID().uuidString)")
    let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/sample.mbox").standardizedFileURL
    let plain = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/plain.mbox").standardizedFileURL

    /// A Takeout-shaped tree: Takeout/Mail/All mail.mbox and Takeout/Mail/Sent.mbox, plus a file that isn't mail.
    func takeout() throws -> URL {
        let mail = tmp.appendingPathComponent("src/Takeout/Mail")
        try FileManager.default.createDirectory(at: mail, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sample, to: mail.appendingPathComponent("All mail.mbox"))
        try FileManager.default.copyItem(at: plain, to: mail.appendingPathComponent("Sent.mbox"))
        try Data("not mail".utf8).write(to: tmp.appendingPathComponent("src/Takeout/archive_browser.html"))
        return tmp.appendingPathComponent("src")
    }

    func run(_ tool: String, _ args: [String], in dir: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.currentDirectoryURL = dir
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
    }

    func expectTakeout(_ folder: URL) throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(names == ["All mail.mbox", "Sent.mbox"])
        #expect(try Data(contentsOf: folder.appendingPathComponent("All mail.mbox")) == Data(contentsOf: sample))
        #expect(try Data(contentsOf: folder.appendingPathComponent("Sent.mbox")) == Data(contentsOf: plain))
        #expect(MailboxSource.mailboxes(in: folder).count == 2)   // opens like a folder of mailboxes
    }

    @Test func zipDeflatedStoredAndZip64() throws {
        defer { try? FileManager.default.removeItem(at: tmp) }
        let src = try takeout()
        for (name, flags) in [("deflated.zip", ["-r"]), ("stored.zip", ["-r", "-0"]), ("zip64.zip", ["-r", "-fz"])] {
            try run("/usr/bin/zip", flags + ["-q", tmp.appendingPathComponent(name).path, "Takeout"], in: src)
            let cache = tmp.appendingPathComponent("cache-" + name)
            var last = 0.0
            let folder = try Archive.unpack(tmp.appendingPathComponent(name), in: cache, progress: { last = $0 })
            try expectTakeout(folder)
            #expect(last > 0.99)
            #expect(Archive.unpacked(tmp.appendingPathComponent(name), in: cache) == folder)   // second open: no unpacking
        }
    }

    @Test func tgzAndGz() throws {
        defer { try? FileManager.default.removeItem(at: tmp) }
        let src = try takeout()
        let tgz = tmp.appendingPathComponent("takeout-001.tgz")
        try run("/usr/bin/tar", ["czf", tgz.path, "Takeout"], in: src)
        try expectTakeout(try Archive.unpack(tgz, in: tmp.appendingPathComponent("c1")))

        let gz = tmp.appendingPathComponent("Inbox.mbox.gz")
        try FileManager.default.copyItem(at: sample, to: tmp.appendingPathComponent("Inbox.mbox"))
        try run("/usr/bin/gzip", ["-k", "Inbox.mbox"], in: tmp)
        let folder = try Archive.unpack(gz, in: tmp.appendingPathComponent("c2"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Inbox.mbox"])
        #expect(try Data(contentsOf: folder.appendingPathComponent("Inbox.mbox")) == Data(contentsOf: sample))
    }

    @Test func longTarNamesUseTheMailboxName() throws {
        defer { try? FileManager.default.removeItem(at: tmp) }
        let deep = tmp.appendingPathComponent("src/Takeout/" + String(repeating: "a", count: 120) + "/Mail")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sample, to: deep.appendingPathComponent("Inbox.mbox"))
        let tgz = tmp.appendingPathComponent("long.tgz")
        try run("/usr/bin/tar", ["czf", tgz.path, "Takeout"], in: tmp.appendingPathComponent("src"))
        let folder = try Archive.unpack(tgz, in: tmp.appendingPathComponent("c"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Inbox.mbox"])
    }

    @Test func damagedEmptyAndCancelledLeaveNothing() throws {
        defer { try? FileManager.default.removeItem(at: tmp) }
        let src = try takeout()
        let zip = tmp.appendingPathComponent("t.zip")
        try run("/usr/bin/zip", ["-r", "-q", zip.path, "Takeout"], in: src)
        let cache = tmp.appendingPathComponent("cache")

        let cut = tmp.appendingPathComponent("cut.zip")   // a download that stopped halfway
        let whole = try Data(contentsOf: zip)
        try whole.prefix(whole.count / 2).write(to: cut)
        #expect(throws: Archive.Failure.self) { try Archive.unpack(cut, in: cache) }

        let noMail = tmp.appendingPathComponent("drive.zip")
        try run("/usr/bin/zip", ["-q", noMail.path, "Takeout/archive_browser.html"], in: src)
        #expect(throws: Archive.Failure.self) { try Archive.unpack(noMail, in: cache) }

        #expect(throws: CancellationError.self) { try Archive.unpack(zip, in: cache, isCancelled: { true }) }
        #expect(Archive.unpacked(zip, in: cache) == nil)
        #expect((try? FileManager.default.contentsOfDirectory(atPath: Archive.root(cache).path)) ?? [] == [])
    }

    @Test func archivesAreRecognisedByName() {
        #expect(Archive.isArchive(URL(fileURLWithPath: "/x/takeout-20261207-001.zip")))
        #expect(Archive.isArchive(URL(fileURLWithPath: "/x/takeout.tar.gz")))
        #expect(Archive.isArchive(URL(fileURLWithPath: "/x/Inbox.mbox.gz")))
        #expect(!Archive.isArchive(URL(fileURLWithPath: "/x/Inbox.mbox")))
        #expect(Archive.displayName(URL(fileURLWithPath: "/x/takeout-001.tar.gz")) == "takeout-001")
        #expect(Archive.mailboxName("Takeout/Mail/Inbox.mbox") == "Inbox")
        #expect(Archive.mailboxName("Export/Work.mbox/mbox") == "Work")
        #expect(Archive.mailboxName("Takeout/Drive/notes.txt") == nil)
    }
}
