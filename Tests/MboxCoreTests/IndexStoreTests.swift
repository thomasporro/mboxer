import Foundation
import Testing
@testable import MboxCore

@Test func binaryIndexRoundTrip() throws {
    let f = try MboxFile(url: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/sample.mbox"))
    let ms = MboxScanner.scan(f.data)
    let st = try IndexStore.stamp(f)
    let d = IndexStore.encode(ms, st)
    #expect(IndexStore.decode(d, st) == ms)
    #expect(IndexStore.decode(d, .init(size: st.size + 1, mtime: st.mtime, head: st.head)) == nil)   // other mailbox
    #expect(IndexStore.decode(d.dropLast(3), st) == nil)                                             // damaged
    var old = d
    old.replaceSubrange(0 ..< 8, with: withUnsafeBytes(of: UInt64(0x4D42_5649_4458_3032).littleEndian) { Data($0) })
    #expect(IndexStore.decode(old, st) == nil)                                                        // MBVIDX02: rebuilt once
}

@Test func movedMailboxReusesIndex() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mv-\(UUID())")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = dir.appendingPathComponent("a.mbox"), b = dir.appendingPathComponent("renamed.mbox")
    try Data("From 1@x Tue Sep 01 14:59:05 +0000 2026\nSubject: \(UUID())\n\nhi\n".utf8).write(to: a)
    let first = try IndexStore.loadOrBuild(MboxFile(url: a))
    let cache = try IndexStore.baseURL(IndexStore.stamp(MboxFile(url: a))).appendingPathExtension("index")
    defer { try? FileManager.default.removeItem(at: cache) }
    #expect(!first.cached)
    try FileManager.default.moveItem(at: a, to: b)
    let moved = try IndexStore.loadOrBuild(MboxFile(url: b))
    #expect(moved.cached)
    #expect(moved.index.messages == first.index.messages)
    #expect(moved.index.path.hasSuffix("renamed.mbox"))
}

@Test func deletingOneMailboxsIndexKeepsTheOthers() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mv-\(UUID())")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = dir.appendingPathComponent("a.mbox")
    try Data("From 1@x Tue Sep 01 14:59:05 +0000 2026\nSubject: \(UUID())\n\nhi\n".utf8).write(to: a)
    let base = try IndexStore.baseURL(IndexStore.stamp(MboxFile(url: a)), in: dir).lastPathComponent
    for name in [base + ".index", base + ".body", base + ".atts", base + ".body.tmp", "other.index"] {
        try Data(count: 10).write(to: dir.appendingPathComponent(name))
    }
    IndexStore.record(a.path, base: base, in: dir)
    IndexStore.record("/elsewhere.mbox", base: "other", in: dir)
    #expect(IndexStore.size(of: [a], in: dir) == 40)
    IndexStore.delete(of: [a], in: dir)
    let left = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
    #expect(left == ["a.mbox", "other.index", "paths.json"])
    #expect(IndexStore.readManifest(dir) == ["/elsewhere.mbox": "other"])
}

@Test func topSendersByAddress() {
    func m(_ id: Int, _ from: String, _ sender: String) -> MessageMeta {
        MessageMeta(id: id, offset: 0, length: 0, date: nil, from: from, subject: "", labels: [], failed: false, sender: sender)
    }
    let rows = [m(0, "Anna <A@x.it>", "Anna"), m(1, "a@x.it", "a@x.it"), m(2, "Bruno <b@x.it>", "Bruno"), m(3, "c@x.it", "c@x.it")]
    let top = MessageFilter.topSenders(rows, limit: 2)
    #expect(top.map(\.addr) == ["a@x.it", "b@x.it"])
    #expect(top[0].count == 2)
}

@Test func isUnreadableFindsDamagedMessages() {
    let mbox = "From 1@x Tue Sep 01 14:59:05 +0000 2026\nSubject: fine\n\nok\n\nFrom 2@x Tue Sep 01 14:59:05 +0000 2026\n\nno headers at all\n"
    let metas = MboxScanner.scan(Data(mbox.utf8))
    let q = SearchQuery("is:unreadable"), notQ = SearchQuery("-is:unreadable")
    #expect(metas.filter { q.matches(SearchFields($0)) { _ in false } }.map(\.id) == [1])
    #expect(metas.filter { notQ.matches(SearchFields($0)) { _ in false } }.map(\.id) == [0])
    #expect(!SearchQuery("is:unread").matches(SearchFields(metas[1])) { _ in false })   // is:unread is not is:unreadable
}

