import Foundation
import Testing
@testable import MboxCLI
import MboxCore

// S-055: saved searches, export, save, and the link that shows a result in the app.

@Test func savedSearchesAddRunRenameAndDeleteOnlyWithYes() throws {
    let prefs = MemoryPrefs()
    #expect(mbox("saved", "add", "--name", "Kitchen", "--query", "cucina", prefs: prefs).out.hasPrefix("saved "))
    #expect(mbox("saved", "add", "--name", "Again", "--query", "cucina", prefs: prefs).out.hasPrefix("already saved"))
    #expect(mbox("saved", prefs: prefs).out.contains("Kitchen\tcucina"))
    #expect(mbox("saved", "run", "kitchen", prefs: prefs).out.contains("# 3 messages"))
    #expect(mbox("saved", "rename", "Kitchen", "--name", "Cucina", prefs: prefs).code == 0)
    #expect(mbox("saved", "rm", "Cucina", prefs: prefs).out.hasPrefix("would delete"))
    #expect(prefs.savedSearches.count == 1)
    #expect(mbox("saved", "rm", "Cucina", "--yes", prefs: prefs).out.hasPrefix("deleted"))
    #expect(prefs.savedSearches.isEmpty)
}

@Test func exportWritesMboxAndEmlWithoutOverwriting() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mbox-cli-\(UUID().uuidString.prefix(8))")
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("kitchen.mbox")
    #expect(mbox("export", "--query", "cucina", "--to", file.path).out.hasPrefix("3 messages"))
    let copy = try MboxFile(url: file)
    #expect(MboxScanner.scan(copy.data).map(\.subject) == ["Preventivo cucina", "Re: Preventivo cucina", "Re: Preventivo cucina"])
    #expect(mbox("export", "0", "--to", file.path).code == 1)   // exists
    #expect(mbox("export", "0", "1", "--to", dir.path).out.split(separator: "\n").count == 2)
    #expect(mbox("save", "0", "--to", dir.path, box: "inside.mbox").out.contains("Quote 2026-11.pdf"))
}

@Test func openSendsTheAppLink() throws {
    var sent: URL?
    #expect(mbox("open", "4", "--query", "fattura", opened: { sent = $0 }).code == 0)
    let parts = try #require(sent.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) })
    #expect(parts.scheme == "mboxer" && parts.host == "open")
    #expect(parts.queryItems?.first { $0.name == "id" }?.value == "4")
    #expect(parts.queryItems?.first { $0.name == "q" }?.value == "fattura")
}

/// Saved searches that can't be read load as an empty list: they are kept aside before the next save replaces them.
@Test func unreadableSavedSearchesAreKept() {
    let prefs = MemoryPrefs(["savedSearches": Data("{broken".utf8)])
    for name in ["One", "Two"] { #expect(mbox("saved", "add", "--name", name, "--query", name, prefs: prefs).code == 0) }
    #expect(prefs.savedSearches.map(\.name) == ["One", "Two"])
    #expect(prefs.store[SavedSearchStore.unreadableKey] as? Data == Data("{broken".utf8))
}
