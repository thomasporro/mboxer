import Foundation
import MboxCore

/// What the app learned after M8 (S-142): the attachments gallery, sender checks, and the indexes kept on this Mac.
extension Commands {
    static let more: [Command] = [
        Command(name: "files", summary: "List the mailbox's attachments, as the app's Attachments page: id n kind name size date from (repeats once).",
                params: [query, p("kind", "photo, document or other (default all)"), label,
                         p("repeats", "list a file again each time it was sent", kind: .boolean), limit(20), offset],
                example: "mbox files invoice --kind document", run: runFiles),
        Command(name: "trust", summary: "Say whether a message's sender was verified on arrival (DMARC, DKIM, SPF) and list its route.",
                params: [id], example: "mbox trust 1832", run: runTrust),
        Command(name: "indexes", summary: "List the mailbox indexes kept on this Mac: size path (gone = mailbox moved or deleted).",
                params: [], example: "mbox indexes", run: runIndexes),
        Command(name: "indexes rm", summary: "Delete one mailbox's index on this Mac (the mailbox stays, but not a copy Mboxer unpacked from an archive or made from a Maildir).",
                params: [pos("path", "the mailbox path, as `mbox indexes` lists it", rest: true)],
                example: "mbox indexes rm ~/Mail/old.mbox --yes", readOnly: false, destructive: true, run: runIndexesRm),
    ]

    static func runFiles(_ a: Args, _ ctx: Context) throws -> Output {
        let box = try ctx.box()
        let kinds: [GalleryItem.Kind]
        switch a.string("kind") {
        case nil, "all": kinds = GalleryItem.Kind.allCases
        case "photo", "photos": kinds = [.photo]
        case "document", "documents": kinds = [.document]
        case "other": kinds = [.other]
        case let k?: throw CLIError.usage("--kind is photo, document or other, not \"\(k)\"")
        }
        var items = Gallery.load(for: box.file, expectedCount: box.messages.count) ?? {
            ctx.note("mbox: listing the attachments of \(box.name) once (first use)")
            return (try? Gallery.build(box.file, box.messages)) ?? nil
        }() ?? []
        let query = a.string("query") ?? "", label = try box.label(a.string("label"))
        if !query.isEmpty || !label.isEmpty {
            let ids = Set(box.filter(query, label: label, sorted: box.messages, note: ctx.note).map(\.id))
            items = items.filter { ids.contains($0.message) }
        }
        // shortcut: files inside a .zip (S-152) are left out, since `n` names the attachment `mbox att` saves; add an
        // entry column if agents ask for them
        items = items.filter { kinds.contains($0.kind) && $0.entry == nil }
        if !a.flag("repeats") { items = Gallery.unique(items) }
        items.sort { a, b in
            let x = box.messages[a.message].sortDate, y = box.messages[b.message].sortDate
            return x != y ? x > y : (a.message, a.part) > (b.message, b.part)
        }
        let page = Page(items, offset: try a.int("offset", default: 0), limit: try a.int("limit", default: 20))
        let rows: [[Any]] = page.items.map { f in
            let m = box.messages[f.message]
            return [m.id, f.part + 1, "\(f.kind)", f.name, Fmt.size(f.size), Fmt.day(m.date), Fmt.sender(m)]
        }
        // n is the number `mbox att` and `mbox save --att` take.
        return Fmt.table(["id", "n", "kind", "name", "size", "date", "from"], rows, summary: page.summary("files"), meta: page.meta)
    }

    static func runTrust(_ a: Args, _ ctx: Context) throws -> Output {
        let box = try ctx.box()
        let m = try box.meta(try a.required("id", example: "mbox trust 1832"))
        let headers = box.parsed(m).root.headers
        let verdict: String, detail: String
        switch Trust.verdict(headers) {
        case .verified(let signer)?: (verdict, detail) = ("verified", signer.isEmpty ? "" : "signed by \(signer)")
        case .notVerified(let failed)?: (verdict, detail) = ("not verified", failed.joined(separator: ", ") + " failed")
        case nil: (verdict, detail) = ("unknown", "the receiving server recorded no conclusive check")
        }
        let checks = Trust.checks(headers)
        let hops = Trust.route(headers)
        var lines = ["# \(m.id) \(verdict)" + (detail.isEmpty ? "" : ": \(detail)")]
        if !checks.isEmpty { lines.append("checks: " + checks.map { "\($0.name) \($0.result)" }.joined(separator: ", ")) }
        lines.append("route, oldest first (\(hops.count) \(hops.count == 1 ? "server" : "servers")):")
        for h in hops {
            let delay = h.delay.map { " +\(Int($0))s" } ?? ""
            lines.append("  \(Fmt.minute(h.date))\(delay) \(h.from ?? "?") → \(h.by ?? "?")\(h.tls ? " tls" : "")\(h.isOdd ? " odd-delay" : "")")
        }
        let json: [String: Any] = [
            "id": m.id, "verdict": verdict, "detail": detail,
            "checks": checks.map { ["name": $0.name, "result": $0.result] },
            "route": hops.map { h -> [String: Any] in
                ["from": nullable(h.from), "by": nullable(h.by), "date": Fmt.iso(h.date), "tls": h.tls,
                 "delay": h.delay.map { Int($0) as Any } ?? NSNull(), "odd": h.isOdd]
            },
        ]
        return Output(text: lines.joined(separator: "\n"), json: json)
    }

    static func runIndexes(_ a: Args, _ ctx: Context) throws -> Output {
        let stored = IndexStore.stored()
        let rows: [[Any]] = stored.map { s in
            [Fmt.size(Int(s.bytes)), s.path + (FileManager.default.fileExists(atPath: s.path) ? "" : " (gone)")]
        }
        let total = stored.reduce(Int64(0)) { $0 + $1.bytes }
        return Fmt.table(["size", "path"], rows, summary: "\(stored.count) indexes, \(Fmt.size(Int(total))) in \(IndexStore.directory.path)")
    }

    static func runIndexesRm(_ a: Args, _ ctx: Context) throws -> Output {
        let raw = a.list("path").joined(separator: " ")
        let path = (raw as NSString).expandingTildeInPath
        guard let s = IndexStore.stored().first(where: { $0.path == path || $0.path == URL(fileURLWithPath: path).standardized.path }) else {
            throw CLIError.notFound("no index for \"\(raw)\". Paths: mbox indexes")
        }
        let file = URL(fileURLWithPath: s.path), together = IndexStore.deletedTogether(with: [file])
        let copy = IndexStore.isCopy(file)   // Mboxer's copy of the mail goes with its index
        let what = !copy ? "" : together.count > 1 ? " and all \(together.count) mailboxes unpacked from its archive" : " and that copy of the mail"
        let shown = "the index of \(s.path)\(what) (\(Fmt.size(Int(copy ? IndexStore.size(of: [file]) : s.bytes))))"
        let copies = copy ? together.map(\.path) : []
        guard a.yes else {
            return Output(text: "would delete \(shown). Add --yes to delete it", json: ["deleted": false, "wouldDelete": s.path, "mailCopies": copies])
        }
        IndexStore.delete(path: s.path)
        return Output(text: "deleted \(shown); the \(copy ? "original archive or Maildir" : "mailbox itself") is untouched", json: ["deleted": true, "path": s.path, "mailCopies": copies])
    }
}