@Test func remoteImageDetection() {
    #expect(MIME.hasRemoteImages("<img src=\"https://x.it/a.png\">"))
    #expect(MIME.hasRemoteImages("<td background='http://x.it/b.gif'>"))
    #expect(MIME.hasRemoteImages("<div style=\"background:url( 'https://x.it/c.png')\">"))
    #expect(!MIME.hasRemoteImages("<a href=\"https://x.it\">link</a><img src=\"data:image/png;base64,AA\">"))
    #expect(!ParsedMessage(data: Data("Subject: s\n\nsee https://x.it/a.png\n".utf8)).hasRemoteImages)   // plain text
    #expect(ParsedMessage(data: Data("Content-Type: text/html\n\n<img src=https://x.it/a.png>".utf8)).hasRemoteImages)
}

@Test func base64FastAndDamaged() {
    #expect(MIME.base64(Data("aGVs\r\nbG8=\r\n".utf8)) == Data("hello".utf8))   // line-wrapped: native path
    #expect(MIME.base64(Data("aGVsbG8".utf8)) == Data("hello".utf8))            // padding missing: repaired
    #expect(MIME.base64(Data("aGVsbG8=x".utf8)).starts(with: Data("hello".utf8)))  // stray tail
}

@Test func byteSearchMatchesLetterSearch() {
    let e = "e\u{301}"   // é typed as e + combining accent
    let cases = [("Fattura città", "citta"), ("Fattura citta", "città"), ("Fattura CITTÀ", "città"), ("caf\(e)", "café"),
                 ("café", "caf\(e)"), ("Perchè", "perché"), ("Straße", "strasse"), ("Ñandú", "nandu"), ("ﬁle", "file"),
                 ("Ｆａｔｔｕｒａ", "fattura"), ("€ 100", "€"), ("œuvre", "oeuvre"), ("l’ordine", "l'ordine"), ("Ærø", "ærø")]
    for (text, word) in cases {
        let t = MboxSearch.normalize(text), w = MboxSearch.normalize(word)
        #expect(MboxSearch.contains(t, w) == t.contains(w), "\(word) in \(text)")
    }
    #expect(MboxSearch.contains(MboxSearch.normalize("Ciao 👍🏽"), "👍"))   // finds skin-tone variants too
}

@Test func peopleSuggestionsAndNameSearch() throws {
    let f = try MboxFile(url: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/sample.mbox"))
    let ms = MboxScanner.scan(f.data)
    let people = People(ms)
    // from: matches name or address, senders only, most messages first.
    #expect(Set(people.suggest("", role: .sender).prefix(2).map { $0.address }) == ["anna@example.com", "me@example.com"])
    #expect(people.suggest("ross", role: .sender).map { $0.address } == ["anna@example.com"])
    #expect(people.suggest("example.net", role: .sender).map { $0.address } == ["luca@example.net"])
    #expect(people.suggest("sara", role: .sender).isEmpty)                      // Sara only received
    #expect(people.suggest("sara", role: .recipient).map { $0.name } == ["Sara Verdi"])  // Cc counts as recipient
    // @ matches names only.
    #expect(people.suggest("example.net", role: .anyone, byName: true).isEmpty)
    #expect(people.suggest("ross", role: .anyone, byName: true).map { $0.name } == ["Anna Rossi"])

    // Completing the word being typed keeps the rest of the query.
    let anna = try #require(people.all.first { $0.address == "anna@example.com" })
    #expect(PeopleCompletion("fattura -from:an")?.completed(with: anna) == "fattura -from:anna@example.com ")
    #expect(PeopleCompletion("@ros")?.completed(with: anna) == "@\"Anna Rossi\" ")
    #expect(PeopleCompletion("CC:a")?.role == .recipient)
    #expect(PeopleCompletion("from:anna ") == nil)   // after a space: no suggestions
    #expect(PeopleCompletion("fattura") == nil)

    // @name searches names, not addresses.
    let fields = SearchFields.all(ms)
    func count(_ q: String) -> Int { MessageFilter.rows(ms, query: SearchQuery(q), label: "", hits: [:], fields: fields, oneRowPerThread: false).count }
    #expect(count("@\"Anna Rossi\"") == count("@rossi"))
    #expect(count("@rossi") == 3)                     // 2 from Anna, 1 to Anna
    #expect(count("@example") == 0)                   // only in addresses
    #expect(count("@verdi") == 1)
    #expect(count("-@rossi") == ms.count - 3)
}

@Test func pruneDeletesOnlyOldIndexes() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("prune-\(UUID())", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let now = Date()
    func make(_ name: String, daysAgo: Double) throws {
        let u = dir.appendingPathComponent(name)
        try Data([1]).write(to: u)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-daysAgo * 86_400)], ofItemAtPath: u.path)
    }
    try make("aaa.index", daysAgo: 200); try make("aaa.body", daysAgo: 200)   // unused for months: goes
    try make("bbb.index", daysAgo: 200); try make("bbb.body", daysAgo: 1)     // body used yesterday: stays
    try make("ccc.index", daysAgo: 3)
    try make("people.json", daysAgo: 200); try make("people-unreadable-1.json", daysAgo: 200)   // the user's merges: never
    try make("ccc.body.1-2.tmp", daysAgo: 2); try make("ccc.body.1-2.tmp.offsets", daysAgo: 2)   // a killed build: goes
    try make("ccc.atts.3-4.tmp", daysAgo: 0.5)                                                   // may still be running: stays
    try make("ccc.ocr.partial", daysAgo: 2)                                                      // resumes later: stays
    IndexStore.record("/m/a.mbox", base: "aaa", in: dir)
    IndexStore.record("/m/c.mbox", base: "ccc", in: dir)
    #expect(IndexStore.prune(now: now, in: dir) == 1)
    let left = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
    #expect(left == ["bbb.body", "bbb.index", "ccc.atts.3-4.tmp", "ccc.index", "ccc.ocr.partial", "paths.json",
                     "people-unreadable-1.json", "people.json"])
    #expect(IndexStore.readManifest(dir) == ["/m/c.mbox": "ccc"])
}

