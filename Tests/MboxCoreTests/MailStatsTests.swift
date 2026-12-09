import Foundation
import Testing
@testable import MboxCore

// S-154: where a mailbox's emails come from.
private func scan(_ headers: [String]) -> [MessageMeta] {
    MboxScanner.scan(Data(headers.map { "From - Mon Jan  1 00:00:00 2024\n\($0)\nSubject: s\n\nbody\n\n" }.joined().utf8))
}

@Test func statsRankDomainsListsAndApps() {
    let ms = scan([
        "From: Amazon <ship@Amazon.it>\nList-Id: \"Offers\" <offers.amazon.it>\nX-Mailer: PHPMailer 6.8.0 (https://github.com/PHPMailer)",
        "From: ship@amazon.it\nList-Id: <offers.amazon.it>",
        "From: Anna <anna@example.com>\nX-Mailer: Apple Mail (16.0)",
        "From: Bo <bo@example.com>\nUser-Agent: Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:115.0) Gecko/20100101 Thunderbird/115.3.1",
        "From: Cy <cy@corp.example>\nX-Mailer: Microsoft Outlook 16.0",
        "From: Di <di@corp.example>\nUser-Agent: Mutt/2.2.12 (2023-09-09)",
        "From: nobody",
    ])
    let s = MailStats(ms)
    #expect(s.total == 7)
    #expect(s.domains == [.init(name: "amazon.it", count: 2), .init(name: "corp.example", count: 2), .init(name: "example.com", count: 2)])
    #expect(s.lists == [.init(name: "offers.amazon.it", count: 2)])
    #expect(Set(s.apps.map(\.name)) == ["PHPMailer", "Apple Mail", "Thunderbird", "Microsoft Outlook", "Mutt"])
    #expect(MailStats(ms, top: 1).domains.count == 1)
}

@Test func listAndFromSearchTheStatsRows() {
    let ms = scan(["From: a@amazon.it\nList-Id: <offers.amazon.it>", "From: b@example.com"])
    let fields = SearchFields.all(ms)
    func hits(_ q: String) -> [Int] { ms.indices.filter { SearchQuery(q).matches(fields[$0], body: { _ in false }) } }
    #expect(hits("list:offers.amazon.it") == [0])
    #expect(hits("-list:offers.amazon.it") == [1])
    #expect(hits("from:amazon.it") == [0])
}

@Test func indexKeepsListAndMailer() throws {
    let ms = scan(["From: a@x\nList-Id: <l.x>\nX-Mailer: Outlook 16"])
    let st = IndexStore.Stamp(size: 1, mtime: 2, head: 3)
    let back = try #require(IndexStore.decode(IndexStore.encode(ms, st), st))
    #expect(back[0].list == "l.x" && back[0].mailer == "Outlook")
}

@Test func statsRankPeopleAndWhomTheOwnerWritesTo() {
    let ms = scan([
        "From: Anna <anna@x.it>\nTo: Me <me@x.it>",
        "From: anna@X.it\nTo: me@x.it, Bo <bo@x.it>",
        "From: Me <me@x.it>\nTo: Anna <anna@x.it>, Cy <cy@x.it>",
        "From: Me <me@x.it>\nTo: anna@x.it",
    ])
    let s = MailStats(ms, me: ["me@x.it"])
    #expect(s.senders == [.init(name: "anna@x.it", count: 2, title: "Anna")])   // the owner left out
    #expect(s.recipients.map(\.name) == ["anna@x.it", "cy@x.it"] && s.recipients[0].count == 2)
    #expect(s.peopleCount == 3)   // anna, bo, cy
    #expect(MailStats(ms).senders.count == 2)   // owner unknown: everyone counts
}
