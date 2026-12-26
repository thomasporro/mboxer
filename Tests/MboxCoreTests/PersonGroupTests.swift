import Foundation
import TestEnvironment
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
    let t = threadSeconds()
    let people = People(metas)
    let limit = _isDebugAssertConfiguration() ? 2.0 : 0.5
    #expect(threadSeconds() - t < limit)
    #expect(people.persons.count == 5)   // four names, plus me@example.com as the recipient
}

// S-103: hand fixes.
@Test func splitAndMergeFixesRegroupWithoutReadingMail() throws {
    let people = People([
        meta(0, from: "Mario Rossi <mario@work.it>"),
        meta(1, from: "Mario Rossi <mario@home.it>"),
        meta(2, from: "Il Capo <boss@work.it>"),
        meta(3, from: "Anna <anna@x.it>"),
    ])
    #expect(people.persons.count == 4)   // Mario, the boss, Anna, me
    var fixes = PeopleFixes()
    fixes.split("MARIO@home.it")
    var p = people.regrouped(fixes)
    #expect(p.persons.allSatisfy { $0.addresses.isEmpty })
    fixes.merge("boss@work.it", into: "mario@work.it")              // joins Mario's person, without mario@home.it
    p = people.regrouped(fixes)
    let mario = try #require(p.persons.first { !$0.addresses.isEmpty })
    #expect(Set(mario.addresses.map(\.address)) == ["mario@work.it", "boss@work.it"])
    fixes.merge("mario@home.it", into: "boss@work.it")              // a chain ends at mario@work.it; the merge undoes the split
    fixes.merge("anna@x.it", into: "me@example.com")                 // two loose addresses become a person
    fixes.merge("me@example.com", into: "anna@x.it")                 // a loop is refused
    p = people.regrouped(fixes)
    #expect(p.persons.count == 2)
    #expect(p.persons.first { $0.addresses.count == 3 }?.messages == 3)
    #expect(p.all == people.all)

    let url = FileManager.default.temporaryDirectory.appendingPathComponent("people-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    try fixes.save(to: url)
    #expect(PeopleFixes.load(from: url) == fixes)
    #expect(People([meta(0, from: "Mario Rossi <mario@work.it>")], fixes: fixes).persons.count == 2)   // fixes for absent addresses are ignored
}

/// A file that can't be read loads as no fixes; saving over it would lose every merge in it.
@Test func unreadablePeopleFixesAreKept() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("people-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("people.json")
    var fixes = PeopleFixes()
    fixes.merge("a@x.it", into: "b@x.it")
    try fixes.save(to: url)
    try fixes.save(to: url)   // a good file is simply replaced
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["people.json"])
    try Data("{broken".utf8).write(to: url)
    #expect(PeopleFixes.load(from: url) == PeopleFixes())
    try fixes.save(to: url)
    #expect(PeopleFixes.load(from: url) == fixes)
    let kept = try #require(FileManager.default.contentsOfDirectory(atPath: dir.path).first { $0 != "people.json" })
    #expect(try Data(contentsOf: dir.appendingPathComponent(kept)) == Data("{broken".utf8))
}

// S-104: person: searches every address of a person; from: stays literal.
@Test func personOperatorExpandsToEveryAddress() {
    let metas = [
        meta(0, from: "Mario Rossi <mario@work.it>"),
        meta(1, from: "Mario Rossi <mario@home.it>"),
        meta(2, from: "Me <me@example.com>", to: "mario@home.it"),       // no name on this one
        meta(3, from: "Anna Bianchi <anna@x.it>"),
    ]
    let people = People(metas), fields = SearchFields.all(metas)
    func hits(_ q: String, _ p: People? = people) -> [Int] {
        let query = SearchQuery(q, people: p)
        return metas.indices.filter { query.matches(fields[$0], body: { _ in false }) }
    }
    #expect(hits("person:\"Mario Rossi\"") == [0, 1, 2])
    #expect(hits("person:rossi") == [0, 1, 2])
    #expect(hits("person:mario@home.it") == [0, 1, 2])                // an address finds its whole person
    #expect(hits("from:mario@home.it") == [1])                        // literal
    #expect(hits("-person:mario") == [3])
    #expect(hits("person:anna OR person:mario") == [0, 1, 2, 3])
    #expect(hits("person:rossi", nil) == [0, 1])                      // no people: searches names, like @rossi
    #expect(hits("person:nobody") == [])
    #expect(people.addresses(of: "i", limit: 1) == nil)               // too many people: searches names instead
}

@Test func personCompletionSuggestsPeople() throws {
    let people = People([meta(0, from: "Mario Rossi <mario@work.it>"), meta(1, from: "Mario Rossi <mario@home.it>")])
    let c = try #require(PeopleCompletion("fattura person:mar"))
    #expect(c.grouped && c.byName)
    let hits = people.suggest(c.typed, role: c.role, byName: c.byName, grouped: c.grouped)
    #expect(hits.count == 1 && hits[0].addresses.count == 2)
    #expect(c.completed(with: hits[0]) == "fattura person:\"Mario Rossi\" ")
    #expect(PeopleCompletion("from:mar")?.grouped == false)
}
