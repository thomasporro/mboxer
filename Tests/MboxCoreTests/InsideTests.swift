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
