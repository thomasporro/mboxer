import Foundation
import Testing
@testable import MboxCore

// S-074: search the text inside attachments. Tests/Fixtures/attachtext.mbox, written by make_attachtext.py.

private func fixture() throws -> (MboxFile, [MessageMeta]) {
    let f = try MboxFile(url: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/attachtext.mbox"))
    return (f, MboxScanner.scan(f.data))
}

@Test func attachmentTextReadsPDFRTFAndTextAndSkipsTheRest() throws {
    let (f, metas) = try fixture()
    let text = metas.map { ParsedMessage(data: f.rawMessage($0)).attachmentText }
    #expect(text[0].contains("Quarterly forecast for Lisbon"))
    #expect(text[1].contains("Marble worktop for the kitchen"))
    #expect(text[2].contains("garden hose"))
    #expect(text[3].isEmpty)   // an image has no text
    #expect(text[4].isEmpty)   // a broken PDF is skipped, the message still parses
}

@Test func plainWordsSearchAttachmentsAndAttachmentOperatorOnlyThem() throws {
    let (f, metas) = try fixture()
    let body = try #require(try BodyIndex.build(f, metas))
    let atts = try #require(try BodyIndex.build(f, metas, kind: .attachments))
    func ids(_ q: String) -> [Int] {
        let query = SearchQuery(q)
        let hits = Dictionary(uniqueKeysWithValues: query.textTerms.map { ($0, BodyIndex.matches($0, body: body, attachments: atts)) })
        return metas.filter { m in query.matches(SearchFields(m)) { hits[$0]?.contains(m.id) == true } }.map(\.id)
    }
    #expect(ids("lisbon") == [0])
    #expect(ids("marble worktop") == [1])
    #expect(ids("attachment:hose") == [2])
    #expect(ids("attachment:\"see the attachment\"").isEmpty)   // message text, not attachment text
    #expect(ids("\"see the attachment\"").count == 5)
    #expect(ids("-attachment:lisbon").count == 4)
}

@Test func searchOptionsFieldRoundTripsTheAttachmentOperator() {
    var f = SearchForm()
    f.inAttachments = "garden hose"
    #expect(f.query() == "attachment:\"garden hose\"")
    #expect(SearchForm("attachment:\"garden hose\" from:anna").inAttachments == "garden hose")
}
