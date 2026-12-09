import Foundation
import MboxCore

/// Every `mbox` command. Add one here and the CLI, `help` and the MCP tools all get it.
enum Commands {
    static let all: [Command] = find + read + act + more

    // MARK: Shared params

    static func p(_ name: String, _ help: String, kind: Param.Kind = .string, required: Bool = false) -> Param {
        Param(name: name, kind: kind, required: required, help: help)
    }
    static func pos(_ name: String, _ help: String, rest: Bool = false, required: Bool = true, kind: Param.Kind = .string) -> Param {
        Param(name: name, kind: kind, positional: true, rest: rest, required: required, help: help)
    }
    static let query = pos("query", "Gmail-style query (see `mbox help`)", rest: true, required: false)
    static let label = p("label", "only this label or mailbox (names: mbox labels)")
    static func limit(_ d: Int) -> Param { p("limit", "at most this many (default \(d), 0 = all)", kind: .integer) }
    static let offset = p("offset", "skip this many (for the next page)", kind: .integer)
    static let id = pos("id", "message id (a number from search)")
    static let quotes = p("quotes", "keep quoted history and signatures", kind: .boolean)
    static let links = p("links", "short (default: long links become [n host]) or full")
    static func max(_ d: Int) -> Param { p("max", "at most this many characters (default \(d), 0 = all)", kind: .integer) }
    static let from = p("from", "start at this character (to read on after a cut)", kind: .integer)

    static func textOptions(_ a: Args) throws -> TextOptions {
        let l = a.string("links") ?? "short"
        guard l == "short" || l == "full" else { throw CLIError.usage("--links is short or full, not \"\(l)\"") }
        return TextOptions(quotes: a.flag("quotes"), fullLinks: l == "full")
    }

    /// Ids from one or more words: "12 15", "12,15".
    static func ids(_ a: Args, _ name: String = "ids") -> [String] {
        a.list(name).flatMap { $0.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init) }
    }

    // MARK: Find

    static let searchParams: [Param] = [
        query, label, limit(20), offset,
        p("sort", "new (default), old, from, subject or size"),
        p("threads", "one row per conversation (its newest match) with a message count n", kind: .boolean),
        p("cols", "columns, comma-separated: \(columns.joined(separator: ",")) (default id,date,from,subject)"),
        p("no-body", "match headers only: skip the message-text index", kind: .boolean),
    ]

    static let find: [Command] = [
        Command(name: "search", summary: "Find messages (Gmail-style query): id date from subject.",
                params: searchParams, example: "mbox search from:anna has:attachment after:2024/01/01 --limit 10", run: runSearch),
        Command(name: "count", summary: "Count matches for a query: all, then per label.",
                params: [query, limit(15)], example: "mbox count invoice from:amazon", run: runCount),
        Command(name: "stats", summary: "Count messages by year, month, sender, domain, list, app, to or label (for a query too).",
                params: [query, p("by", "year (default), month, sender, domain, list (mailing list), app (mail app), to or label"), label, limit(20), offset],
                example: "mbox stats from:amazon --by year", run: runStats),
        Command(name: "labels", summary: "List labels and mailboxes with message counts.",
                params: [], example: "mbox labels", run: runLabels),
        Command(name: "people", summary: "List people (one row per person, with all their addresses) by messages sent and received; filter by name or address.",
                params: [pos("filter", "part of a name or address", rest: true, required: false),
                         p("role", "from (sort by sent) or to (sort by received); default both"), limit(20), offset],
                example: "mbox people anna", run: runPeople),
        Command(name: "info", summary: "Summary of the mailbox: name, path, source, counts, dates, size.",
                params: [], example: "mbox info", run: runInfo),
        Command(name: "boxes", summary: "List mailboxes opened in Mboxer (use a name with --box); * is the default.",
                params: [], example: "mbox boxes", run: runBoxes),
    ]

    static let columns = ["id", "date", "time", "from", "addr", "to", "subject", "labels", "att", "size", "n", "snippet"]

    static func search(_ a: Args, _ ctx: Context, query: String, label rawLabel: String?) throws -> Output {
        let box = try ctx.box()
        let threads = a.flag("threads")
        let label = try box.label(rawLabel)
        let sorted = try sort(box.messages, a.string("sort"))
        let rows = box.filter(query, label: label, sorted: sorted, threads: threads, body: !a.flag("no-body"), note: ctx.note)
        let page = Page(rows, offset: try a.int("offset", default: 0), limit: try a.int("limit", default: 20))
        var cols = a.string("cols").map { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() } }
            ?? ["id", "date", "from", "subject"]
        if threads, a.string("cols") == nil { cols.append("n") }
        if let bad = cols.first(where: { !columns.contains($0) }) {
            throw CLIError.usage("no column \"\(bad)\". Columns: \(columns.joined(separator: ","))")
        }
        let threadSize = cols.contains("n") ? Dictionary(grouping: box.messages, by: \.thread).mapValues(\.count) : [:]
        let table = page.items.map { m in cols.map { cell($0, m, box, threadSize) } }
        return Fmt.table(cols, table, summary: page.summary(threads ? "conversations" : "messages"), meta: page.meta)
    }

    static func cell(_ col: String, _ m: MessageMeta, _ box: Box, _ threadSize: [String: Int]) -> Any {
        switch col {
        case "id": return m.id
        case "date": return Fmt.day(m.date)
        case "time": return Fmt.minute(m.date)
        case "from": return Fmt.sender(m)
        case "addr": return emailAddress(m.from)
        case "to": return Fmt.names(m.to)
        case "subject": return Fmt.subject(m.subject)
        case "labels": return m.labels.joined(separator: ",")
        case "att": return m.attachments.joined(separator: ";")
        case "size": return Fmt.size(m.length)
        case "n": return threadSize[m.thread] ?? 1
        case "snippet":
            let t = TextRender.body(box.parsed(m), subject: m.subject, TextOptions()).text
            return String(TextRender.squeeze(t.replacingOccurrences(of: "\n", with: " ")).prefix(140))
        default: return ""
        }
    }

    static func sort(_ ms: [MessageMeta], _ key: String?) throws -> [MessageMeta] {
        switch key ?? "new" {
        case "new": return ms.sorted { ($0.sortDate, $0.id) > ($1.sortDate, $1.id) }
        case "old": return ms.sorted { ($0.sortDate, $0.id) < ($1.sortDate, $1.id) }
        case "from": return ms.sorted(using: KeyPathComparator(\MessageMeta.sender))
        case "subject": return ms.sorted(using: KeyPathComparator(\MessageMeta.subject))
        case "size": return ms.sorted { ($0.length, $0.id) > ($1.length, $1.id) }
        case let k: throw CLIError.usage("--sort is new, old, from, subject or size, not \"\(k)\"")
        }
    }
}

