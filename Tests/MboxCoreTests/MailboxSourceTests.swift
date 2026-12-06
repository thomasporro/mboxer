import Foundation
import Testing
@testable import MboxCore

private func tempDir() throws -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("src-\(UUID())", isDirectory: true)
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

@Test func gmailHeadersMeanGmail() throws {
    let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let f = d.appendingPathComponent("All mail.mbox")
    let head = Data("From 1@xxx Tue Sep 01 14:59:05 +0000 2026\nX-GM-THRID: 1001\nX-Gmail-Labels: Inbox\nSubject: a\n\nbody\n".utf8)
    #expect(MailboxSource.detect(opened: f, file: f, head: head) == .gmail)
    let labelsOnly = Data("From 1@xxx Tue Sep 01 14:59:05 +0000 2026\nx-gmail-labels: Inbox\n\nbody\n".utf8)
    #expect(MailboxSource.detect(opened: f, file: f, head: labelsOnly) == .gmail)
}

@Test func thunderbirdFromHeadersOrMsfFile() throws {
    let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let inbox = d.appendingPathComponent("Inbox")
    let head = Data("From - Mon Jan  1 00:00:00 2024\nX-Mozilla-Status: 0001\nX-Mozilla-Status2: 00000000\nFrom: A <a@b>\n\nhi\n".utf8)
    #expect(MailboxSource.detect(opened: inbox, file: inbox, head: head) == .thunderbird)
    let bare = Data("From - Mon Jan  1 00:00:00 2024\nFrom: A <a@b>\n\nhi\n".utf8)
    #expect(MailboxSource.detect(opened: inbox, file: inbox, head: bare) == .other)
    try Data().write(to: d.appendingPathComponent("Inbox.msf"))
    #expect(MailboxSource.detect(opened: inbox, file: inbox, head: bare) == .thunderbird)
}

@Test func appleMailFolder() throws {
    let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let folder = d.appendingPathComponent("Archive.mbox", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let inner = folder.appendingPathComponent("mbox")
    let head = Data("From a@b Mon Jan  1 00:00:00 2024\nFrom: A <a@b>\n\nhi\n".utf8)
    #expect(MailboxSource.detect(opened: folder, file: inner, head: head) == .appleMail)
    #expect(MailboxSource.detect(opened: inner, file: inner, head: head) == .appleMail)   // the inner file chosen directly
    // Gmail headers win over the folder.
    let gmail = Data("From 1@xxx Tue Sep 01 14:59:05 +0000 2026\nX-GM-THRID: 1\n\nhi\n".utf8)
    #expect(MailboxSource.detect(opened: folder, file: inner, head: gmail) == .gmail)
}

@Test func plainFileIsOther() throws {
    let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let f = d.appendingPathComponent("export.mbox")   // a plain file named .mbox, not an Apple Mail folder
    try Data().write(to: f)
    let head = Data("From a@b Mon Jan  1 00:00:00 2024\nFrom: A <a@b>\nSubject: hi\n\nbody\n".utf8)
    #expect(MailboxSource.detect(opened: f, file: f, head: head) == .other)
    // A body line that looks like a Gmail header is not a header.
    let quoted = Data("From a@b Mon Jan  1 00:00:00 2024\nFrom: A <a@b>\n\nX-GM-THRID: 1\n".utf8)
    #expect(MailboxSource.detect(opened: f, file: f, head: quoted) == .other)
    #expect(MailboxSource.other.subtitle == "From another mail app")
}

@Test func detectionReadsOnlyTheHead() throws {
    let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let f = d.appendingPathComponent("big.mbox")
    var head = Data("From a@b Mon Jan  1 00:00:00 2024\nFrom: A <a@b>\n\n".utf8)
    head.append(Data(repeating: 120, count: MailboxSource.headBytes))
    head.append(Data("\n\nFrom c@d Mon Jan  1 00:00:00 2024\nX-GM-THRID: 1\n\nhi\n".utf8))   // a message past the first 64 KB
    #expect(MailboxSource.detect(opened: f, file: f, head: head) == .other)
    #expect(MailboxSource.headerNames(head).contains("x-gm-thrid"))   // it would count if it were read
}

@Test func resolveAppleMailFolderAndFiles() throws {
    let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let folder = d.appendingPathComponent("Archive.mbox", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let inner = folder.appendingPathComponent("mbox")
    try Data("From a@b Mon Jan  1 00:00:00 2024\nSubject: x\n\nhi\n".utf8).write(to: inner)
    let r = try MailboxSource.resolve(folder)
    #expect(r.file.path == inner.path && r.name == "Archive")
    let i = try MailboxSource.resolve(inner)                    // the inner file chosen directly
    #expect(i.file.path == inner.path && i.name == "Archive")
    let tb = d.appendingPathComponent("Inbox")
    try Data().write(to: tb)
    #expect(try MailboxSource.resolve(tb).name == "Inbox")      // Thunderbird file without extension
    let takeout = d.appendingPathComponent("All mail.mbox")
    try Data().write(to: takeout)
    #expect(try MailboxSource.resolve(takeout).name == "All mail")
}

@Test func folderWithoutMboxIsNotAMailbox() throws {
    let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let photos = d.appendingPathComponent("Photos", isDirectory: true)
    try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
    #expect(throws: MailboxSource.NotAMailbox.self) { try MailboxSource.resolve(photos) }
    do { _ = try MailboxSource.resolve(photos) } catch {
        #expect(error.localizedDescription.hasPrefix("“Photos” isn't a mailbox. Choose an .mbox file"))
    }
}

@Test func folderOfMailboxesListsEachOne() throws {
    let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let fm = FileManager.default
    let mbox = Data("From a@b Mon Jan  1 00:00:00 2024\nSubject: x\n\nhi\n".utf8)
    try mbox.write(to: d.appendingPathComponent("b.mbox"))
    try mbox.write(to: d.appendingPathComponent("Inbox"))                       // Thunderbird: no extension
    try Data("not mail".utf8).write(to: d.appendingPathComponent("notes.txt"))   // skipped
    try Data().write(to: d.appendingPathComponent("Inbox.msf"))                  // skipped
    let apple = d.appendingPathComponent("Work.mbox", isDirectory: true)
    try fm.createDirectory(at: apple, withIntermediateDirectories: true)
    try mbox.write(to: apple.appendingPathComponent("mbox"))
    let sub = d.appendingPathComponent("Old", isDirectory: true)
    try fm.createDirectory(at: sub, withIntermediateDirectories: true)
    try mbox.write(to: sub.appendingPathComponent("2010.mbox"))
    let deep = sub.appendingPathComponent("Deeper", isDirectory: true)          // two levels down: not listed
    try fm.createDirectory(at: deep, withIntermediateDirectories: true)
    try mbox.write(to: deep.appendingPathComponent("x.mbox"))

    #expect(MailboxSource.mailboxes(in: d).map(\.lastPathComponent) == ["b.mbox", "Inbox", "2010.mbox", "Work.mbox"])
    #expect(MailboxSource.mailboxes(in: apple) == [apple])                       // an Apple Mail export is one mailbox
    #expect(MailboxSource.mailboxes(in: d.appendingPathComponent("notes.txt")).count == 1)   // a file opens as itself
    #expect(MailboxSource.mailboxes(in: deep.deletingLastPathComponent().appendingPathComponent("empty")).count == 1)
}
