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