extension Box {
    /// Message-text hits per plain word of the query (the body index; empty when it can't be built).
    func hits(_ q: SearchQuery, note: (String) -> Void) -> [String: Set<Int>] {
        guard !q.textTerms.isEmpty, let bi = bodyIndex(note: note) else { return [:] }
        let atts = BodyIndex.load(for: file, expectedCount: messages.count, kind: .attachments)   // built by the app (S-074)
        let images = BodyIndex.load(for: file, expectedCount: messages.count, kind: .images)   // and S-099
        return Dictionary(uniqueKeysWithValues: q.textTerms.map { ($0, BodyIndex.matches($0, body: bi, attachments: atts, images: images)) })
    }
}

extension Commands {
    // MARK: Runs

    static func runSearch(_ a: Args, _ ctx: Context) throws -> Output {
        try search(a, ctx, query: a.string("query") ?? "", label: a.string("label"))
    }

    static func runCount(_ a: Args, _ ctx: Context) throws -> Output {
        let box = try ctx.box()
        let q = box.query(a.string("query") ?? "")
        var all = box.messages.filter { !$0.isDeleted }.count
        var byLabel: [String: Int] = [:]
        if q.isEmpty {
            for m in box.messages { for l in m.labels { byLabel[l, default: 0] += 1 } }
        } else {
            let c = MessageFilter.labelCounts(box.messages, query: q, hits: box.hits(q, note: ctx.note), fields: box.fields)
            all = c.all
            byLabel = c.labels
        }
        let rows = byLabel.filter { $0.value > 0 }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        let shown = Page(rows, offset: 0, limit: try a.int("limit", default: 15)).items
        return Output(text: (["all\t\(all)"] + shown.map { "\(Fmt.cell($0.key))\t\($0.value)" }).joined(separator: "\n"),
                      json: ["all": all, "labels": Dictionary(uniqueKeysWithValues: rows.map { ($0.key, $0.value) })])
    }

