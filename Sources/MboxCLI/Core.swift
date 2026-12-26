import Foundation
import MboxCore

// The `mbox` command line: one table of commands (Commands*.swift) that the CLI, its help and the MCP server all read.
// Built for agents: the default output is the fewest tokens that answer the question (tab-separated rows, short dates,
// sender names, bodies without quoted history), `--json` is one JSON object. Never writes the mailbox.

/// An error with a stable code, a message that says what to run next, and the exit code.
public struct CLIError: Error, Equatable {
    public let code: String
    public let message: String
    public let exit: Int32

    static func usage(_ m: String) -> CLIError { CLIError(code: "usage", message: m, exit: 2) }
    static func notFound(_ m: String) -> CLIError { CLIError(code: "not_found", message: m, exit: 3) }
    static func invalid(_ m: String) -> CLIError { CLIError(code: "invalid", message: m, exit: 1) }
}

/// What a command prints: `text` by default, `json` with --json.
public struct Output {
    public var text: String
    public var json: Any
}

struct Param {
    enum Kind: String { case string, integer, boolean }
    var name: String
    var kind: Kind = .string
    /// Given without its --name: `show 1832`.
    var positional = false
    /// Takes every remaining word: `search from:anna invoice` (also several ids).
    var rest = false
    var required = false
    var help: String
}

struct Command {
    var name: String
    var summary: String
    var params: [Param] = []
    var example: String
    /// Writes nothing anywhere (agents may run it without asking).
    var readOnly = true
    /// Removes something. Without --yes it only reports what it would do.
    var destructive = false
    var run: (Args, Context) throws -> Output
}

struct Args {
    var values: [String: String] = [:]
    var lists: [String: [String]] = [:]

    func string(_ name: String) -> String? { values[name].flatMap { $0.isEmpty ? nil : $0 } }
    func list(_ name: String) -> [String] { lists[name] ?? [] }
    func flag(_ name: String) -> Bool { values[name] == "true" }
    var yes: Bool { flag("yes") }

    func required(_ name: String, example: String) throws -> String {
        guard let v = string(name) else { throw CLIError.usage("missing \(name). Example: \(example)") }
        return v
    }

    func int(_ name: String, default fallback: Int) throws -> Int {
        guard let raw = values[name] else { return fallback }
        guard let v = Int(raw), v >= 0 else { throw CLIError.usage("--\(name) must be a whole number, not \"\(raw)\"") }
        return v
    }
}

/// Where preferences come from: the app's (`local.mboxer`) or, in tests, memory.
public protocol Prefs: AnyObject {
    func value(_ key: String) -> Any?
    func set(_ key: String, _ value: Any?)
}

/// Mboxer's preferences, read and written like `defaults` does, so the CLI sees the app's recent mailboxes and saved
/// searches (and works whether or not it runs from inside the app bundle).
public final class AppPrefs: Prefs {
    let app = "local.mboxer" as CFString
    public init() {}
    public func value(_ key: String) -> Any? { CFPreferencesCopyAppValue(key as CFString, app) }
    public func set(_ key: String, _ value: Any?) {
        CFPreferencesSetAppValue(key as CFString, value.map { $0 as AnyObject }, app)
        CFPreferencesAppSynchronize(app)
    }
}

public final class MemoryPrefs: Prefs {
    public var store: [String: Any]
    public init(_ store: [String: Any] = [:]) { self.store = store }
    public func value(_ key: String) -> Any? { store[key] }
    public func set(_ key: String, _ value: Any?) { store[key] = value }
}

extension Prefs {
    /// Mailboxes opened in the app, newest first (what the user opened: an Apple Mail folder, not the file in it).
    var recentPaths: [String] {
        value("recentMailboxes") as? [String] ?? (value("lastMailboxPath") as? String).map { [$0] } ?? []
    }
    var lastPath: String? { value("lastMailboxPath") as? String }
    var savedSearches: [SavedSearch] { SavedSearchStore.decode(value("savedSearches") as? Data) }
    func setSavedSearches(_ items: [SavedSearch]) {
        if let lost = SavedSearchStore.unreadable(value("savedSearches") as? Data) { set(SavedSearchStore.unreadableKey, lost) }
        set("savedSearches", SavedSearchStore.encode(items))
    }
}

/// One run of a command: which mailbox (opened on first use), preferences and where notes go.
final class Context {
    let boxArg: String?
    let env: [String: String]
    let prefs: Prefs
    let note: (String) -> Void
    /// Runs `/usr/bin/open` (replaced in tests).
    let openURL: (URL) throws -> Void
    private var opened: Box?

    init(boxArg: String?, env: [String: String], prefs: Prefs, note: @escaping (String) -> Void, openURL: @escaping (URL) throws -> Void) {
        self.boxArg = boxArg
        self.env = env
        self.prefs = prefs
        self.note = note
        self.openURL = openURL
    }

    func box() throws -> Box {
        if let opened { return opened }
        let b = try Box.open(try boxURL(), note: note)
        opened = b
        return b
    }

