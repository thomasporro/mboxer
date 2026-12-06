import Foundation
import MboxCore

extension Commands {
    static let act: [Command] = [
        Command(name: "save", summary: "Save a message's attachments (all, or --att n) to a folder; never overwrites.",
                params: [id, p("att", "only this attachment number (from atts)", kind: .integer),
                         p("to", "folder (default: the current folder)")],
                example: "mbox save 1832 --att 1 --to ~/Downloads", readOnly: false, run: runSave),
        Command(name: "export", summary: "Save messages as .eml files in a folder, or as one .mbox file; never overwrites.",
                params: [pos("ids", "message ids (or use --query)", rest: true, required: false),
                         p("query", "export every match of this query instead"), label,
                         p("to", "a folder (one .eml each), or a path ending in .mbox", required: true),
                         p("limit", "refuse when more match (default 1000)", kind: .integer)],
                example: "mbox export --query \"from:bank after:2024/01/01\" --to ~/Desktop/bank.mbox", readOnly: false, run: runExport),
        Command(name: "saved list", summary: "List the app's saved searches: id name query label.",
                params: [], example: "mbox saved list", run: runSavedList),
        Command(name: "saved add", summary: "Save a search to the app's sidebar.",
                params: [p("name", "name in the sidebar", required: true), p("query", "the query", required: true),
                         p("label", "run it inside this label (default: All Messages)")],
                example: "mbox saved add --name Invoices --query \"invoice has:attachment\"", readOnly: false, run: runSavedAdd),
        Command(name: "saved rename", summary: "Rename a saved search.",
                params: [pos("search", "saved search id or name"), p("name", "new name", required: true)],
                example: "mbox saved rename 3f2a9c1e --name Bills", readOnly: false, run: runSavedRename),
        Command(name: "saved rm", summary: "Delete a saved search (shows what it would delete until --yes).",
                params: [pos("search", "saved search id or name")],
                example: "mbox saved rm 3f2a9c1e --yes", readOnly: false, destructive: true, run: runSavedRm),
        Command(name: "saved run", summary: "Run a saved search (same options as search).",
                params: [pos("search", "saved search id or name")] + searchParams.filter { $0.name != "query" && $0.name != "label" },
                example: "mbox saved run Invoices --limit 5", run: runSavedRun),
        Command(name: "open", summary: "Show a message, or a search, in the MboxViewer window (for the user to see).",
                params: [pos("id", "message to select", required: false), p("query", "search to run in the window"), label],
                example: "mbox open 1832", readOnly: false, run: runOpen),
    ]

    /// First 8 hex characters of a saved search's id.
    static func short(_ id: UUID) -> String { String(id.uuidString.lowercased().prefix(8)) }

    static func savedSearch(_ ctx: Context, _ key: String) throws -> SavedSearch {
        let items = ctx.prefs.savedSearches
        let k = key.lowercased()
        let byID = items.filter { $0.id.uuidString.lowercased().replacingOccurrences(of: "-", with: "").hasPrefix(k.replacingOccurrences(of: "-", with: "")) }
        if byID.count == 1 { return byID[0] }
        if let s = items.first(where: { $0.name.lowercased() == k }) { return s }
        throw CLIError.notFound("no saved search \"\(key)\". Run `mbox saved list`")
    }

