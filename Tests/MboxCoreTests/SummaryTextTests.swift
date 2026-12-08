import Foundation
import Testing
@testable import MboxCore

// S-108: what the summary model reads.

@Test func summaryTextDropsQuotesAndSignature() {
    let body = "Ok, venerdì va bene.\n\nAnna\n-- \nAnna Rossi | Studio Rossi\n\nIl giorno lun 30 nov 2026, Me ha scritto:\n> vediamo venerdì?"
    let t = SummaryText.email(from: "Anna Rossi", date: nil, body: body)
    #expect(t == "Anna Rossi: Ok, venerdì va bene. Anna")
    #expect(SummaryText.email(from: "A", date: nil, body: String(repeating: "x ", count: 10_000), maxChars: 10).count == "A: ".count + 10)
}

@Test func summaryChunksStayUnderTheBudget() {
    #expect(SummaryText.chunks(tokens: [100, 200, 300], budget: 1_000) == [0 ..< 3])
    #expect(SummaryText.chunks(tokens: [600, 300, 200, 900, 50], budget: 1_000) == [0 ..< 2, 2 ..< 3, 3 ..< 5])
    #expect(SummaryText.chunks(tokens: [5_000, 10], budget: 1_000) == [0 ..< 1, 1 ..< 2])   // too big: alone
    #expect(SummaryText.chunks(tokens: [], budget: 1_000).isEmpty)
}
