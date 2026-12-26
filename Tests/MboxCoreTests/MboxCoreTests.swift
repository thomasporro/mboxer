import Foundation
import Testing
@testable import MboxCore

@Test func gmailBrokenFoldedLabels() {
    let h = MIME.parseHeaders("X-Gmail-Labels: =?UTF-8?Q?Posta_in_arrivo,Importanti,Ape?=\r\n=?UTF-8?Q?rto,Categoria:_Forum,MyMercat=C3=B2?=\r\nDelivered-To: a@b.c\r\n")
    #expect(h.count == 2)
    #expect(MIME.parseLabels(h[0].value) == ["Posta in arrivo", "Importanti", "Aperto", "Categoria: Forum", "MyMercatò"])
}

@Test func plainFoldedLabels() {
    let h = MIME.parseHeaders("X-Gmail-Labels: Posta in arrivo,Categoria:\r\n Aggiornamenti,Nova\r\n")
    #expect(MIME.parseLabels(h[0].value) == ["Posta in arrivo", "Categoria: Aggiornamenti", "Nova"])
}

@Test func encodedWordSplitInsideCharacter() {
    #expect(MIME.decodeWords("=?UTF-8?Q?Mercat=C3?= =?UTF-8?Q?=B2?= ok") == "Mercatò ok")
    #expect(MIME.decodeWords("=?iso-8859-1?B?Y2l17A==?=") == "ciuì")
}

@Test func scanMultipartAndExport() throws {
    let mbox = """
    From 1@xxx Tue Sep 01 14:59:05 +0000 2026\r
    From: =?UTF-8?Q?J=C3=B6?= <j@x.y>\r
    Subject: one\r
    Date: Tue, 1 Sep 2026 14:59:05 +0000\r
    Content-Type: multipart/mixed; boundary="b1"\r
    \r
    --b1\r
    Content-Type: text/plain; charset=utf-8\r
    Content-Transfer-Encoding: quoted-printable\r
    \r
    caff=C3=A8 =\r
    lungo\r
    >From the start\r
    --b1\r
    Content-Type: application/pdf; name*=utf-8''f%C3%B6.pdf\r
    Content-Transfer-Encoding: base64\r
    \r
    aGVsbG8=\r
    --b1--\r
    \r
    From 2@xxx Wed Sep 02 10:00:00 +0000 2026\r
    Subject: two\r
    \r
    body\r
    """
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("t-\(UUID()).mbox")
    try Data(mbox.utf8).write(to: url)
    let f = try MboxFile(url: url)
    let ms = MboxScanner.scan(f.data)
    #expect(ms.count == 2)
    #expect(ms[0].from == "Jö <j@x.y>")
    #expect(ms[1].date != nil)  // falls back to the From_ line date
    let msg = ParsedMessage(data: f.rawMessage(ms[0]))
    #expect(msg.plainText == "caffè lungo\r\nFrom the start")
    #expect(msg.attachments.first?.filename == "fö.pdf")
    #expect(msg.attachments.first?.decodedData() == Data("hello".utf8))
    #expect(ms.count { MboxSearch.fold(ParsedMessage(data: f.rawMessage($0)).searchText).contains("caffe") } == 1)
    #expect(!String(decoding: f.rawMessage(ms[0]), as: UTF8.self).hasSuffix("\r\n\r\n"))
}

@Test func attachmentBytesPointIntoTheMappedFile() throws {
    let mbox = "From 1@x Tue Sep 01 14:59:05 +0000 2026\nContent-Type: multipart/mixed; boundary=b\n\n--b\nContent-Type: text/plain\n\nhi\n--b\nContent-Type: application/pdf; name=\"x.pdf\"\nContent-Transfer-Encoding: base64\n\naGVsbG8=\n--b--\n"
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("m-\(UUID()).mbox")
    try Data(mbox.utf8).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let f = try MboxFile(url: url)
    let msg = ParsedMessage(data: f.rawMessage(MboxScanner.scan(f.data)[0]))
    let att = try #require(msg.attachments.first)
    #expect(att.decodedData() == Data("hello".utf8))
    #expect(msg.plainText == "hi")
    let file = f.data.withUnsafeBytes { UInt(bitPattern: $0.baseAddress!) ..< UInt(bitPattern: $0.baseAddress! + $0.count) }
    #expect(att.body.withUnsafeBytes { file.contains(UInt(bitPattern: $0.baseAddress!)) })   // a slice of the map, not a copy
}

@Test func slicedScanFindsEveryMessageOnce() {
    // S-144: messages are found in slices on all cores; a "\nFrom " across a slice edge counts once, in order.
    let one = "From a@x Tue Sep 01 14:59:05 +0000 2026\nSubject: one\nContent-Type: application/pdf; name=\"a.pdf\"\n\nFrom here on\n"
    let two = "From b@x Wed Sep 02 10:00:00 +0000 2026\nSubject: two\nContent-Disposition: attachment; filename=\"b.txt\"\n\nbody\n"
    let data = Data((one + two + one.replacingOccurrences(of: "one", with: "three")).utf8)
    let whole = MboxScanner.scan(data)
    #expect(whole.map(\.subject) == ["one", "two", "three"])
    #expect(whole.map(\.attachments) == [["a.pdf"], ["b.txt"], ["a.pdf"]])
    for size in 1 ... data.count { #expect(MboxScanner.scan(data, sliceBytes: size) == whole) }
}
