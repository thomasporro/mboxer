import Foundation
import Testing
@testable import MboxCore

// S-071: export messages as one mailbox file.

private func tempDir() throws -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

private func source(_ dir: URL) throws -> (MboxFile, [MessageMeta]) {
    let text = """
    From a@x Mon Nov 02 10:00:00 2026
    From: Anna <a@x>
    Subject: One
    X-Gmail-Labels: Inbox,Work

    Hello
    >From the top, a quoted From line.

    From b@x Tue Nov 03 10:00:00 2026
    From: Bob <b@x>
    Subject: Two
    X-Gmail-Labels: Starred

    Second

    From c@x Wed Nov 04 10:00:00 2026
    From: Cara <c@x>
    Subject: Three

    Third
    """
    let url = dir.appendingPathComponent("src.mbox")
    try Data(text.utf8).write(to: url)
    let f = try MboxFile(url: url)
    return (f, MboxScanner.scan(f.data))
}

@Test func exportedMailboxReopensWithSameMessages() throws {
    let dir = try tempDir()
    let (f, metas) = try source(dir)
    let out = dir.appendingPathComponent("out.mbox")
    var seen = 0
    #expect(try Exporter.writeMbox(f, [metas[0], metas[2]], to: out, progress: { seen = $0 }))
    #expect(seen == 2)
    let g = try MboxFile(url: out)
    let back = MboxScanner.scan(g.data)
    #expect(back.map(\.subject) == ["One", "Three"])
    #expect(back.map(\.labels) == [metas[0].labels, metas[2].labels])
    #expect(String(decoding: g.data, as: UTF8.self).contains("\n>From the top"))     // stored escape kept
    #expect(ParsedMessage(data: g.rawMessage(back[0])).plainText?.contains("\nFrom the top") == true)
}

@Test func exportNeverOverwritesAndCancelLeavesNothing() throws {
    let dir = try tempDir()
    let (f, metas) = try source(dir)
    let out = dir.appendingPathComponent("out.mbox")
    try Data("keep".utf8).write(to: out)
    #expect(throws: CocoaError.self) { try Exporter.writeMbox(f, metas, to: out) }
    #expect(try String(contentsOf: out, encoding: .utf8) == "keep")
    let other = dir.appendingPathComponent("cancelled.mbox")
    #expect(try Exporter.writeMbox(f, metas, to: other, cancelled: { true }) == false)
    #expect(!FileManager.default.fileExists(atPath: other.path))
}

/// Replace in the save panel: the old file goes only when the new one is complete, and never the mailbox being read.
@Test func replacingExportKeepsTheOldFileUntilTheNewOneIsDone() throws {
    let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    let (f, metas) = try source(dir)
    let out = dir.appendingPathComponent("out.mbox")
    func text(_ u: URL) throws -> String { try String(contentsOf: u, encoding: .utf8) }
    try Data("keep".utf8).write(to: out)

    #expect(try Exporter.replacing(out, sources: [f.url]) { try Exporter.writeMbox(f, metas, to: $0, cancelled: { true }) } == false)
    #expect(try text(out) == "keep")
    #expect(throws: CocoaError.self) {   // the disk fills up halfway
        try Exporter.replacing(out, sources: [f.url]) { try Data("half".utf8).write(to: $0); throw CocoaError(.fileWriteOutOfSpace) }
    }
    #expect(try text(out) == "keep")
    #expect(try Exporter.replacing(out, sources: [f.url]) { try Exporter.writeMbox(f, [metas[1]], to: $0) })
    #expect(MboxScanner.scan(try MboxFile(url: out).data).map(\.subject) == ["Two"])
    let new = dir.appendingPathComponent("new.mbox")   // nothing there yet
    #expect(try Exporter.replacing(new, sources: [f.url]) { try Exporter.writeMbox(f, metas, to: $0) })
    #expect(MboxScanner.scan(try MboxFile(url: new).data).count == 3)

    let alias = dir.appendingPathComponent("alias.mbox")   // a link to an earlier export
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: new)
    #expect(try Exporter.replacing(alias, sources: [f.url]) { try Exporter.writeMbox(f, [metas[0]], to: $0) })
    #expect(MboxScanner.scan(try MboxFile(url: new).data).map(\.subject) == ["One"])

    // the open mailbox itself, by its path, by a link to it, or as the folder that holds it
    let before = try text(f.url)
    let link = dir.appendingPathComponent("link.mbox")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: f.url)
    for target in [f.url, link, dir] {
        #expect(throws: Exporter.ReplacesOpenMailbox.self) { try Exporter.replacing(target, sources: [f.url]) { _ in Issue.record("wrote"); return true } }
    }
    #expect(try text(f.url) == before)
}

// S-072: export the message list as a spreadsheet.

@Test func spreadsheetQuotesFieldsAndStartsWithBOM() throws {
    let dir = try tempDir()
    let (_, metas) = try source(dir)
    var m = metas[0]
    m.subject = "Hi, \"you\"\nthere"
    m.date = Date(timeIntervalSince1970: 0)
    m.attachments = ["a.pdf", "b.txt"]
    let text = String(decoding: Exporter.csv([m, metas[1]]), as: UTF8.self)
    #expect(text.hasPrefix("\u{FEFF}Date,From,To,Subject,Labels,Attachments,Size\r\n"))
    #expect(text.contains("1970-01-01T00:00:00Z,Anna <a@x>,,\"Hi, \"\"you\"\"\nthere\",Inbox; Work,a.pdf; b.txt,\(m.length)\r\n"))
    #expect(text.components(separatedBy: "\r\n").count == 4)   // header, two rows, trailing empty
}