@Test func changedMailboxDropsItsOldIndex() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("prune-\(UUID())", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    for n in ["old.index", "old.body", "shared.index"] { try Data([1]).write(to: dir.appendingPathComponent(n)) }
    IndexStore.record("/m/a.mbox", base: "old", in: dir)
    IndexStore.record("/m/a.mbox", base: "new", in: dir)          // the mailbox changed: its old index goes
    IndexStore.record("/m/b.mbox", base: "shared", in: dir)
    IndexStore.record("/m/copy.mbox", base: "shared", in: dir)
    IndexStore.record("/m/b.mbox", base: "newer", in: dir)        // still used by copy.mbox: stays
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == ["paths.json", "shared.index"])
}

@Test func summaryFromIndexOrFile() throws {
    let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/sample.mbox").standardized
    let empty = FileManager.default.temporaryDirectory.appendingPathComponent("noidx-\(UUID())")
    let scanned = try MailboxSummary.make(opened: fixture, indexDir: empty)   // small file: scanned whole
    #expect(scanned.name == "sample" && scanned.source == .gmail && scanned.count == 10)
    #expect(scanned.newest.count == 10 && scanned.newest[0].sortDate >= scanned.newest[9].sortDate)
    #expect(scanned.first! < scanned.last!)
    let apple = fixture.deletingLastPathComponent().appendingPathComponent("Archive.mbox")
    #expect(try MailboxSummary.make(opened: apple, indexDir: empty).name == "Archive")

    // A big mailbox without an index: the first and last MB only, no count.
    let big = FileManager.default.temporaryDirectory.appendingPathComponent("big-\(UUID()).mbox")
    defer { try? FileManager.default.removeItem(at: big) }
    var d = Data()
    for i in 0 ..< 70_000 {
        d.append(Data("From x@y Mon Jan  1 00:00:00 2024\nFrom: P\(i) <p@x>\nSubject: n\(i)\nDate: \(i < 35_000 ? "Mon, 1 Jan 2018" : "Tue, 2 Jan 2024") 10:00:00 +0000\n\n".utf8))
        d.append(Data(repeating: 97, count: 900)); d.append(10)
    }
    try d.write(to: big)
    let s = try MailboxSummary.make(opened: big, indexDir: empty)
    #expect(s.count == nil && s.bytes == d.count)
    #expect(s.newest.count == 10 && s.newest.allSatisfy { $0.subject.hasPrefix("n6") })
    #expect(Calendar.current.component(.year, from: s.first!) == 2018)
}

@Test func spotlightItemsLinkToTheirMessage() throws {
    let ms = [
        MessageMeta(id: 0, offset: 0, length: 1, date: Date(timeIntervalSince1970: 1e9), from: "Anna <anna@x.it>", subject: "Quote",
                    labels: [], failed: false, thread: "t", sender: "Anna", to: "Bo <bo@x>", attachments: []),
        MessageMeta(id: 1, offset: 0, length: 1, date: nil, from: "", subject: "", labels: [], failed: true, thread: "t", sender: "", to: "", attachments: []),
        MessageMeta(id: 2, offset: 0, length: 1, date: nil, from: "c@x", subject: "", labels: [MailFlags.deleted], failed: false, thread: "t", sender: "", to: "", attachments: []),
    ]
    let items = SpotlightItems.items(path: "/m/My mail.mbox", mailbox: "My mail", ms)
    #expect(items.count == 1)   // unreadable and deleted left out
    let days = try #require(items[0].expirationDate).timeIntervalSinceNow / 86_400
    #expect(days > 61 && days < 91)   // outlives the 30 days between renewals (SpotlightIndexer); a mailbox no longer opened leaves
    let a = items[0].attributeSet
    #expect(a.title == "Quote" && a.authorNames == ["Anna"] && a.authorEmailAddresses == ["anna@x.it"] && a.recipientNames == ["Bo"])
    #expect(items[0].domainIdentifier == SpotlightItems.domain("/m/My mail.mbox"))
    #expect(!SpotlightItems.domain("/m/.Archive.2024").contains("."))   // Spotlight would delete it along with "/m/.Archive"
    let link = URLComponents(string: items[0].uniqueIdentifier)!
    #expect(link.scheme == "mboxer" && link.host == "open")
    #expect(link.queryItems == [URLQueryItem(name: "path", value: "/m/My mail.mbox"), URLQueryItem(name: "id", value: "0")])
}

