import Foundation

/// The `mbox` commands as an MCP server over stdin and stdout (JSON-RPC, one message per line), for clients without a
/// shell (Claude Desktop). Tools are the commands with `_` for spaces (`saved_add`) and return the same short text.
///   claude mcp add --scope user mbox -- /Applications/Mboxer.app/Contents/Helpers/mbox mcp
enum MCP {
    static func serve(prefs: Prefs) {
        while let line = readLine(strippingNewline: true) {
            guard let reply = handle(line, prefs: prefs) else { continue }
            print(reply)
            fflush(stdout)
        }
    }

    /// The reply to one message; nil for notifications.
    static func handle(_ line: String, prefs: Prefs) -> String? {
        guard let data = line.data(using: .utf8),
              let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = message["id"] else { return nil }
        let params = message["params"] as? [String: Any] ?? [:]
        var reply: [String: Any] = ["jsonrpc": "2.0", "id": id]
        switch message["method"] as? String ?? "" {
        case "initialize":
            reply["result"] = [
                "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": "mbox", "version": CLI.version],
                "instructions": "Read the user's mailboxes (mbox files). Message ids are numbers from search. Results are tab-separated and cut to save tokens; notes in [ ] say how to get more.",
            ]
        case "ping":
            reply["result"] = [String: Any]()
        case "tools/list":
            reply["result"] = ["tools": Commands.all.map(tool)]
        case "tools/call":
            reply["result"] = call(params, prefs: prefs)
        case let method:
            reply["error"] = ["code": -32601, "message": "unknown method \(method)"]
        }
        return JSONText.string(reply)
    }

    static func tool(_ c: Command) -> [String: Any] {
        var t = CLI.schema(c)
        t["name"] = c.name.replacingOccurrences(of: " ", with: "_")
        t["annotations"] = ["readOnlyHint": c.readOnly, "destructiveHint": c.destructive, "openWorldHint": false]
        t["readOnly"] = nil
        t["destructive"] = nil
        return t
    }

    static func call(_ params: [String: Any], prefs: Prefs) -> [String: Any] {
        let name = (params["name"] as? String ?? "").replacingOccurrences(of: "_", with: " ")
        guard let c = Commands.all.first(where: { $0.name == name }) else {
            return ["content": [["type": "text", "text": "unknown tool \(name)"]], "isError": true]
        }
        var notes: [String] = []   // on the command line they go to stderr; an agent needs this one to trust "no results"
        let r = CLI.run(argv(c, params["arguments"] as? [String: Any] ?? [:]), prefs: prefs, note: { if $0.hasSuffix(Box.headersOnly) { notes.append($0) } })
        let text = r.code == 0 ? r.out : (r.err ?? r.out)
        return ["content": ([text] + notes).map { ["type": "text", "text": $0] }, "isError": r.code != 0]
    }

    /// Tool arguments as command-line words: positionals in order, then --name value.
    static func argv(_ c: Command, _ args: [String: Any]) -> [String] {
        func text(_ v: Any) -> String {
            if let a = v as? [Any] { return a.map { "\($0)" }.joined(separator: " ") }
            if let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            return "\(v)"
        }
        var words = c.name.split(separator: " ").map(String.init)
        for p in c.params where p.positional {
            if let v = args[p.name] { words.append(text(v)) }
        }
        for (k, v) in args where !(c.params.first { $0.name == k }?.positional ?? false) {
            if let b = v as? NSNumber, CFGetTypeID(b) == CFBooleanGetTypeID() {
                if b.boolValue { words.append("--\(k)") }
            } else {
                words += ["--\(k)", text(v)]
            }
        }
        return words
    }
}
