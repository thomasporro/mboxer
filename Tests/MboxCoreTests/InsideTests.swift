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

@Test func winmailDatUnpacksFilesWithLongNames() throws {
    let msg = try insideMessage("Budget and floor plan")
    #expect(msg.attachments.map(\.displayName) == ["Budget kitchen 2027.xlsx", "Floor plan notes.txt"])
    #expect(msg.attachments.allSatisfy { !$0.isTNEF })   // winmail.dat replaced by the files inside it
    #expect(msg.attachments[0].decodedData() == Data("PK\u{03}\u{04} fake spreadsheet bytes".utf8))
    #expect(msg.attachments[1].decodedText() == "Wall A: 3.20 m\nWall B: 2.75 m\n")
    #expect(msg.attachments[1].mimeType == "text/plain")
}

@Test func winmailDatWithoutFilesKeepsItsChip() throws {
    let msg = try insideMessage("Outlook formatting only")
    #expect(msg.attachments.count == 1)
    #expect(msg.attachments[0].isTNEF)
    #expect(msg.attachments[0].displayName == "winmail.dat")
}

@Test func tnefHandlesFilenameOnlyUnicodeFallbackAndDamagedInput() {
    func u16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
    func u32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8(v >> 24)] }
    func attr(_ level: UInt8, _ id: UInt32, _ data: [UInt8]) -> [UInt8] {
        let sum = UInt16(data.reduce(0) { ($0 + UInt32($1)) & 0xFFFF })
        return [level] + u32(id) + u32(UInt32(data.count)) + data + u16(sum)
    }
    // File 1: unicode long filename after a scalar MAPI property and a MIME tag.
    let uni = Array("Preventivo caffè.pdf\0".utf16).flatMap(u16)
    let uniPad = [UInt8](repeating: 0, count: (4 - uni.count % 4) % 4)
    let mime = Array("application/pdf\0".utf8)
    let mimePad = [UInt8](repeating: 0, count: (4 - mime.count % 4) % 4)
    let props = u32(3)
        + u16(0x0003) + u16(0x3705) + u32(1)                                       // PR_ATTACH_METHOD (PT_LONG)
        + u16(0x001F) + u16(0x3707) + u32(1) + u32(UInt32(uni.count)) + uni + uniPad   // PR_ATTACH_LONG_FILENAME (PT_UNICODE)
        + u16(0x001E) + u16(0x370E) + u32(1) + u32(UInt32(mime.count)) + mime + mimePad // PR_ATTACH_MIME_TAG
    var raw = u32(0x223E9F78) + u16(1)
        + attr(2, 0x00069002, [UInt8](repeating: 0, count: 14))
        + attr(2, 0x00018010, Array("PREVEN~1.PDF\0".utf8))
        + attr(2, 0x0006800F, Array("pdf-bytes".utf8))
        + attr(2, 0x00069005, props)
    // File 2: short 8.3 name only (no attAttachment).
    raw += attr(2, 0x00069002, [UInt8](repeating: 0, count: 14))
        + attr(2, 0x00018010, Array("NOTES.TXT\0".utf8))
        + attr(2, 0x0006800F, Array("hello".utf8))

    // Detected by filename even when MIME type is generic application/octet-stream.
    let b64 = Data(raw).base64EncodedString()
    let mail = """
    From: a@x\r
    Subject: Test\r
    Content-Type: multipart/mixed; boundary=b\r
    \r
    --b\r
    Content-Type: text/plain\r
    \r
    hi\r
    --b\r
    Content-Type: application/octet-stream; name="winmail.dat"\r
    Content-Disposition: attachment; filename="winmail.dat"\r
    Content-Transfer-Encoding: base64\r
    \r
    \(b64)\r
    --b--\r
    """
    let msg = ParsedMessage(data: Data(mail.utf8))
    #expect(msg.attachments.map(\.displayName) == ["Preventivo caffè.pdf", "NOTES.TXT"])
    #expect(msg.attachments[0].mimeType == "application/pdf")
    #expect(msg.attachments[0].decodedData() == Data("pdf-bytes".utf8))
    #expect(msg.attachments[1].decodedData() == Data("hello".utf8))

    // Damaged, empty, truncated, or wrong checksum: no files extracted.
    #expect(TNEF.extract(Data()).isEmpty)
    #expect(TNEF.extract(Data("not a tnef file".utf8)).isEmpty)
    #expect(TNEF.extract(Data(raw.prefix(raw.count - 3))).isEmpty)
    var badChecksum = raw
    badChecksum[badChecksum.count - 1] ^= 0xFF
    #expect(TNEF.extract(Data(badChecksum)).isEmpty)
}