    static func folder(_ raw: String) throws -> URL {
        let url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
        do { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) } catch {
            throw CLIError.invalid("can't use folder \(url.path): \(error.localizedDescription)")
        }
        return url
    }

    /// The messages' original bytes, each after its own "From " line, as a new mbox file.
    static func writeMbox(_ box: Box, _ metas: [MessageMeta], to url: URL) throws {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: url.path) else { throw CLIError.invalid("\(url.path) exists. Choose a new file name") }
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard fm.createFile(atPath: url.path, contents: nil), let h = try? FileHandle(forWritingTo: url) else {
            throw CLIError.invalid("can't write \(url.path)")
        }
        defer { try? h.close() }
        let data = box.file.data
        for m in metas {
            // The separator line ends just before the message; walk back to its start.
            var start = m.offset - 1
            while start > 0, data[data.startIndex + start - 1] != 10 { start -= 1 }
            var chunk = m.offset > 0 ? Data(data[data.startIndex + Swift.max(start, 0) ..< data.startIndex + m.offset])
                : Data("From MAILER-DAEMON Thu Jan  1 00:00:00 1970\n".utf8)
            chunk.append(data[data.startIndex + m.offset ..< data.startIndex + Swift.min(m.offset + m.length, data.count)])
            // A blank line before the next "From " line.
            chunk.append(contentsOf: chunk.last == 10 ? [10] : [10, 10])
            try h.write(contentsOf: chunk)
        }
    }

    // MARK: Runs

    static func runSave(_ a: Args, _ ctx: Context) throws -> Output {
        let box = try ctx.box()
        let m = try box.meta(try a.required("id", example: "mbox save 1832 --to ~/Downloads"))
        let parts = try a.string("att").map { [try attachment(box, m, $0).0] } ?? box.parsed(m).allAttachments
        guard !parts.isEmpty else { throw CLIError.notFound("message \(m.id) has no attachments") }
        let dir = try folder(a.string("to") ?? ".")
        let urls = try Exporter.saveAttachments(parts, to: dir)
        return Output(text: urls.map(\.path).joined(separator: "\n"), json: ["saved": urls.map(\.path)])
    }

    static func runExport(_ a: Args, _ ctx: Context) throws -> Output {
        let box = try ctx.box()
        let to = try a.required("to", example: "mbox export 12 15 --to ~/Desktop")
        var metas = try ids(a).map(box.meta)
        if metas.isEmpty {
            guard a.string("query") != nil || a.string("label") != nil else {
                throw CLIError.usage("give message ids or --query. Example: mbox export 12 15 --to ~/Desktop")
            }
            metas = box.filter(a.string("query") ?? "", label: try box.label(a.string("label")), note: ctx.note)
        }
        guard !metas.isEmpty else { throw CLIError.notFound("no messages match. Try the query with `mbox search`") }
        let limit = try a.int("limit", default: 1000)
        if limit > 0, metas.count > limit {
            throw CLIError.invalid("\(metas.count) messages match, more than --limit \(limit). Narrow the query or raise --limit")
        }
        metas.sort { $0.id < $1.id }
        let path = (to as NSString).expandingTildeInPath
        if path.lowercased().hasSuffix(".mbox") {
            try writeMbox(box, metas, to: URL(fileURLWithPath: path))
            return Output(text: "\(metas.count) messages -> \(path)", json: ["exported": metas.count, "file": path])
        }
        let urls = try Exporter.export(box.file, metas, to: try folder(to))
        let text = urls.count <= 10 ? urls.map(\.path).joined(separator: "\n") : "\(urls.count) .eml files -> \(path)"
        return Output(text: text, json: ["exported": urls.count, "files": urls.map(\.path)])
    }

    static func runSavedList(_ _: Args, _ ctx: Context) throws -> Output {
        Fmt.table(["id", "name", "query", "label"], ctx.prefs.savedSearches.map { [short($0.id), $0.name, $0.query, $0.label] })
    }

    static func runSavedAdd(_ a: Args, _ ctx: Context) throws -> Output {
        let items = ctx.prefs.savedSearches
        let q = SavedSearch.normalizedQuery(try a.required("query", example: "mbox saved add --name Invoices --query invoice"))
        let label = a.string("label") ?? ""
        if let same = SavedSearchStore.matching(items, query: q, label: label) {
            return Output(text: "already saved as \(short(same.id)) \(same.name)", json: ["id": short(same.id), "changed": false])
        }
        let next = SavedSearchStore.adding(items, name: try a.required("name", example: "mbox saved add --name Invoices --query invoice"),
                                           query: q, label: label)
        guard let added = next.last, next.count > items.count else { throw CLIError.usage("--name and --query can't be blank") }
        ctx.prefs.setSavedSearches(next)
        return Output(text: "saved \(short(added.id)) \(added.name)", json: ["id": short(added.id), "changed": true])
    }

    static func runSavedRename(_ a: Args, _ ctx: Context) throws -> Output {
        let s = try savedSearch(ctx, try a.required("search", example: "mbox saved rename 3f2a9c1e --name Bills"))
        let name = try a.required("name", example: "mbox saved rename 3f2a9c1e --name Bills")
        ctx.prefs.setSavedSearches(SavedSearchStore.renaming(ctx.prefs.savedSearches, id: s.id, to: name))
        return Output(text: "renamed \(short(s.id)) \(name)", json: ["id": short(s.id), "name": name])
    }

    static func runSavedRm(_ a: Args, _ ctx: Context) throws -> Output {
        let s = try savedSearch(ctx, try a.required("search", example: "mbox saved rm 3f2a9c1e --yes"))
        let shown = "\(short(s.id)) \(s.name): \(s.query)"
        guard a.yes else {
            return Output(text: "would delete \(shown). Add --yes to delete it", json: ["deleted": false, "wouldDelete": shown])
        }
        ctx.prefs.setSavedSearches(SavedSearchStore.removing(ctx.prefs.savedSearches, id: s.id))
        return Output(text: "deleted \(shown)", json: ["deleted": true])
    }

    static func runSavedRun(_ a: Args, _ ctx: Context) throws -> Output {
        let s = try savedSearch(ctx, try a.required("search", example: "mbox saved run Invoices"))
        return try search(a, ctx, query: s.query, label: s.label.isEmpty ? nil : s.label)
    }

    static func runOpen(_ a: Args, _ ctx: Context) throws -> Output {
        let box = try ctx.box()
        var items = [URLQueryItem(name: "path", value: box.opened.path)]
        if let raw = a.string("id") { items.append(URLQueryItem(name: "id", value: String(try box.meta(raw).id))) }
        if let q = a.string("query") { items.append(URLQueryItem(name: "q", value: q)) }
        if let l = a.string("label") { items.append(URLQueryItem(name: "label", value: try box.label(l))) }
        var c = URLComponents()
        c.scheme = "mboxviewer"
        c.host = "open"
        c.queryItems = items
        guard let url = c.url else { throw CLIError.invalid("could not build the link") }
        try ctx.openURL(url)
        return Output(text: "shown in MboxViewer", json: ["url": url.absoluteString])
    }
}
