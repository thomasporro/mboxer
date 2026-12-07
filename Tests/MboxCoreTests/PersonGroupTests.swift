import Foundation
import Testing
@testable import MboxCore

// S-102: one person, many addresses.

private func meta(_ i: Int, from: String, to: String = "me@example.com", year: Int = 2026) -> MessageMeta {
    var m = MessageMeta(id: i, offset: 0, length: 0, date: Date(timeIntervalSince1970: Double(year - 1970) * 365.25 * 86_400),
                        from: from, subject: "", labels: [], failed: false, sender: "")
    m.to = to
    return m
}

@Test func addressesSharingANameBecomeOnePerson() throws {
    let people = People([
        meta(0, from: "Mario Rossi <mario@work.it>"),
        meta(1, from: "Mario Rossi <mario@work.it>"),
        meta(2, from: "\"Rossi, Mario\" <mario.rossi@gmail.com>", year: 2020),
        meta(3, from: "Me <me@example.com>", to: "MARIO ROSSÌ <m.rossi@old.it>"),
        meta(4, from: "Mario <mario@other.it>"),                          // one word: not grouped
        meta(5, from: "Mario Rossi <info@rossi.it>"),                     // role address: not grouped
    ])
    let mario = try #require(people.persons.first { $0.addresses.count > 1 })
    #expect(Set(mario.addresses.map(\.address)) == ["mario@work.it", "mario.rossi@gmail.com", "m.rossi@old.it"])
    #expect(mario.address == "mario@work.it")                                // the address with the most messages
    #expect((mario.sent, mario.received) == (3, 1))
    #expect(mario.perYear.values.reduce(0, +) == 4)
    #expect(mario.id != mario.address)
    #expect(people.find(mario.id) == mario)
    #expect(people.find("m.rossi@old.it")?.messages == 1)                    // each address keeps its own count
    #expect(people.persons.contains { $0.address == "mario@other.it" && $0.addresses.isEmpty })
    #expect(people.persons.contains { $0.address == "info@rossi.it" && $0.addresses.isEmpty })
    #expect(people.all.count == 6)                                           // completion stays one row per address
    #expect(people.persons.count == 4)
}

@Test func sharedAndRoleAddressesNeverGroup() {
    let shared = (0 ..< 3).map { meta($0, from: ["Anna Bianchi", "Luca Verdi", "Sara Neri"][$0] + " <desk@firm.it>") }
    let people = People(shared + [meta(3, from: "Anna Bianchi <anna@firm.it>"), meta(4, from: "Anna Bianchi <noreply@firm.it>")])
    #expect(people.persons.allSatisfy { $0.addresses.isEmpty })
    #expect(People.isRole("no-reply@x.com") && People.isRole("support@x.com") && !People.isRole("anna@x.com"))
    #expect(People.groupKey("rossi, mario") == People.groupKey("mario rossi"))
    #expect(People.groupKey("mario") == nil && People.groupKey("mario@x.com") == nil)
}

// S-102: grouping 20,000 addresses adds little to the people index build.
@Test func groupingTwentyThousandAddressesIsFast() {
    let metas = (0 ..< 20_000).map { i in meta(i, from: "Name\(["a", "b", "c", "d"][i % 4]) Surname\(["x", "y"][i % 2]) <p\(i)@x.com>") }
    let t = Date()
    let people = People(metas)
    let limit = _isDebugAssertConfiguration() ? 2.0 : 0.5
    #expect(Date().timeIntervalSince(t) < limit)
    #expect(people.persons.count == 5)   // four names, plus me@example.com as the recipient
}
