import Foundation
import Testing
@testable import MboxCore

@Test func exportMenuChoices() {
    #expect(ExportChoice(selected: 0, shown: 0, exporting: false) == .unavailable)
    #expect(ExportChoice(selected: 1, shown: 0, exporting: false) == .unavailable)        // reader still loading
    #expect(ExportChoice(selected: 1, shown: 1, exporting: false) == .message)
    #expect(ExportChoice(selected: 1, shown: 4, exporting: false) == .conversation(count: 4))
    #expect(ExportChoice(selected: 3, shown: 0, exporting: false) == .selectedRows)
    #expect(ExportChoice(selected: 3, shown: 0, exporting: true) == .unavailable)          // one export at a time
    #expect(ExportChoice.selectedRows.help(conversations: true) == "Save the selected conversations as .eml files")
    #expect(ExportChoice.message.help(conversations: false).hasPrefix("Save this message as a PDF"))
}

@Test func onlyTheNewestResultCounts() {
    var loads = Latest()
    let first = loads.next()
    let second = loads.next()
    #expect(!loads.isCurrent(first) && loads.isCurrent(second))   // the slow first load arrives late: dropped
    _ = loads.next()                                              // selection cleared
    #expect(!loads.isCurrent(second))
}

@Test func searchCoverageNamesWhatWasLeftOut() {
    func text(_ body: SearchCoverage.Part, _ atts: SearchCoverage.Part, _ images: SearchCoverage.Part, unread: Int = 0) -> String {
        SearchCoverage.text(emails: 10, unread: unread, body: body, attachments: atts, images: images)
    }
    #expect(text(.ready, .ready, .ready) == "Searched 10 of 10 emails")
    #expect(text(.ready, .ready, .off, unread: 3) == "Searched 7 of 10 emails (3 could not be read)")
    #expect(text(.building, .off, .off) == "Searched 10 of 10 emails; message text and attachments not yet included")
    #expect(text(.failed, .failed, .failed) == "Searched 10 of 10 emails; message text and attachments could not be searched")
    #expect(text(.ready, .failed, .failed) == "Searched 10 of 10 emails; attachments could not be searched")
    #expect(text(.ready, .ready, .building) == "Searched 10 of 10 emails; text in images not yet included")
}

@Test func theSameIdInTwoMailboxesIsNotTheSameEmail() {
    func meta(offset: Int) -> MessageMeta {
        MessageMeta(id: 5, offset: offset, length: 10, date: nil, from: "", subject: "", labels: [], failed: false, thread: "", sender: "", to: "", attachments: [])
    }
    let a = URL(fileURLWithPath: "/m/a.mbox"), b = URL(fileURLWithPath: "/m/b.mbox")
    #expect(MessageKey(meta(offset: 7), in: a) == MessageKey(meta(offset: 7), in: a))
    #expect(MessageKey(meta(offset: 7), in: a) != MessageKey(meta(offset: 7), in: b))
    #expect(MessageKey(meta(offset: 7), in: a) != MessageKey(meta(offset: 9), in: a))   // the file changed under the same id
}
