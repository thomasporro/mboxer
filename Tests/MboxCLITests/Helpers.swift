import Foundation
import Testing
@testable import MboxCLI
import MboxCore

// Helpers for the `mbox` tests: run it against the fixture mailboxes, with preferences in memory (never the user's).

let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures")

func mbox(_ words: String..., box: String = "sample.mbox", prefs: Prefs = MemoryPrefs(), opened: ((URL) -> Void)? = nil) -> CLI.Result {
    CLI.run(["--box", fixtures.appendingPathComponent(box).path] + words, env: [:], prefs: prefs,
            openURL: { opened?($0) })
}

func json(_ r: CLI.Result) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [String: Any])
}
