import Foundation
import MboxCore

extension Commands {
    static let read: [Command] = [
        Command(name: "show", summary: "Read messages: short headers, text without quoted history. Several ids at once.",
                params: [pos("ids", "one or more message ids", rest: true), quotes, links, max(3000), from],
                example: "mbox show 1832 1840", run: runShow),
        Command(name: "thread", summary: "Read a conversation, oldest first, quoted history cut (last 10 by default).",
                params: [id, limit(10), quotes, links, max(1500)], example: "mbox thread 1832", run: runThread),
        Command(name: "atts", summary: "List a message's attachments: n name type size.",
                params: [id], example: "mbox atts 1832", run: runAtts),
        Command(name: "att", summary: "Print an attachment's text: pdf, docx, doc, rtf, odt, txt, csv, html, ics, eml; photos and scans are read with OCR.",
                params: [id, pos("n", "attachment number from atts", kind: .integer), max(6000), from, links],
                example: "mbox att 1832 1", run: runAtt),
        Command(name: "links", summary: "List the links `show` shortened, by number.",
                params: [id, quotes], example: "mbox links 1832", run: runLinks),
        Command(name: "headers", summary: "Print a message's headers, decoded (routing and signature headers need --all).",
                params: [id, p("all", "include Received, DKIM, ARC and other routing headers", kind: .boolean)],
                example: "mbox headers 1832", run: runHeaders),
        Command(name: "raw", summary: "Print a message's source (RFC 822), cut at --max.",
                params: [id, max(10000), from], example: "mbox raw 1832 --max 2000", run: runRaw),
        Command(name: "events", summary: "List calendar invitations, newest event first: id start kind title where.",
                params: [query, label, limit(20), offset], example: "mbox events from:anna after:2024/01/01", run: runEvents),
    ]

    static func attachment(_ box: Box, _ m: MessageMeta, _ raw: String) throws -> (MimePart, Int) {
        let atts = box.parsed(m).allAttachments
        guard let n = Int(raw), atts.indices.contains(n - 1) else {
            throw CLIError.notFound("message \(m.id) has \(atts.count) attachment\(atts.count == 1 ? "" : "s"), not \(raw). Run `mbox atts \(m.id)`")
        }
        return (atts[n - 1], n)
    }

