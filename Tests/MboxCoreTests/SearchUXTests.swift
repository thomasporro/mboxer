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

@Test func savedSearchStoreRoundTripAndMutations() throws {
    var items: [SavedSearch] = []
    items = SavedSearchStore.adding(items, name: "  ", query: "cucina")
    #expect(items.isEmpty)   // blank name ignored
    items = SavedSearchStore.adding(items, name: "Kitchen", query: "  ")
    #expect(items.isEmpty)   // blank query ignored

    items = SavedSearchStore.adding(items, name: "Invoices", query: " fattura has:attachment ")
    items = SavedSearchStore.adding(items, name: "Work kitchen", query: "cucina", label: "Progetti/Casa")
    #expect(items.count == 2)
    #expect(items[0].query == "fattura has:attachment")

    // JSON round-trip and damaged-data handling.
    let encoded = try #require(SavedSearchStore.encode(items))
    #expect(SavedSearchStore.decode(encoded) == items)
    #expect(SavedSearchStore.decode(Data("not json".utf8)).isEmpty)
    #expect(SavedSearchStore.decode(nil).isEmpty)
    #expect(SavedSearchStore.unreadable(Data("not json".utf8)) == Data("not json".utf8))
    #expect(SavedSearchStore.unreadable(encoded) == nil && SavedSearchStore.unreadable(nil) == nil)

    // Matching respects both query (trimmed) and label.
    #expect(SavedSearchStore.matching(items, query: "  fattura has:attachment ", label: "") == items[0])
    #expect(SavedSearchStore.matching(items, query: "fattura has:attachment", label: "Lavoro") == nil)
    #expect(SavedSearchStore.matching(items, query: "cucina", label: "Progetti/Casa") == items[1])

    // Rename & delete.
    let id0 = items[0].id
    items = SavedSearchStore.renaming(items, id: id0, to: "   ")
    #expect(items[0].name == "Invoices")   // blank rename ignored
    items = SavedSearchStore.renaming(items, id: id0, to: "All Invoices")
    #expect(items[0].name == "All Invoices" && items[0].id == id0)
    items = SavedSearchStore.removing(items, id: id0)
    #expect(items.map(\.name) == ["Work kitchen"])
}

@Test func yearsCountAndFilter() {
    func at(_ y: Int) -> Date { Calendar.current.date(from: DateComponents(year: y, month: 6, day: 1))! }
    let ms = [
        MessageMeta(id: 0, offset: 0, length: 1, date: at(2019), from: "a", subject: "old", labels: [], failed: false, thread: "t", sender: "", to: "", attachments: []),
        MessageMeta(id: 1, offset: 0, length: 1, date: at(2021), from: "a", subject: "new", labels: ["Inbox"], failed: false, thread: "t", sender: "", to: "", attachments: []),
        MessageMeta(id: 2, offset: 0, length: 1, date: at(2021), from: "b", subject: "gone", labels: [MailFlags.deleted], failed: false, thread: "t", sender: "", to: "", attachments: []),
        MessageMeta(id: 3, offset: 0, length: 1, date: nil, from: "c", subject: "undated", labels: [], failed: false, thread: "t", sender: "", to: "", attachments: []),
    ]
    let years = MessageFilter.yearCounts(ms)
    #expect(years.map { $0.year } == [2021, 2019])
    #expect(years.map { $0.count } == [1, 1])   // deleted and undated left out
    let fields = SearchFields.all(ms)
    let rows = MessageFilter.rows(ms, query: SearchQuery(""), label: "", year: 2021, hits: [:], fields: fields, oneRowPerThread: false)
    #expect(rows.map { $0.id } == [1])
    let searched = MessageFilter.rows(ms, query: SearchQuery("old"), label: "", year: 2021, hits: [:], fields: fields, oneRowPerThread: false)
    #expect(searched.isEmpty)   // search stays inside the year
    #expect(MessageFilter.labelCounts(ms, query: SearchQuery("new"), hits: [:], fields: fields).years == [2021: 1])
}
