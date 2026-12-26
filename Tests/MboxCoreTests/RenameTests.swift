import Foundation
import Testing
@testable import MboxCore

/// S-139: the first run as Mboxer keeps MboxViewer's indexes and settings.
@Test func renameMovesIndexesAndCopiesSettingsOnce() throws {
    let fm = FileManager.default
    let support = fm.temporaryDirectory.appendingPathComponent("rename-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: support) }
    let index = support.appendingPathComponent("MboxViewer/Indexes/a.index")
    try fm.createDirectory(at: index.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("x".utf8).write(to: index)

    // Preferences are saved by another process, in the real home folder whatever TestEnvironment says, and their empty files
    // stay. One name per checkout, not per run, so they don't pile up.
    let id = Array(#filePath.utf8).withUnsafeBytes { String(IndexStore.fnv($0), radix: 16) }, from = "test.mboxviewer.\(id)", to = "test.mboxer.\(id)"
    func set(_ key: String, _ value: Any?, _ domain: String) {
        CFPreferencesSetAppValue(key as CFString, value.map { $0 as AnyObject }, domain as CFString)
        CFPreferencesAppSynchronize(domain as CFString)
    }
    func get(_ key: String, _ domain: String) -> Any? { CFPreferencesCopyAppValue(key as CFString, domain as CFString) }
    func clear() { for k in ["lastMailboxPath", "spotlightIndexed"] { set(k, nil, from); set(k, nil, to) } }
    clear()   // what a stopped run left
    defer { clear() }
    set("lastMailboxPath", "/a.mbox", from)
    set("spotlightIndexed", ["/a.mbox": "1"], from)

    Rename.migrate(support: support, from: from, to: to)
    #expect(fm.fileExists(atPath: support.appendingPathComponent("Mboxer/Indexes/a.index").path))
    #expect(!fm.fileExists(atPath: index.path))
    #expect(get("lastMailboxPath", to) as? String == "/a.mbox")
    #expect(get("spotlightIndexed", to) == nil)   // the new app adds its own Spotlight items

    set("lastMailboxPath", "/b.mbox", to)   // later runs never copy over the new settings
    Rename.migrate(support: support, from: from, to: to)
    #expect(get("lastMailboxPath", to) as? String == "/b.mbox")
}
