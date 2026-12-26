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

// S-153: a Maildir opens through a copy in the cache.
private let maildir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/Maildir").standardizedFileURL

@Test func maildirOpensWithItsFlagsAndSubfolders() throws {
    let cache = try tempDir(); defer { try? FileManager.default.removeItem(at: cache) }
    #expect(Maildir.isMaildir(maildir) && !Maildir.isMaildir(maildir.appendingPathComponent("cur")))
    #expect(MailboxSource.mailboxes(in: maildir).map(MailboxSource.name) == ["Maildir", "Sent"])
    #expect(Maildir.name(URL(fileURLWithPath: "/x/.Archive.2024")) == "Archive/2024")

    let copy = try Maildir.mbox(for: maildir, in: cache)
    let f = try MboxFile(url: copy)
    let m = MboxScanner.scan(f.data)
    #expect(m.map(\.subject) == ["Welcome", "Train tickets", "Old newsletter", "Dinner Friday?"])   // tmp left out
    #expect(m.map(\.labels) == [[], ["Starred"], ["Deleted"], ["Unread"]])
    let tickets = ParsedMessage(data: f.rawMessage(m[1]), forDisplay: false)
    #expect(tickets.plainText?.contains("\nFrom the station") == true)   // quoted in the copy, so it didn't split the email
    #expect(MailboxSource.detect(opened: maildir, file: copy, head: f.data.prefix(MailboxSource.headBytes)) == .maildir)

    // Unchanged: the same copy. A new email: copied again.
    let stamp = try FileManager.default.attributesOfItem(atPath: copy.path)[.modificationDate] as? Date
    #expect(try Maildir.mbox(for: maildir, in: cache) == copy)
    #expect(try FileManager.default.attributesOfItem(atPath: copy.path)[.modificationDate] as? Date == stamp)
    let extra = maildir.appendingPathComponent("new/1793000009.M9P1.host")
    try Data("Subject: Late\n\nhi\n".utf8).write(to: extra)
    defer { try? FileManager.default.removeItem(at: extra) }
    #expect(MboxScanner.scan(try MboxFile(url: try Maildir.mbox(for: maildir, in: cache)).data).count == 5)
}

/// Copies are full copies of the mail: made only for the Maildir that opens, and gone with its index.
@Test func maildirCopiesOnlyWhatOpensAndIsDeleted() throws {
    let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let fm = FileManager.default, cache = d.appendingPathComponent("cache"), top = d.appendingPathComponent("Mail")
    let boxes = ["", ".Sent", ".Old"].map { $0.isEmpty ? top : top.appendingPathComponent($0) }
    for b in boxes {
        try fm.createDirectory(at: b.appendingPathComponent("cur"), withIntermediateDirectories: true)
        try Data("Subject: \(b.lastPathComponent)\n\nhi\n".utf8).write(to: b.appendingPathComponent("cur/1.M1.host:2,S"))
    }
    func copies() -> [String] { ((try? fm.contentsOfDirectory(atPath: Maildir.root(cache).path)) ?? []).filter { $0.hasSuffix(".mbox") }.sorted() }

    #expect(boxes.allSatisfy { IndexStore.cachedCount(of: $0, in: cache) == nil })
    #expect(IndexStore.size(of: boxes, in: cache) == 0)
    #expect(copies().isEmpty)   // counting and sizing copied nothing

    let copy = try Maildir.mbox(for: top, in: cache)
    func index(_ copy: URL) throws {   // as `loadOrBuild` saves it, in this cache
        let f = try MboxFile(url: copy), st = try IndexStore.stamp(f), base = IndexStore.baseURL(st, in: cache)
        IndexStore.record(copy.resolvingSymlinksInPath().path, base: base.lastPathComponent, in: cache)
        try IndexStore.encode(MboxScanner.scan(f.data), st).write(to: base.appendingPathExtension("index"))
    }
    try index(copy)
    #expect(copies() == [copy.lastPathComponent])
    #expect(boxes.map { IndexStore.cachedCount(of: $0, in: cache) } == [1, nil, nil])
    #expect(copies().count == 1)

    IndexStore.delete(of: boxes, in: cache)
    #expect(try fm.contentsOfDirectory(atPath: Maildir.root(cache).path).isEmpty)
    #expect(fm.fileExists(atPath: top.appendingPathComponent("cur/1.M1.host:2,S").path))   // the Maildir itself stays

    let again = try Maildir.mbox(for: top, in: cache)
    try index(again)
    IndexStore.delete(path: try #require(IndexStore.stored(in: cache).first).path, in: cache)   // Settings and `mbox indexes rm` know the copy's path
    #expect(copies().isEmpty)

    try index(try Maildir.mbox(for: top, in: cache))   // the Maildir moved away: its copy and index still go
    try fm.moveItem(at: top, to: d.appendingPathComponent("Moved"))
    IndexStore.delete(of: [top], in: cache)
    #expect(copies().isEmpty && IndexStore.stored(in: cache).isEmpty)
    try fm.moveItem(at: d.appendingPathComponent("Moved"), to: top)

    // unused for 91 days goes; used since then stays, though the copy itself is old
    let day: TimeInterval = 86_400, now = Date()
    let old = try Maildir.mbox(for: boxes[1], in: cache), used = try Maildir.mbox(for: boxes[2], in: cache)
    for u in [old, used, old.appendingPathExtension("list"), used.appendingPathExtension("list")] {
        try fm.setAttributes([.modificationDate: now - 91 * day], ofItemAtPath: u.path)
    }
    #expect(try Maildir.mbox(for: boxes[2], in: cache) == used)
    #expect(IndexStore.prune(now: now, in: cache) == 1)
    #expect(copies() == [used.lastPathComponent])
}

@Test func maildirSeparatorWithoutColon() {
    let r = String(decoding: Maildir.record(Data("Subject: a\n\nb".utf8), name: "1.M1.host!2,FS", new: false, date: Date(timeIntervalSince1970: 0)), as: UTF8.self)
    #expect(r.hasPrefix("From MAILER-DAEMON Thu Jan 01 00:00:00 1970\nStatus: RO\nX-Status: F\nSubject: a\n\nb\n\n"))
}
