import Foundation
import Testing
@testable import MboxCLI
import MboxCore

// S-056: help, errors and exit codes, and the MCP server.

@Test func errorsSayWhatToRunAndUseExitCodes() throws {
    let missing = mbox("show", "99")
    #expect(missing.code == 3)
    #expect(missing.err?.contains("mbox search") == true)
    #expect(mbox("show", "x").code == 2)
    #expect(mbox("nope").code == 2)
    #expect(mbox("search", "--bogus").code == 2)
    let j = try json(mbox("show", "99", "--json"))
    #expect((j["error"] as? [String: Any])?["code"] as? String == "not_found")
    #expect(CLI.run(["info"], env: [:], prefs: MemoryPrefs()).code == 2)   // no mailbox anywhere
}

@Test func helpListsEveryCommandAndMCPServesThem() throws {
    let help = mbox("help").out
    for c in Commands.all { #expect(help.contains("  " + c.name + " ")) }
    #expect(mbox("help", "show").out.contains("Example: mbox show"))
    let list = try #require(MCP.handle(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#, prefs: MemoryPrefs()))
    #expect(list.contains("\"name\":\"saved_rm\"") && list.contains("\"destructiveHint\":true"))
    let path = fixtures.appendingPathComponent("sample.mbox").path
    let call = #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"search","arguments":{"query":"from:anna","limit":1,"box":"\#(path)"}}}"#
    let reply = try #require(MCP.handle(call, prefs: MemoryPrefs()))
    #expect(reply.contains("Re: Preventivo cucina") && reply.contains("\"isError\":false"))
}
