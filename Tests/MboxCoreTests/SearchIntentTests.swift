import Foundation
import TestEnvironment
import Testing
@testable import MboxCore

private func meta(_ i: Int, from: String) -> MessageMeta {
    var m = MessageMeta(id: i, offset: 0, length: 0, date: Date(), from: from, subject: "", labels: [], failed: false, sender: "")
    m.to = "me@example.com"
    return m
}

private let people = People([meta(0, from: "Anna Rossi <anna@studio.it>"), meta(1, from: "Luca Bianchi <luca@acme.com>")])
private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Rome")!; c.firstWeekday = 2; return c }
private let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 10))!
private func parse(_ s: String) -> String { SearchIntent.parse(s, people: people, now: now, calendar: cal) }

@Test func peopleBecomePersonFilters() {
    #expect(parse("anna last month pdf") == "person:anna after:2026/11/01 before:2026/12/01 has:attachment")
    #expect(parse("Anna Rossi preventivo") == "person:\"Anna Rossi\" preventivo")
    #expect(parse("emails from luca@acme.com") == "person:luca@acme.com")
    #expect(parse("ann cucina") == "ann cucina")   // part of a name stays a word
}

@Test func datesInEnglishAndItalian() {
    #expect(parse("fattura 2023") == "fattura after:2023/01/01 before:2024/01/01")
    #expect(parse("since march") == "after:2026/03/01")
    #expect(parse("dal marzo 2024") == "after:2024/03/01")
    #expect(parse("before 2020") == "before:2020/01/01")
    #expect(parse("prima del 2020") == "before:2020/01/01")
    #expect(parse("mese scorso") == "after:2026/11/01 before:2026/12/01")
    #expect(parse("yesterday") == "after:2026/12/07 before:2026/12/08")
    #expect(parse("oggi") == "after:2026/12/08")
    #expect(parse("this month") == "after:2026/12/01")
    #expect(parse("last week") == "after:2026/11/30 before:2026/12/07")
    #expect(parse("last year") == "after:2025/01/01 before:2026/01/01")
    #expect(parse("dicembre") == "after:2026/12/01 before:2027/01/01")
    #expect(parse("january") == "after:2026/01/01 before:2026/02/01")
    #expect(parse("may I come") == "may come")   // "may" alone is a word, not May; stop words drop
}

@Test func attachmentsAndPlainWords() {
    #expect(parse("allegato contratto") == "contratto has:attachment")
    #expect(parse("foto vacanze") == "vacanze has:attachment")
    #expect(parse("cucina sabato") == "cucina sabato")
}

@Test func operatorsAreLeftAlone() {
    #expect(parse("from:anna 2023") == "from:anna 2023")
    #expect(parse("\"last month\"") == "\"last month\"")
    #expect(parse("@anna 2023") == "@anna 2023")
    #expect(parse("fattura -spam") == "fattura -spam")
}

@Test func parsingIsFastOnManyPeople() {
    let many = People((0 ..< 5_000).map { meta($0, from: "Person\($0) Surname\($0) <p\($0)@x.com>") })
    let start = threadSeconds()
    for _ in 0 ..< 10 { _ = SearchIntent.parse("anna last month pdf contratto", people: many, now: now, calendar: cal) }
    #expect((threadSeconds() - start) / 10 < 0.005)
}
