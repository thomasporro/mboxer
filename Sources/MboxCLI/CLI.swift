import Foundation
import MboxCore

/// Entry point: parses the words, runs one command, prints text (or --json) and returns the exit code.
///   mbox help                  every command on one line each
///   mbox search from:anna      run one command
///   mbox mcp                   the same commands as an MCP server on stdin and stdout
/// Exit codes: 0 ok, 1 error, 2 usage, 3 not found.
public enum CLI {
    public struct Result: Equatable {
        public var out: String
        public var err: String?
        public var code: Int32
    }

    public static func main(_ argv: [String]) -> Int32 {
        Rename.migrate()
        if argv.first == "mcp" {
            MCP.serve(prefs: AppPrefs())
            return 0
        }
        let r = run(argv, prefs: AppPrefs(), note: { stderr($0) })
        if !r.out.isEmpty { print(r.out) }
        if let e = r.err { stderr(e) }
        return r.code
    }

    static func stderr(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

    public static func openWithSystem(_ url: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = [url.absoluteString]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw CLIError.invalid("Mboxer did not open the link. Install the app (it registers mboxer://) and try again")
        }
    }

    public static func run(_ argv: [String], env: [String: String] = ProcessInfo.processInfo.environment, prefs: Prefs,
                           note: @escaping (String) -> Void = { _ in }, openURL: @escaping (URL) throws -> Void = openWithSystem) -> Result {
        var words = argv
        let json = words.contains("--json")
        words.removeAll { $0 == "--json" }
        do {
            var box: String?
            if let i = words.firstIndex(of: "--box") {
                guard i + 1 < words.count else { throw CLIError.usage("--box needs a path or a name from `mbox boxes`") }
                box = words[i + 1]
                words.removeSubrange(i ... i + 1)
            } else if let i = words.firstIndex(where: { $0.hasPrefix("--box=") }) {
                box = String(words[i].dropFirst(6))
                words.remove(at: i)
            }
            guard let first = words.first else { return Result(out: help(), err: nil, code: 0) }
            switch first {
            case "help", "--help", "-h":
                let name = words.dropFirst().joined(separator: " ")
                if json { return Result(out: JSONText.string(["commands": Commands.all.map(schema)]), err: nil, code: 0) }
                if name.isEmpty { return Result(out: help(), err: nil, code: 0) }
                guard let c = Commands.all.first(where: { $0.name == name }) else {
                    throw CLIError.usage("no command \"\(name)\". Run `mbox help`")
                }
                return Result(out: usage(c), err: nil, code: 0)
            case "--version", "version":
                return Result(out: json ? JSONText.string(["version": version]) : "mbox \(version)", err: nil, code: 0)
            default: break
            }
            if words == ["saved"] { words = ["saved", "list"] }
            guard let command = Commands.all
                .filter({ words.starts(with: $0.name.split(separator: " ").map(String.init)) })
                .max(by: { $0.name.count < $1.name.count }) else {
                throw CLIError.usage("unknown command \"\(words.prefix(2).joined(separator: " "))\". Run `mbox help`")
            }
            let rest = Array(words.dropFirst(command.name.split(separator: " ").count))
            if rest.contains("--help") || rest.contains("-h") { return Result(out: usage(command), err: nil, code: 0) }
            let args = try parse(rest, for: command)
            let ctx = Context(boxArg: box, env: env, prefs: prefs, note: note, openURL: openURL)
            let out = try command.run(args, ctx)
            return Result(out: json ? JSONText.string(out.json) : out.text, err: nil, code: 0)
        } catch let e as CLIError {
            if json { return Result(out: JSONText.string(["ok": false, "error": ["code": e.code, "message": e.message]]), err: nil, code: e.exit) }
            return Result(out: "", err: "mbox: " + e.message, code: e.exit)
        } catch {
            let e = CLIError.invalid(error.localizedDescription)
            if json { return Result(out: JSONText.string(["ok": false, "error": ["code": e.code, "message": e.message]]), err: nil, code: 1) }
            return Result(out: "", err: "mbox: " + e.message, code: 1)
        }
    }

