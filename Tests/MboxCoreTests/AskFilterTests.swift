import Foundation
import Testing
@testable import MboxCore

// S-109: a question's filter becomes an ordinary search.

@Test func askFilterBecomesAQuery() {
    let f = AskFilter(people: ["Mario Rossi", "anna@x.it"], words: ["preventivo", "idraulico"], after: "2024-01-31", before: "yesterday",
                      hasAttachment: true)
    #expect(f.query == "person:\"Mario Rossi\" person:anna@x.it preventivo OR idraulico after:2024/01/31 has:attachment")
    #expect(SearchQuery(f.query).groups.count == 5)   // two people, the words (one OR group), the date, attachment
    #expect(AskFilter(words: ["from:x", "\"tricky\""]).query == "tricky")   // no operators smuggled in
    #expect(AskFilter().query.isEmpty)
}

@Test func askFilterRelaxesWhenNothingIsFound() {
    let f = AskFilter(people: ["Mario"], words: ["quote"], after: "2024-01-01", hasAttachment: true)
    #expect(f.relaxed == AskFilter(people: ["Mario"], words: ["quote"], hasAttachment: true))
    #expect(f.relaxed?.relaxed == AskFilter(people: ["Mario"], words: ["quote"]))
    #expect(f.relaxed?.relaxed?.relaxed == AskFilter(people: ["Mario"]))
    #expect(f.relaxed?.relaxed?.relaxed?.relaxed == nil)
    #expect(AskFilter(words: ["quote"]).relaxed == nil)
    #expect(AskFilter(after: "2024-01-01").relaxed == nil)                 // nothing left worth searching
    #expect(!AskFilter(after: "2024-01-01", hasAttachment: true).isUseful)
}