    /// --box (a path, or the name of a recent mailbox), then $MBOX, then the mailbox last opened in the app.
    func boxURL() throws -> URL {
        let fm = FileManager.default
        if let arg = boxArg {
            let path = (arg as NSString).expandingTildeInPath
            if fm.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
            let recent = prefs.recentPaths.filter { fm.fileExists(atPath: $0) }
            let key = arg.lowercased()
            let exact = recent.filter { Box.name(of: $0).lowercased() == key }
            let partial = recent.filter { Box.name(of: $0).lowercased().contains(key) }
            if let p = exact.first ?? (partial.count == 1 ? partial.first : nil) { return URL(fileURLWithPath: p) }
            throw CLIError.notFound("no mailbox \"\(arg)\". Give a path, or a name from `mbox boxes`")
        }
        if let p = env["MBOX"], !p.isEmpty { return URL(fileURLWithPath: (p as NSString).expandingTildeInPath) }
        if let p = prefs.lastPath, fm.fileExists(atPath: p) { return URL(fileURLWithPath: p) }
        throw CLIError.usage("no mailbox. Pass --box <file.mbox>, set MBOX, or open one in Mboxer")
    }
}

/// An open mailbox: the mapped file and its cached index (shared with the app).
final class Box {
    let opened: URL
    let file: MboxFile
    let name: String
    let index: MboxIndex
    var messages: [MessageMeta] { index.messages }
    private var cachedFields: [SearchFields]?
    private var cachedBody: BodyIndex??
    /// People with the user's hand fixes (S-103), built only for `mbox people` or a query with `person:`.
    lazy var people = People(messages, fixes: PeopleFixes.load())

    func query(_ s: String) -> SearchQuery {
        SearchQuery(s, people: s.localizedCaseInsensitiveContains("person:") ? people : nil)
    }

    init(opened: URL, file: MboxFile, name: String, index: MboxIndex) {
        self.opened = opened
        self.file = file
        self.name = name
        self.index = index
    }

    static func name(of path: String) -> String {
        let url = URL(fileURLWithPath: path)
        return MailboxSource.name(url)
    }

    static func open(_ url: URL, note: @escaping (String) -> Void) throws -> Box {
        var url = url
        if Archive.isArchive(url) {   // a Google Takeout .zip/.tgz or an .mbox.gz: unpacked once, shared with the app
            if Archive.unpacked(url) == nil { note("mbox: unpacking \(url.lastPathComponent) once (first use)") }
            do { url = try Archive.unpack(url) } catch { throw CLIError.invalid("\(url.path): \(error.localizedDescription)") }
            url = mailbox(in: url) ?? url
        }
        let fileURL: URL, name: String
        do { (fileURL, name) = try MailboxSource.resolve(url) } catch {
            throw CLIError.invalid("\(url.path): \(error.localizedDescription)")
        }
        let file: MboxFile
        do { file = try MboxFile(url: fileURL) } catch {
            throw CLIError.notFound("can't read \(fileURL.path). Check the path, or run `mbox boxes`")
        }
        var announced = false
        let (index, _) = try IndexStore.loadOrBuild(file, progress: { _, _ in
            if !announced { announced = true; note("mbox: indexing \(name) once (first use)") }
        })
        guard !index.messages.isEmpty else { throw CLIError.invalid("\(fileURL.lastPathComponent) contains no messages") }
        return Box(opened: url, file: file, name: name, index: index)
    }

    /// The mailbox of an unpacked archive: Takeout's "All mail…" file, else the biggest .mbox in it.
    static func mailbox(in folder: URL) -> URL? {
        let files = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])?.allObjects as? [URL] ?? [])
            .filter { $0.pathExtension.lowercased() == "mbox" }
        func size(_ u: URL) -> Int { (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }
        return files.first { $0.lastPathComponent.lowercased().hasPrefix("all mail") } ?? files.max { size($0) < size($1) }
    }

    var fields: [SearchFields] {
        if let f = cachedFields { return f }
        let f = SearchFields.all(messages)
        cachedFields = f
        return f
    }

    var hasBodyIndex: Bool { BodyIndex.load(for: file, expectedCount: messages.count) != nil }

    static let headersOnly = "only headers were searched, not message text"

    /// The text-search index, built once (minutes on a big mailbox) when the app has not built it yet.
    func bodyIndex(note: (String) -> Void) -> BodyIndex? {
        if let b = cachedBody { return b }
        var b = BodyIndex.load(for: file, expectedCount: messages.count)
        if b == nil {
            note("mbox: building the text-search index for \(name) once; this can take minutes on a big mailbox")
            b = try? BodyIndex.build(file, messages)
            if b == nil { note("mbox: the text-search index of \(name) couldn't be built: " + Self.headersOnly) }
        }
        cachedBody = .some(b)
        return b
    }

    func meta(_ raw: String) throws -> MessageMeta {
        guard let id = Int(raw.trimmingCharacters(in: CharacterSet(charactersIn: "# "))) else {
            throw CLIError.usage("message id must be a number, like 1832, not \"\(raw)\". Find ids with `mbox search`")
        }
        guard messages.indices.contains(id) else {
            throw CLIError.notFound("no message \(id): ids in \(name) go from 0 to \(messages.count - 1). Find ids with `mbox search`")
        }
        return messages[id]
    }

    func parsed(_ m: MessageMeta) -> ParsedMessage { ParsedMessage(data: file.rawMessage(m), forDisplay: false) }

    /// Exact label name, matched without case. "" for none.
    func label(_ raw: String?) throws -> String {
        guard let raw, !raw.isEmpty else { return "" }
        let all = Set(messages.flatMap(\.labels))
        if all.contains(raw) { return raw }
        if let l = all.first(where: { $0.caseInsensitiveCompare(raw) == .orderedSame }) { return l }
        throw CLIError.notFound("no label \"\(raw)\". Run `mbox labels`")
    }

    /// Messages matching a query and label in the given order (the app's search, body index included).
    func filter(_ query: String, label: String, sorted: [MessageMeta]? = nil, threads: Bool = false, body: Bool = true,
                note: (String) -> Void) -> [MessageMeta] {
        let q = self.query(query)
        return MessageFilter.rows(sorted ?? messages, query: q, label: label, hits: body ? hits(q, note: note) : [:],
                                  fields: q.isEmpty ? [] : fields, oneRowPerThread: threads)
    }
}