@Test func signedAndEncryptedFromFixture() throws {
    let signed = try insideMessage("Signed: contract")
    #expect(signed.security == .signed)
    #expect(signed.plainText?.contains("The contract is approved.") == true)
    #expect(signed.attachments.isEmpty)   // smime.p7s is not listed as an attachment

    let enc = try insideMessage("Your statement (encrypted)")
    #expect(enc.security == .encrypted)
    #expect(enc.plainText == nil && enc.html == nil && enc.displayHTML == nil)
    #expect(enc.attachments.isEmpty)      // smime.p7m is not listed as an attachment

    // Exporting the encrypted email as .eml keeps the original raw bytes so Mail can open it.
    let (file, metas) = try insideFixture()
    let encMeta = try #require(metas.first { $0.subject.contains("encrypted") })
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mbv-enc-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let exported = try Exporter.export(file, [encMeta], to: tmp)
    let raw = try String(contentsOf: try #require(exported.first), encoding: .utf8)
    #expect(raw.contains("application/pkcs7-mime") && raw.contains("smime.p7m"))
}

@Test func pgpAndCombinedSecurityStates() {
    // PGP signed email with a real attachment alongside signature.asc.
    let pgpSigned = """
    From: alice@x\r
    Subject: PGP signed\r
    Content-Type: multipart/signed; protocol="application/pgp-signature"; boundary="s"\r
    \r
    --s\r
    Content-Type: multipart/mixed; boundary="m"\r
    \r
    --m\r
    Content-Type: text/plain\r
    \r
    Approved.\r
    --m\r
    Content-Type: application/pdf; name="doc.pdf"\r
    Content-Disposition: attachment; filename="doc.pdf"\r
    \r
    %PDF-1.4\r
    --m--\r
    --s\r
    Content-Type: application/pgp-signature; name="signature.asc"\r
    Content-Disposition: attachment; filename="signature.asc"\r
    \r
    -----BEGIN PGP SIGNATURE-----\r
    fake\r
    -----END PGP SIGNATURE-----\r
    --s--\r
    """
    let ps = ParsedMessage(data: Data(pgpSigned.utf8))
    #expect(ps.security == .signed)
    #expect(ps.plainText?.contains("Approved.") == true)
    #expect(ps.attachments.map(\.displayName) == ["doc.pdf"])   // signature.asc omitted, real PDF kept

    // PGP encrypted email: Version: 1 and encrypted.asc must not leak into body or attachments.
    let pgpEnc = """
    From: bob@x\r
    Subject: PGP encrypted\r
    Content-Type: multipart/encrypted; protocol="application/pgp-encrypted"; boundary="e"\r
    \r
    --e\r
    Content-Type: application/pgp-encrypted\r
    \r
    Version: 1\r
    --e\r
    Content-Type: application/octet-stream; name="encrypted.asc"\r
    Content-Disposition: inline; filename="encrypted.asc"\r
    \r
    -----BEGIN PGP MESSAGE-----\r
    secret\r
    -----END PGP MESSAGE-----\r
    --e--\r
    """
    let pe = ParsedMessage(data: Data(pgpEnc.utf8))
    #expect(pe.security == .encrypted)
    #expect(pe.plainText == nil && pe.attachments.isEmpty)

    // Signed and encrypted: encrypted notice wins.
    let both = """
    From: bank@x\r
    Subject: Both\r
    Content-Type: multipart/signed; protocol="application/pkcs7-signature"; boundary="b"\r
    \r
    --b\r
    Content-Type: application/pkcs7-mime; smime-type=enveloped-data; name="smime.p7m"\r
    \r
    ciphertext\r
    --b\r
    Content-Type: application/pkcs7-signature; name="smime.p7s"\r
    \r
    sig\r
    --b--\r
    """
    #expect(ParsedMessage(data: Data(both.utf8)).security == .encrypted)

    // Non-enveloped pkcs7-mime (certs-only) is not encrypted; plain mail is .none.
    let certs = "From: a@x\r\nContent-Type: application/pkcs7-mime; smime-type=certs-only\r\n\r\ndata\r\n"
    #expect(ParsedMessage(data: Data(certs.utf8)).security == .none)
    #expect(ParsedMessage(data: Data("From: a@x\r\n\r\nhello\r\n".utf8)).security == .none)
}
