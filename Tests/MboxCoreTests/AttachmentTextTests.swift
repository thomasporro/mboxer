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

@Test func rowSnippetShowsTheAttachmentWhenOnlyItMatches() {
    // S-147: a word only in the attached text file gives "📎 name: …words…" with that word as the hit.
    let words = (1 ... 30).map { "w\($0)" }
    let doc = (words.prefix(10) + ["Fattura"] + words.suffix(20)).joined(separator: " ")
    let raw = "From: a@x.it\nSubject: s\nContent-Type: multipart/mixed; boundary=b\n\n--b\nContent-Type: text/plain\n\nciao\n--b\n"
        + "Content-Type: text/plain; name=\"note.txt\"\nContent-Disposition: attachment; filename=\"note.txt\"\n\n\(doc)\n--b--\n"
    let msg = ParsedMessage(data: Data(raw.utf8), forDisplay: false)
    let s = msg.attachmentSnippet(["fattura"])
    #expect(s.map { String($0.text[$0.hit]) } == "Fattura")
    #expect(s?.text == "📎 note.txt: …w5 w6 w7 w8 w9 w10 Fattura w11 w12 w13 w14 w15 w16 w17 w18 w19 w20 w21 w22 w23 w24 w25 w26 w27 w28 w29…")
    #expect(msg.attachmentSnippet(["ciao"]) == nil)   // the message text has it
    #expect(msg.attachmentSnippet(["assente"]) == nil)
    #expect(msg.attachmentSnippet([]) == nil)
}
