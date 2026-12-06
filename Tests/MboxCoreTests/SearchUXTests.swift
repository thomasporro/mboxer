import Foundation
import Testing
@testable import MboxCore

@Test func searchLabelCountsAcrossWholeMailbox() throws {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/sample.mbox")
    let f = try MboxFile(url: url)
    let metas = MboxScanner.scan(f.data)
    let fields = SearchFields.all(metas)

    let counts = MessageFilter.labelCounts(metas, query: SearchQuery("cucina"), hits: [:], fields: fields)
    #expect(counts.all == 3)
    #expect(counts.labels["Posta in arrivo"] == 2)
    #expect(counts.labels["Posta inviata"] == 1)
    #expect(counts.labels["Progetti/Casa"] == 2)
    #expect(counts.labels["Aperto"] == 2)
    #expect(counts.labels["Non letti"] == 1)
    #expect(counts.labels["Lavoro"] == nil)

    // Empty query gives empty counts.
    #expect(MessageFilter.labelCounts(metas, query: SearchQuery(""), hits: [:], fields: fields) == SearchCounts())

    // Deleted messages are excluded from `all` unless the query mentions `deleted`, while still counted under Deleted.
    let kept = MessageMeta(id: 0, offset: 0, length: 10, date: nil, from: "a@x", subject: "Quote", labels: ["Inbox"], failed: false, thread: "t0", sender: "A", to: "", attachments: [])
    let gone = MessageMeta(id: 1, offset: 10, length: 10, date: nil, from: "a@x", subject: "Quote old", labels: [MailFlags.deleted], failed: false, thread: "t1", sender: "A", to: "", attachments: [])
    let pair = [kept, gone]
    let pairFields = SearchFields.all(pair)
    let withoutDel = MessageFilter.labelCounts(pair, query: SearchQuery("quote"), hits: [:], fields: pairFields)
    #expect(withoutDel.all == 1)
    #expect(withoutDel.labels["Inbox"] == 1)
    #expect(withoutDel.labels[MailFlags.deleted] == 1)

    let withDel = MessageFilter.labelCounts(pair, query: SearchQuery("quote in:deleted"), hits: [:], fields: pairFields)
    #expect(withDel.all == 1)
    #expect(withDel.labels[MailFlags.deleted] == 1)
}

@Test func highlightTermsPickPositivePlainWordsLongestFirst() {
    #expect(SearchQuery("").highlightTerms == [])
    #expect(SearchQuery("from:anna is:unread has:attachment after:2026/01/01 subject:quote").highlightTerms == [])
    #expect(SearchQuery("-spam -\"bad news\"").highlightTerms == [])
    #expect(SearchQuery("kitchen \"kitchen quote\" kitchen -spam from:anna").highlightTerms == ["kitchen quote", "kitchen"])
    #expect(SearchQuery("Caffè OR fattura").highlightTerms == ["fattura", "caffe"])
}
