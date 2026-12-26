import Foundation
import Testing
@testable import MboxCLI
import MboxCore

// S-053: search, count, stats, labels, people, info, boxes.

@Test func searchPrintsShortRowsNewestFirst() {
    let r = mbox("search", "--limit", "3")
    #expect(r.code == 0)
    let lines = r.out.split(separator: "\n").map(String.init)
    #expect(lines[0] == "# 10 messages, 1-3; more: --offset 3")
    #expect(lines[1] == "id\tdate\tfrom\tsubject")
    #expect(lines[2] == "6\t2026-12-05\tMe\tCena sabato?")
    #expect(lines.count == 5)
}

@Test func searchUsesGmailQueriesAndBodyText() throws {
    #expect(mbox("search", "from:anna").out.contains("Preventivo cucina"))
    // "stasera" is only in a message body: found through the body index.
    let r = try json(mbox("search", "stasera", "--json"))
    #expect(r["total"] as? Int == 1)
    #expect(mbox("search", "stasera", "--no-body").out.contains("0 messages"))
    #expect(mbox("search", "--label", "lavoro").out.contains("# 2 messages"))   // label names match without case
}

@Test func searchColumnsThreadsAndPaging() throws {
    let r = mbox("search", "cucina", "--threads")
    #expect(r.out.contains("id\tdate\tfrom\tsubject\tn"))
    #expect(r.out.contains("\t3\n") || r.out.hasSuffix("\t3"))
    let page = try json(mbox("search", "--limit", "4", "--offset", "4", "--json"))
    #expect(page["nextOffset"] as? Int == 8)
    #expect(mbox("search", "--cols", "id,addr,snippet", "from:anna", "--limit", "1").out.contains("anna@example.com\tPerfetto"))
    #expect(mbox("search", "--cols", "id,nope").code == 2)
}

@Test func countStatsLabelsPeopleInfo() {
    #expect(mbox("count", "cucina").out.hasPrefix("all\t3"))
    #expect(mbox("stats", "--by", "year").out.contains("2025\t1\n2026\t9"))
    #expect(mbox("stats", "--by", "domain", "--limit", "1").out.contains("example.com\t5"))
    #expect(mbox("labels").out.contains("Aperto\t7"))
    #expect(mbox("people", "anna").out.contains("Anna Rossi\tanna@example.com\t2\t1"))
    #expect(mbox("count", "person:anna").out == mbox("count", "from:anna@example.com OR to:anna@example.com").out)   // S-104
    #expect(mbox("info").out.contains("messages\t10"))
}

@Test func boxDefaultsToEnvThenLastOpened() {
    let path = fixtures.appendingPathComponent("sample.mbox").path
    #expect(CLI.run(["info"], env: ["MBOX": path], prefs: MemoryPrefs()).out.contains("name\tsample"))
    let prefs = MemoryPrefs(["lastMailboxPath": path, "recentMailboxes": [path]])
    #expect(CLI.run(["info"], env: [:], prefs: prefs).out.contains("name\tsample"))
    #expect(CLI.run(["--box", "sample", "info"], env: [:], prefs: prefs).code == 0)   // a recent mailbox by name
    #expect(CLI.run(["boxes"], env: [:], prefs: prefs).out.contains("*sample\t"))
}

/// Without a text index only headers are searched, and the answer says so: to people on stderr, to agents over MCP.
@Test func searchWithoutATextIndexSaysSo() throws {
    let tool = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../.build/debug/mbox").standardized
    try #require(FileManager.default.isExecutableFile(atPath: tool.path))
    func run(_ args: [String], _ input: String = "") throws -> (out: String, err: String) {
        let p = Process(), i = Pipe(), o = Pipe(), e = Pipe()
        p.executableURL = tool
        p.arguments = args
        p.environment = ProcessInfo.processInfo.environment.merging(["MBOXER_INDEX_DIR": "/dev/null/no-such-folder", "MBOX": fixtures.appendingPathComponent("sample.mbox").path]) { $1 }
        (p.standardInput, p.standardOutput, p.standardError) = (i, o, e)
        try p.run()
        try i.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try i.fileHandleForWriting.close()
        let out = o.fileHandleForReading.readDataToEndOfFile(), err = e.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self))
    }
    #expect(try run(["search", "invoice"]).err.contains("only headers were searched"))
    #expect(try !run(["search", "from:anna"]).err.contains("only headers were searched"))   // no plain words: nothing missed
    let call = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"search","arguments":{"query":"invoice"}}}"#
    #expect(try run(["mcp"], call + "\n").out.contains("only headers were searched"))
}
