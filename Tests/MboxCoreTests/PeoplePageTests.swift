import Foundation
import TestEnvironment
import Testing
@testable import MboxCore

// S-075: People page counts.

@Test func peopleCountFromAndToPerYearAndNewestMessage() throws {
    let mbox = """
    From x Mon Nov 02 10:00:00 2026
    From: Anna Rossi <anna@example.com>
    To: me@example.com
    Date: Fri, 15 Mar 2024 10:00:00 +0000
    Subject: a

    x

    From x Mon Nov 02 10:00:00 2026
    From: Me <me@example.com>
    To: "Rossi, Anna" <ANNA@example.com>, bob@example.com
    Date: Mon, 02 Nov 2026 10:00:00 +0000
    Subject: b

    y

    From x Mon Nov 02 10:00:00 2026
    From: anna@example.com
    Date: Tue, 03 Nov 2026 10:00:00 +0000
    Subject: c

    z
    """
    let metas = MboxScanner.scan(Data(mbox.utf8))
    let people = People(metas)
    let anna = try #require(people.all.first { $0.address.lowercased() == "anna@example.com" })
    #expect(people.all.filter { $0.address.lowercased() == "anna@example.com" }.count == 1)   // one row per address
    #expect(anna.name == "Anna Rossi")
    #expect((anna.sent, anna.received, anna.messages) == (2, 1, 3))
    #expect(anna.perYear == [2024: 1, 2026: 2])
    #expect(anna.last == metas[2].date)
    #expect(people.all.first?.address.lowercased() == "anna@example.com")   // most messages first
}

// S-090: sorting 20,000 people stays well under a frame budget.
@Test func twentyThousandPeopleSortFast() throws {
    let metas = (0 ..< 20_000).map { i in
        MessageMeta(id: i, offset: 0, length: 0, date: Date(timeIntervalSince1970: Double(i * 7919 % 20_000) * 86_400),
                    from: "Persona \(i * 7919 % 20_000) <p\(i)@example.com>", subject: "", labels: [], failed: false, sender: "")
    }
    let people = People(metas)
    #expect(people.all.count == 20_000)
    // both directions: 50 ms each in release; debug runs ~5× slower in parallel; GitHub's shared VMs need 3× headroom
    let limit = (_isDebugAssertConfiguration() ? 0.4 : 0.1) * (ProcessInfo.processInfo.environment["CI"] == nil ? 1 : 3)
    for column in People.Sort.allCases {
        let t = threadSeconds()
        let up = people.sorted(by: column, ascending: true)
        let down = people.sorted(by: column, ascending: false)
        let took = threadSeconds() - t
        #expect(took < limit, "\(column) took \(took)")
        #expect(up.map(\.id) == down.reversed().map(\.id))
    }
    let byName = people.sorted(by: .name, ascending: true)
    #expect(byName.first?.name == "Persona 0" && byName[1].name == "Persona 1")
}

// S-146: the owner is pinned first on People, not ranked among the others.
@Test func ownerComesFromSentMailOrElseTheInbox() {
    func meta(_ id: Int, from: String, to: String, labels: [String] = []) -> MessageMeta {
        MessageMeta(id: id, offset: 0, length: 0, date: nil, from: from, subject: "", labels: labels, failed: false,
                    thread: "\(id)", sender: "", to: to, attachments: [])
    }
    // Anna writes most, but the Sent mail is from me (two addresses under one name).
    var ms = (0 ..< 5).map { meta($0, from: "Anna Rossi <anna@x.it>", to: "Mario Bianchi <mario@x.it>") }
    ms.append(meta(5, from: "Mario Bianchi <mario@x.it>", to: "anna@x.it", labels: ["Posta inviata"]))
    ms.append(meta(6, from: "Mario Bianchi <m.bianchi@work.it>", to: "bob@x.it", labels: ["Sent"]))
    let people = People(ms)
    let me = people.find(people.me ?? "")
    #expect(Set(me?.addresses.map(\.address) ?? []) == ["mario@x.it", "m.bianchi@work.it"])
    for column in People.Sort.allCases {
        #expect(people.sorted(by: column, ascending: true).first?.id == people.me)
        #expect(people.sorted(by: column, ascending: false).first?.id == people.me)
    }
    #expect(people.regrouped(PeopleFixes()).me == people.me)
    // No Sent mail: the address on 30 % or more of the mail; none when nobody is.
    #expect(People(Array(ms.prefix(5))).me == "mario@x.it")
    #expect(People((0 ..< 4).map { meta($0, from: "a@x.it", to: "p\($0)@x.it") }).me == nil)
}