    /// --name value, --name=value, --flag, and positional words, checked against the command's params.
    static func parse(_ words: [String], for c: Command) throws -> Args {
        var a = Args()
        var positional = c.params.filter(\.positional)
        var i = 0
        while i < words.count {
            let w = words[i]
            if w.hasPrefix("--"), w.count > 2 {
                var name = String(w.dropFirst(2))
                var inline: String?
                if let eq = name.firstIndex(of: "=") {
                    inline = String(name[name.index(after: eq)...])
                    name = String(name[..<eq])
                }
                if name == "yes", c.destructive { a.values["yes"] = "true"; i += 1; continue }
                guard let p = c.params.first(where: { $0.name == name }) else {
                    throw CLIError.usage("\(c.name) has no option --\(name). Run `mbox help \(c.name)`")
                }
                if p.kind == .boolean {
                    let v = (inline ?? "true").lowercased()
                    guard ["true", "false", "yes", "no", "1", "0"].contains(v) else { throw CLIError.usage("--\(name) is a switch: give it alone") }
                    a.values[name] = ["true", "yes", "1"].contains(v) ? "true" : "false"
                    i += 1
                    continue
                }
                guard let v = inline ?? (i + 1 < words.count ? words[i + 1] : nil) else {
                    throw CLIError.usage("--\(name) needs a value. Example: \(c.example)")
                }
                if p.rest { a.lists[name, default: []].append(v) }
                a.values[name] = p.rest ? a.lists[name]!.joined(separator: " ") : v
                i += inline == nil ? 2 : 1
            } else {
                guard let p = positional.first else {
                    throw CLIError.usage("unexpected \"\(w)\". Run `mbox help \(c.name)`")
                }
                if p.rest {
                    a.lists[p.name, default: []].append(w)
                    a.values[p.name] = a.lists[p.name]!.joined(separator: " ")
                } else {
                    a.values[p.name] = w
                    positional.removeFirst()
                }
                i += 1
            }
        }
        for p in c.params where p.required && a.string(p.name) == nil {
            throw CLIError.usage("missing \(p.positional ? "<\(p.name)>" : "--\(p.name)"). Example: \(c.example)")
        }
        for p in c.params where p.kind == .integer {
            if let v = a.values[p.name], Int(v) == nil { throw CLIError.usage("\(p.positional ? p.name : "--" + p.name) must be a number, not \"\(v)\"") }
        }
        return a
    }

    // MARK: Help

    static let queryHelp = """
    Query: words match sender, recipients, subject, attachment names and text; "exact phrase" -exclude OR
      from: to: cc: subject: label: in:inbox|sent|trash|spam is:unread|read|starred|important has:attachment
      filename:pdf type:pdf|document|spreadsheet|presentation|text list:<List-Id> larger:5M smaller:
      after:2024/01/31 before: older_than:1y newer_than:7d
      person:"Mario Rossi" (from or to any of their addresses; from: stays one address)
    """

    static func help() -> String {
        let width = (Commands.all.map(\.name.count).max() ?? 0) + 2
        var lines = ["mbox: read mailboxes (mbox, Gmail Takeout, Apple Mail, Thunderbird). Never changes them.",
                     "Mailbox: --box <path|name> (else $MBOX, else the one last opened in Mboxer). Ids are numbers from search.",
                     "Output: tab-separated, cut to save tokens (notes in [ ] say how to get more). --json for JSON.", ""]
        lines += Commands.all.map { "  " + $0.name.padding(toLength: width, withPad: " ", startingAt: 0) + $0.summary }
        lines += ["", queryHelp, "One command: mbox help <command>. Exit: 0 ok, 1 error, 2 usage, 3 not found."]
        return lines.joined(separator: "\n")
    }

    static func usage(_ c: Command) -> String {
        let shown = c.params.map { p -> String in
            let s = p.positional ? "<\(p.name)\(p.rest ? "..." : "")>" : p.kind == .boolean ? "--\(p.name)" : "--\(p.name) <\(p.kind == .integer ? "n" : "text")>"
            return p.required ? s : "[\(s)]"
        }
        var lines = [c.summary, "", "  mbox \(c.name) " + shown.joined(separator: " ") + (c.destructive ? " [--yes]" : "")]
        for p in c.params {
            lines.append("  " + (p.positional ? p.name : "--" + p.name).padding(toLength: 12, withPad: " ", startingAt: 0) + p.help)
        }
        if c.destructive { lines.append("  --yes       do it; without --yes it only shows what it would change") }
        lines += ["", "Example: \(c.example)"]
        if c.params.contains(where: { $0.name == "query" }) { lines += ["", queryHelp] }
        return lines.joined(separator: "\n")
    }

    static func schema(_ c: Command) -> [String: Any] {
        var properties: [String: Any] = ["box": ["type": "string", "description": "mailbox path or name (default: the one last opened)"]]
        for p in c.params {
            properties[p.name] = ["type": p.kind.rawValue, "description": p.help]
        }
        if c.destructive { properties["yes"] = ["type": "boolean", "description": "do it; without yes it only shows what it would change"] }
        return ["name": c.name, "description": c.summary + " Example: " + c.example, "readOnly": c.readOnly, "destructive": c.destructive,
                "inputSchema": ["type": "object", "properties": properties, "required": c.params.filter(\.required).map(\.name)]]
    }

    /// The app's version when run from inside Mboxer.app (Contents/Helpers/mbox), else "dev".
    static var version: String {
        var size: UInt32 = 0
        _NSGetExecutablePath(nil, &size)
        var buffer = [CChar](repeating: 0, count: Int(size))
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return "dev" }
        let exe = URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath()
        let plist = exe.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
        return NSDictionary(contentsOf: plist)?["CFBundleShortVersionString"] as? String ?? "dev"
    }
}

enum JSONText {
    static func string(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let d = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
        return String(decoding: d, as: UTF8.self)
    }
}