@Test func mailboxesWithoutAnIndexLeaveSpotlight() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spot-\(UUID())")
    defer { try? FileManager.default.removeItem(at: dir) }
    let maildir = URL(fileURLWithPath: "/m/Maildir")
    IndexStore.record("/m/a.mbox", base: "aaa", in: dir)
    IndexStore.record("/m/Apple.mbox/mbox", base: "bbb", in: dir)
    IndexStore.record(Maildir.copyURL(maildir, in: dir).path, base: "ccc", in: dir)
    let opened = ["/m/a.mbox", "/m/Apple.mbox", maildir.path]
    #expect(IndexStore.withoutIndex(opened + ["/m/never.mbox"], in: dir) == ["/m/never.mbox"])
    for path in IndexStore.readManifest(dir).keys { IndexStore.delete(path: path, in: dir) }
    #expect(IndexStore.withoutIndex(opened, in: dir) == opened)

    // Changed on disk since it was opened: the index is found by the path, not by the file as it is now.
    let grown = dir.appendingPathComponent("grown.mbox")
    let recorded = grown.resolvingSymlinksInPath().path
    IndexStore.record(recorded, base: "ddd", in: dir)
    IndexStore.record("/m/copy.mbox", base: "ddd", in: dir)
    try Data([1]).write(to: dir.appendingPathComponent("ddd.index"))
    try Data("From a@x\n\nnew".utf8).write(to: grown)
    IndexStore.delete(of: [grown], in: dir)
    #expect(IndexStore.readManifest(dir) == ["/m/copy.mbox": "ddd"])
    #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("ddd.index").path))   // still used by the copy
    IndexStore.delete(of: [URL(fileURLWithPath: "/m/copy.mbox")], in: dir)
    #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("ddd.index").path))
}

@Test func storedListsEachMailboxAndDeletesOne() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("st-\(UUID())")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    for (base, n) in [("aaa", 300), ("bbb", 100)] {
        try Data(count: n).write(to: dir.appendingPathComponent(base + ".index"))
        try Data(count: n).write(to: dir.appendingPathComponent(base + ".body"))
    }
    IndexStore.record("/m/a.mbox", base: "aaa", in: dir)
    IndexStore.record("/m/b.mbox", base: "bbb", in: dir)
    IndexStore.record("/m/b-moved.mbox", base: "bbb", in: dir)   // one index, two paths
    #expect(IndexStore.stored(in: dir) == [.init(path: "/m/a.mbox", bytes: 600), .init(path: "/m/b-moved.mbox", bytes: 200),
                                           .init(path: "/m/b.mbox", bytes: 200)])
    IndexStore.delete(path: "/m/b.mbox", in: dir)   // still used by the moved path: files stay
    #expect(IndexStore.stored(in: dir).map(\.path) == ["/m/a.mbox", "/m/b-moved.mbox"])
    IndexStore.delete(path: "/m/a.mbox", in: dir)
    #expect(IndexStore.stored(in: dir).map(\.path) == ["/m/b-moved.mbox"])
    #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("aaa.index").path))
}

/// Tests/TestEnvironment: running the tests must not touch the user's indexes.
@Test func testsIndexIntoThisCheckout() {
    // /tmp and /private/tmp are one folder; Foundation drops "/private" only from paths that exist.
    func plain(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        return path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
    }
    let build = plain(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../.build"))
    #expect(ProcessInfo.processInfo.environment["MBOXER_INDEX_DIR"] != nil || plain(IndexStore.directory).hasPrefix(build + "/"))
}

@Test func mailboxesRecordedAtOnceAreAllKept() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("record-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    DispatchQueue.concurrentPerform(iterations: 40) { IndexStore.record("/mail/\($0).mbox", base: "b\($0)", in: dir) }
    #expect(IndexStore.readManifest(dir).count == 40)
}
