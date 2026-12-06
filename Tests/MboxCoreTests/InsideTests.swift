import Foundation
import Testing
@testable import MboxCore

/// Tests/Fixtures/inside.mbox, written by make_inside.py: forward, invitation, winmail.dat, signed, encrypted.
func insideFixture() throws -> (MboxFile, [MessageMeta]) {
    let f = try MboxFile(url: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/inside.mbox"))
    return (f, MboxScanner.scan(f.data))
}

func insideMessage(_ subject: String) throws -> ParsedMessage {
    let (f, metas) = try insideFixture()
    let m = try #require(metas.first { $0.subject.contains(subject) })
    return ParsedMessage(data: f.rawMessage(m))
}

@Test func forwardedEmailParsesAsAMessage() throws {
    let msg = try insideMessage("Fwd: Kitchen quote")
    #expect(msg.plainText?.contains("Shall we go ahead?") == true)
    let fw = try #require(msg.forwarded.first)
    #expect(msg.forwarded.count == 1)
    #expect(fw.header("From") == "Luca Bianchi <luca@example.net>")
    #expect(fw.header("Subject") == "Kitchen quote, final version")
    #expect(fw.plainText?.contains("new worktop") == true)
    #expect(fw.attachments.map(\.displayName) == ["Quote 2026-11.pdf"])
    // The .eml stays an attachment of the outer email; the PDF inside it comes after it in allAttachments.
    #expect(msg.attachments.map(\.mimeType) == ["message/rfc822"])
    #expect(msg.allAttachments.map(\.displayName) == ["message.eml", "Quote 2026-11.pdf"])
}

@Test func attachmentsInsideAForwardAreSearchable() throws {
    let (_, metas) = try insideFixture()
    let m = try #require(metas.first { $0.subject.hasPrefix("Fwd:") })
    #expect(m.attachments.contains("Quote 2026-11.pdf"))
    let f = SearchFields(m)
    #expect(SearchQuery("has:attachment filename:quote").matches(f) { _ in false })
}

@Test func forwardsNestOnlyThreeDeep() {
    func wrap(_ inner: String, _ n: Int) -> String {
        "From: L\(n) <l\(n)@x>\nSubject: level \(n)\nContent-Type: multipart/mixed; boundary=b\(n)\n\n--b\(n)\nContent-Type: text/plain\n\nlevel \(n)\n--b\(n)\nContent-Type: message/rfc822\n\n\(inner)\n--b\(n)--\n"
    }
    var mail = "From: L0 <l0@x>\nSubject: level 0\n\ninnermost\n"
    for n in 1 ... 5 { mail = wrap(mail, n) }
    var msg = ParsedMessage(data: Data(mail.utf8))
    var depth = 0
    while let next = msg.forwarded.first { msg = next; depth += 1 }
    #expect(depth == ParsedMessage.maxForwardDepth)
    #expect(msg.attachments.map(\.mimeType) == ["message/rfc822"])   // deeper ones stay .eml chips
}

private let gb = Locale(identifier: "en_GB"), rome = TimeZone(identifier: "Europe/Rome")!

@Test func invitationFromTheFixture() throws {
    let msg = try insideMessage("Invitation: Kitchen measurements")
    let ev = try #require(msg.event)
    #expect(ev.kind == .invitation)
    #expect(ev.title == "Kitchen measurements")
    #expect(ev.location == "Via Roma 12, Milano")                  // "\," unescaped
    #expect(ev.organizer == "Anna Rossi")
    #expect(ev.whenText(locale: gb, timeZone: rome) == "Wed, 9 Dec 2026, 09:00–10:00")
    #expect(msg.attachments.map(\.displayName) == ["invite.ics"])   // the inline text/calendar copy is not a chip
}

@Test func calendarKindsAndTimes() {
    func ev(_ body: String, method: String = "REQUEST") -> CalendarEvent? {
        CalendarEvent.parse("BEGIN:VCALENDAR\r\nMETHOD:\(method)\r\nBEGIN:VEVENT\r\n\(body)\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n")
    }
    let cancel = ev("SUMMARY:Standup\r\nDTSTART:20261209T080000Z", method: "CANCEL")
    #expect(cancel?.kind == .cancellation)
    #expect(cancel?.whenText(locale: gb, timeZone: rome) == "Wed, 9 Dec 2026, 09:00")   // UTC shown in Rome
    #expect(ev("SUMMARY:x\r\nSTATUS:CANCELLED\r\nDTSTART:20261209T080000Z")?.kind == .cancellation)
    let reply = ev("SUMMARY:Standup\r\nATTENDEE;PARTSTAT=DECLINED;CN=\"Rossi, Anna\":mailto:a@x", method: "REPLY")
    #expect(reply?.kind == .reply && reply?.replier == "Rossi, Anna" && reply?.answer == "declined")
    let allDay = ev("SUMMARY:Holiday\r\nDTSTART;VALUE=DATE:20261224\r\nDTEND;VALUE=DATE:20261225")
    #expect(allDay?.whenText(locale: gb, timeZone: rome) == "Thu, 24 Dec 2026, all day")
    let days = ev("SUMMARY:Trip\r\nDTSTART;VALUE=DATE:20261224\r\nDTEND;VALUE=DATE:20261227")
    #expect(days?.whenText(locale: gb, timeZone: rome) == "24 Dec – 26 Dec 2026")
    // Folded lines and escapes; an organizer without a name shows the address.
    let folded = ev("SUMMARY:Very long\r\n  title here\r\nDESCRIPTION:a\\nb\r\nORGANIZER:mailto:boss@x.it")
    #expect(folded?.title == "Very long title here" && folded?.organizer == "boss@x.it")
    #expect(CalendarEvent.parse("BEGIN:VCALENDAR\r\nBEGIN:VTODO\r\nEND:VTODO\r\nEND:VCALENDAR") == nil)
}