// MARK: Formatting

enum Fmt {
    static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }
    static let dayFormat = formatter("yyyy-MM-dd")
    static let minuteFormat = formatter("yyyy-MM-dd HH:mm")
    static let monthFormat = formatter("yyyy-MM")
    static let yearFormat = formatter("yyyy")

    static func day(_ d: Date?) -> String { d.map(dayFormat.string) ?? "-" }
    static func minute(_ d: Date?) -> String { d.map(minuteFormat.string) ?? "-" }
    static func iso(_ d: Date?) -> Any { d.map { $0.formatted(.iso8601) } ?? NSNull() }

    static func size(_ n: Int) -> String {
        if n < 1024 { return "\(n)B" }
        if n < 1 << 20 { return "\(n >> 10)K" }
        if n < 1 << 30 { return String(format: "%.1fM", Double(n) / 1_048_576) }
        return String(format: "%.1fG", Double(n) / 1_073_741_824)
    }

    /// One table cell: no tabs or line breaks.
    static func cell(_ v: Any) -> String {
        "\(v)".replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
    }

    /// "Anna, Luca, Marco +4": names only, at most `limit`.
    static func names(_ list: String, limit: Int = 3) -> String {
        let n = MIME.displayNames(list)
        return n.prefix(limit).joined(separator: ", ") + (n.count > limit ? " +\(n.count - limit)" : "")
    }

    static func sender(_ m: MessageMeta) -> String { m.sender.isEmpty ? emailAddress(m.from) : m.sender }
    static func subject(_ s: String) -> String { s.isEmpty ? "(no subject)" : s }

    /// A table: an optional `# summary` line, a header row, then one tab-separated row each.
    static func table(_ cols: [String], _ rows: [[Any]], summary: String? = nil, meta: [String: Any] = [:]) -> Output {
        var lines: [String] = []
        if let summary { lines.append("# " + summary) }
        if rows.isEmpty { lines.append("(none)") } else {
            lines.append(cols.joined(separator: "\t"))
            lines += rows.map { $0.map(cell).joined(separator: "\t") }
        }
        var json = meta
        json["rows"] = rows.map { Dictionary(uniqueKeysWithValues: zip(cols, $0)) }
        return Output(text: lines.joined(separator: "\n"), json: json)
    }

    /// `key<TAB>value` lines.
    static func pairs(_ items: [(String, Any)]) -> Output {
        Output(text: items.map { "\($0.0)\t\(cell($0.1))" }.joined(separator: "\n"),
               json: Dictionary(items.map { ($0.0, $0.1) }, uniquingKeysWith: { a, _ in a }))
    }
}

/// Paging for lists: `rows` cut to the page, a summary line and the next offset.
struct Page<T> {
    let items: [T]
    let total: Int
    let offset: Int
    var next: Int? { offset + items.count < total ? offset + items.count : nil }

    init(_ all: [T], offset: Int, limit: Int) {
        total = all.count
        self.offset = offset
        items = Array(all.dropFirst(offset).prefix(limit == 0 ? Int.max : limit))
    }

    func summary(_ noun: String) -> String {
        guard total > 0 else { return "0 \(noun)" }
        var s = "\(total) \(noun)"
        if items.count < total { s += ", \(offset + 1)-\(offset + items.count)" }
        if let next { s += "; more: --offset \(next)" }
        return s
    }

    var meta: [String: Any] {
        var m: [String: Any] = ["total": total, "offset": offset]
        if let next { m["nextOffset"] = next }
        return m
    }
}