    static func runStats(_ a: Args, _ ctx: Context) throws -> Output {
        let box = try ctx.box()
        let by = a.string("by") ?? "year"
        let rows = box.filter(a.string("query") ?? "", label: try box.label(a.string("label")), note: ctx.note)
        var counts: [String: Int] = [:]
        var names: [String: String] = [:]
        func add(_ k: String) { counts[k, default: 0] += 1 }
        for m in rows {
            switch by {
            case "year": add(m.date.map(Fmt.yearFormat.string) ?? "undated")
            case "month": add(m.date.map(Fmt.monthFormat.string) ?? "undated")
            case "sender":
                let k = emailAddress(m.from).lowercased()
                add(k)
                if names[k] == nil, !m.sender.isEmpty, m.sender != k { names[k] = m.sender }
            case "domain": add(emailAddress(m.from).lowercased().split(separator: "@").last.map(String.init) ?? "-")
            case "to":
                for (name, addr) in MIME.addresses(m.to) where addr.contains("@") {
                    let k = addr.lowercased()
                    add(k)
                    if names[k] == nil, !name.isEmpty { names[k] = name }
                }
            case "label": m.labels.forEach(add)
            case "list": if !m.list.isEmpty { add(m.list) }       // as the app's Statistics page (S-154); `list:` finds them
            case "app": if !m.mailer.isEmpty { add(m.mailer) }
            default: throw CLIError.usage("--by is year, month, sender, domain, list, app, to or label, not \"\(by)\"")
            }
        }
        let time = by == "year" || by == "month"
        let sorted = time ? counts.sorted { $0.key < $1.key } : counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        let page = Page(sorted, offset: try a.int("offset", default: 0), limit: try a.int("limit", default: time ? 0 : 20))
        let person = by == "sender" || by == "to"
        let cols = person ? [by, "name", "n"] : [by, "n"]
        return Fmt.table(cols, page.items.map { person ? [$0.key, names[$0.key] ?? "", $0.value] : [$0.key, $0.value] },
                         summary: "\(rows.count) messages, \(page.summary(by == "label" ? "labels" : "groups"))", meta: page.meta)
    }

    static func runLabels(_ _: Args, _ ctx: Context) throws -> Output {
        let box = try ctx.box()
        var counts: [String: Int] = [:]
        for m in box.messages { for l in m.labels { counts[l, default: 0] += 1 } }
        let rows = counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        return Fmt.table(["label", "n"], rows.map { [$0.key, $0.value] })
    }

    static func runPeople(_ a: Args, _ ctx: Context) throws -> Output {
        let box = try ctx.box()
        var all = box.people.persons   // one row per person; the address column lists all of a grouped person's
        if let f = a.string("filter") {
            let n = MboxSearch.normalize(f), l = f.lowercased()
            all = all.filter { p in
                MboxSearch.normalize(p.name).contains(n) || ([p] + p.addresses).contains { $0.address.lowercased().contains(l) }
            }
        }
        switch a.string("role") {
        case nil: break
        case "from": all = all.filter { $0.sent > 0 }.sorted { ($0.sent, $1.address) > ($1.sent, $0.address) }
        case "to": all = all.filter { $0.received > 0 }.sorted { ($0.received, $1.address) > ($1.received, $0.address) }
        case let r?: throw CLIError.usage("--role is from or to, not \"\(r)\"")
        }
        let page = Page(all, offset: try a.int("offset", default: 0), limit: try a.int("limit", default: 20))
        return Fmt.table(["name", "address", "sent", "received"],
                         page.items.map { p in [p.name, p.addresses.isEmpty ? p.address : p.addresses.map(\.address).joined(separator: ", "), p.sent, p.received] },
                         summary: page.summary("people"), meta: page.meta)
    }

    static func runInfo(_ _: Args, _ ctx: Context) throws -> Output {
        let box = try ctx.box()
        let dates = box.messages.compactMap(\.date)
        let source = MailboxSource.detect(opened: box.opened, file: box.file.url, head: box.file.data.prefix(MailboxSource.headBytes))
        let failed = box.index.failedCount
        return Fmt.pairs([
            ("name", box.name), ("path", box.opened.path), ("source", source.rawValue),
            ("messages", box.messages.count), ("failed", failed),
            ("dates", "\(Fmt.day(dates.min()))..\(Fmt.day(dates.max()))"), ("size", Fmt.size(box.file.data.count)),
            ("labels", Set(box.messages.flatMap(\.labels)).count),
            ("textIndex", box.hasBodyIndex ? "ready" : "not built (built on the first text search)"),
        ])
    }

    static func runBoxes(_ _: Args, _ ctx: Context) throws -> Output {
        let fm = FileManager.default
        let current = (try? ctx.boxURL())?.path
        let rows: [[Any]] = ctx.prefs.recentPaths.filter { fm.fileExists(atPath: $0) }.map {
            [($0 == current ? "*" : "") + Box.name(of: $0), $0]
        }
        return Fmt.table(["name", "path"], rows)
    }
}