    /// Messages that carry a calendar part, found by scanning the file's bytes in chunks on all cores (about a second
    /// for 4 GB), in file order.
    static func calendarMessages(_ box: Box) -> [MessageMeta] {
        let ms = box.messages
        var ids = Set(ms.filter { $0.attachments.contains { $0.lowercased().hasSuffix(".ics") } }.map(\.id))
        // Each needle with where its "/" is.
        let needles = ["text/calendar", "Text/Calendar", "application/ics"].map { (Array($0.utf8), $0.firstIndex(of: "/")!.utf16Offset(in: $0)) }
        let chunk = 32 << 20, overlap = 32
        box.file.data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress, raw.count > 0 else { return }
            let chunks = (raw.count + chunk - 1) / chunk
            var hits = [[Int]](repeating: [], count: chunks)
            hits.withUnsafeMutableBufferPointer { buf in
                let b = buf
                DispatchQueue.concurrentPerform(iterations: chunks) { c in
                    let start = c * chunk, end = min(raw.count, start + chunk + overlap)
                    // memchr for "/" (SIMD-fast), then compare the bytes around it: much faster than memmem, whose
                    // first byte ("t") is everywhere in mail.
                    var found: [Int] = []
                    var pos = start
                    let stop = min(end, start + chunk)
                    while pos < stop, let slash = memchr(base + pos, 0x2F, stop - pos) {
                        let at = base.distance(to: UnsafeRawPointer(slash))
                        pos = at + 1
                        for (needle, cut) in needles where at - cut >= 0 && at - cut + needle.count <= raw.count {
                            if memcmp(base + at - cut, needle, needle.count) == 0 { found.append(at - cut); break }
                        }
                    }
                    b[c] = found
                }
            }
            for at in hits.joined() {
                // The message whose bytes hold the hit: the last one starting at or before it.
                var lo = 0, hi = ms.count - 1
                while lo < hi {
                    let mid = (lo + hi + 1) / 2
                    if ms[mid].offset <= at { lo = mid } else { hi = mid - 1 }
                }
                if ms[lo].offset <= at, at < ms[lo].offset + ms[lo].length { ids.insert(lo) }
            }
        }
        return ids.sorted().map { ms[$0] }
    }

    static func nullable(_ s: String?) -> Any { s.map { $0 as Any } ?? NSNull() }

    // MARK: Runs

    static func runShow(_ a: Args, _ ctx: Context) throws -> Output {
        let box = try ctx.box()
        let o = try textOptions(a)
        let max = try a.int("max", default: 3000), from = try a.int("from", default: 0)
        let shown = try ids(a).map { raw -> Render.Shown in
            let m = try box.meta(raw)
            return Render.message(m, box.parsed(m), o, max: max, from: from, brief: false)
        }
        let json: Any
        if shown.count == 1 { json = shown[0].json } else { json = ["messages": shown.map(\.json)] }
        return Output(text: shown.map(\.text).joined(separator: "\n\n"), json: json)
    }

    static func runThread(_ a: Args, _ ctx: Context) throws -> Output {
        let box = try ctx.box()
        let m = try box.meta(try a.required("id", example: "mbox thread 1832"))
        let all = box.messages.filter { $0.thread == m.thread }.sorted { ($0.sortDate, $0.id) < ($1.sortDate, $1.id) }
        let limit = try a.int("limit", default: 10)
        let shown = limit > 0 ? Array(all.suffix(limit)) : all
        let o = try textOptions(a), max = try a.int("max", default: 1500)
        let items = shown.map { Render.message($0, box.parsed($0), o, max: max, from: 0, brief: true) }
        var summary = "# \(all.count) messages: \(Fmt.subject(all.first?.subject ?? m.subject))"
        if shown.count < all.count { summary += "; showing last \(shown.count), all: --limit 0" }
        return Output(text: ([summary] + items.map(\.text)).joined(separator: "\n\n"),
                      json: ["total": all.count, "subject": all.first?.subject ?? "", "messages": items.map(\.json)])
    }

    static func runAtts(_ a: Args, _ ctx: Context) throws -> Output {
        let box = try ctx.box()
        let m = try box.meta(try a.required("id", example: "mbox atts 1832"))
        let atts = box.parsed(m).allAttachments
        let rows: [[Any]] = atts.enumerated().map {
            [$0.offset + 1, $0.element.displayName + (Render.isInline($0.element) ? " (inline)" : ""),
             $0.element.mimeType, Fmt.size($0.element.approximateSize)]
        }
        return Fmt.table(["n", "name", "type", "size"], rows)
    }

    static func runAtt(_ a: Args, _ ctx: Context) throws -> Output {
        let box = try ctx.box()
        let m = try box.meta(try a.required("id", example: "mbox att 1832 1"))
        let (part, n) = try attachment(box, m, try a.required("n", example: "mbox att 1832 1"))
        var r = Readable(text: "")
        // Photos and scanned PDFs: their text, recognised on this Mac (as the app's search does, S-099).
        let read: String?
        do { read = try TextRender.attachmentText(part, try textOptions(a), &r) ?? part.recognizedText() } catch let e as CLIError { throw e } catch {
            throw CLIError.invalid("this Mac couldn't read the text in \(part.displayName) just now. Try again, or save it: mbox save \(m.id) --att \(n) --to ~/Downloads")
        }
        guard let text = read else {
            throw CLIError.invalid("\(part.displayName) (\(part.mimeType)) has no text to read. Save it: mbox save \(m.id) --att \(n) --to ~/Downloads")
        }
        let (body, cut) = TextRender.clip(text, max: try a.int("max", default: 6000), from: try a.int("from", default: 0))
        var notes: [String] = []
        if r.shortened > 0 { notes.append("\(r.shortened) links shortened: --links full") }
        if let cut { notes.append(cut) }
        let out = "# \(part.displayName) \(part.mimeType) \(Fmt.size(part.approximateSize))\n" + body
            + (notes.isEmpty ? "" : "\n[" + notes.joined(separator: "; ") + "]")
        return Output(text: out, json: ["name": part.displayName, "type": part.mimeType, "text": body,
                                        "links": r.links, "cut": nullable(cut)])
    }

    static func runLinks(_ a: Args, _ ctx: Context) throws -> Output {
        let box = try ctx.box()
        let m = try box.meta(try a.required("id", example: "mbox links 1832"))
        let shown = Render.message(m, box.parsed(m), try textOptions(a), max: 0, from: 0, brief: false)
        let links = shown.json["links"] as? [String] ?? []
        return Fmt.table(["n", "url"], links.enumerated().map { [$0.offset + 1, $0.element] })
    }

    static func runHeaders(_ a: Args, _ ctx: Context) throws -> Output {
        let box = try ctx.box()
        let m = try box.meta(try a.required("id", example: "mbox headers 1832"))
        let headers = box.parsed(m).root.headers
        let noisy = ["received", "arc-", "dkim-", "x-google-", "authentication-results", "x-received", "received-spf",
                     "x-gm-", "x-gmail-received", "domainkey-", "x-ms-exchange-", "x-forefront-", "x-microsoft-", "x-ms-"]
        let shown = a.flag("all") ? headers : headers.filter { h in !noisy.contains { h.name.lowercased().hasPrefix($0) } }
        var lines = shown.map { "\($0.name): \(Fmt.cell(MIME.decodeWords($0.value)))" }
        if shown.count < headers.count { lines.append("[\(headers.count - shown.count) routing headers hidden: --all]") }
        return Output(text: lines.joined(separator: "\n"),
                      json: ["headers": shown.map { ["name": $0.name, "value": MIME.decodeWords($0.value)] }])
    }

    static func runRaw(_ a: Args, _ ctx: Context) throws -> Output {
        let box = try ctx.box()
        let m = try box.meta(try a.required("id", example: "mbox raw 1832"))
        let raw = String(decoding: box.file.rawMessage(m), as: UTF8.self)
        let (s, cut) = TextRender.clip(raw, max: try a.int("max", default: 10000), from: try a.int("from", default: 0))
        return Output(text: s + (cut.map { "\n[\($0)]" } ?? ""), json: ["raw": s, "cut": nullable(cut)])
    }

    static func runEvents(_ a: Args, _ ctx: Context) throws -> Output {
        let box = try ctx.box()
        let candidates = calendarMessages(box)
        let label = try box.label(a.string("label"))
        let query = a.string("query") ?? ""
        let matching = query.isEmpty && label.isEmpty ? candidates : box.filter(query, label: label, sorted: candidates, note: ctx.note)
        // Parsed on all cores, MIME tree only: a big mailbox has thousands of invitations.
        var found = [CalendarEvent?](repeating: nil, count: matching.count)
        found.withUnsafeMutableBufferPointer { buf in
            let b = buf
            DispatchQueue.concurrentPerform(iterations: matching.count) { i in
                b[i] = Render.event(in: MIME.parse(box.file.rawMessage(matching[i])))
            }
        }
        var events = zip(matching, found).compactMap { m, e in e.map { (m, $0) } }
        events.sort { a, b in
            let x = a.1.start ?? .distantPast, y = b.1.start ?? .distantPast
            return x != y ? x > y : a.0.id > b.0.id
        }
        let page = Page(events, offset: try a.int("offset", default: 0), limit: try a.int("limit", default: 20))
        let rows: [[Any]] = page.items.map { item -> [Any] in
            let (m, e) = item
            let kind: String
            switch e.kind {
            case .invitation: kind = "invite"
            case .cancellation: kind = "cancel"
            case .reply: kind = e.answer ?? "reply"
            }
            let start: String = e.allDay ? Fmt.day(e.start) : Fmt.minute(e.start)
            return [m.id, start, kind, e.title, e.location ?? ""]
        }
        return Fmt.table(["id", "start", "kind", "title", "where"], rows, summary: page.summary("events"), meta: page.meta)
    }
}
