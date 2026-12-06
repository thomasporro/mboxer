import Foundation
import Testing
@testable import MboxCore

/// The index scanner (`MboxScanner.attachmentNames`, fast, byte level) and the MIME parser (`MimePart.filename`) read
/// attachment names separately; this keeps them in step on every fixture (S-063 and S-069 each fixed a drift).
@Test(arguments: ["sample.mbox", "inside.mbox", "plain.mbox", "charsets.mbox", "attachtext.mbox", "Archive.mbox/mbox"])
func scannerAndParserAgreeOnAttachmentNames(_ name: String) throws {
    let f = try MboxFile(url: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Fixtures/" + name))
    for m in MboxScanner.scan(f.data) where !m.failed {
        let parsed = ParsedMessage(data: f.rawMessage(m))
        // Known differences, by design: the parser opens winmail.dat into its files (S-048) and shows S/MIME parts as a
        // badge, not attachments (S-049); the scanner lists them as stored.
        let scanned = Set(m.attachments.filter { !["smime.p7s", "smime.p7m"].contains($0.lowercased()) })
        if scanned.contains(where: { $0.lowercased() == "winmail.dat" }) { continue }
        let names = Set(parsed.allAttachments.compactMap(\.filename))
        #expect(scanned == names, "\(name) #\(m.id) \(m.subject)")
    }
}
