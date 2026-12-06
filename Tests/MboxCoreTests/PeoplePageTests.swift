import Foundation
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
