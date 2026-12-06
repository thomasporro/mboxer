import Foundation
import Testing
@testable import MboxCore

/// Tests/Fixtures/charsets.mbox, written by make_charsets.py (S-069).
private func charsets() throws -> (MboxFile, [MessageMeta]) {
    let f = try MboxFile(url: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/charsets.mbox"))
    return (f, MboxScanner.scan(f.data))
}

@Test func subjectsAndNamesDecodeInEveryCharset() throws {
    let (_, m) = try charsets()
    #expect(m.map(\.subject) == [
        "Résumé für Zoë – 日本語", "Café crème", "会议纪要", "お知らせ", "Ñandú añejo, sin codificar", "café noir", "Don’t panic",
    ])
    #expect(m.map(\.from) == [
        "Zoë Müller <zoe@example.de>", "José García <jose@example.es>", "王喆 <wang@example.cn>", "山田 太郎 <yamada@example.jp>",
        "Íñigo Ñúñez <inigo@example.es>", "Bob <bob@example.com>", "“Quoted” Sender <q@example.com>",
    ])
    #expect(!m.contains { $0.failed })
}

@Test func attachmentNamesDecodeInIndexReaderAndSavedFile() throws {
    let (f, m) = try charsets()
    #expect(m.map(\.attachments) == [[], ["文件.pdf"], ["会议.txt"], ["請求書.pdf"], [], [], []])
    let names = m.map { ParsedMessage(data: f.rawMessage($0)).attachments.map(\.displayName) }
    #expect(names == [[], ["文件.pdf"], ["会议.txt"], ["請求書.pdf"], [], [], []])
}

@Test func bodiesDecodeWithLabelledAndMislabelledCharsets() throws {
    let (f, m) = try charsets()
    let text = m.map { ParsedMessage(data: f.rawMessage($0)).plainText ?? "" }
    #expect(text[2].contains("王喆：会议纪要见附件。"))     // labelled gb2312, written as GBK
    #expect(text[3].contains("お知らせです。"))
    #expect(text[5].contains("3 € café"))              // unknown charset: Windows Latin-1
    #expect(text[6].contains("It’s fine – really."))   // iso-8859-1 label, Windows bytes
}

@Test func unknownCharsetFallsBackToLatin1() {
    #expect(MIME.string(Data([0x63, 0x61, 0x66, 0xE9]), charset: "x-bogus") == "café")
    #expect(MIME.string(Data([0x81, 0x41]), charset: "nonsense") == "\u{81}A")   // a byte Windows-1252 leaves undefined
}
