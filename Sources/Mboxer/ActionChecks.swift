import AppKit
import MboxCore
import PDFKit

/// Snapshot pages without a picture, run only when asked for: `scripts/snap.sh export,delete-index` uses the app's own
/// actions, answers their panels and alerts as the user would, and compares the files with the mailbox. The panels and alerts
/// stay invisible (`TestRun.hide`). Try the panel's own Save button and its "already exists" question by hand: macOS ignores
/// them while the app is in the background, so here the sheet ends as if they had been pressed.
@MainActor
enum ActionChecks {
    private static let fm = FileManager.default
    private static var page = ""

    private static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        Snapshot.log("SNAPSHOT \(page) \(name): " + (ok ? "ok" : "FAIL \(detail())"))
    }

    /// An empty folder for this page's files, in the snapshot folder.
    private static func scratch(_ dir: String) -> URL {
        let out = URL(fileURLWithPath: dir).appendingPathComponent(page + "-check", isDirectory: true)
        try? fm.removeItem(at: out)
        try? fm.createDirectory(at: out, withIntermediateDirectories: true)
        return out
    }

    private static func wait(_ seconds: Double = 10, until done: () -> Bool) async {
        for _ in 0 ..< Int(seconds * 20) where !done() { try? await Task.sleep(for: .milliseconds(50)) }
    }

    private static func names(_ dir: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() }

    // MARK: export

    static func export(_ model: AppModel, dir: String) async {
        page = "export"
        guard let fixture = model.file?.url else { return check("mailbox", false, "none open") }
        let out = scratch(dir)
        func folder(_ name: String) -> URL {
            let u = out.appendingPathComponent(name, isDirectory: true)
            try? fm.createDirectory(at: u, withIntermediateDirectories: true)
            return u
        }
        // A copy, so that exporting over the open mailbox can be tried.
        let box = out.appendingPathComponent("box.mbox")
        try? fm.copyItem(at: fixture, to: box)
        model.open(box)
        await wait { model.file != nil && !model.indexing }
        model.groupThreads = false
        await wait { !model.filtered.isEmpty }
        guard let file = model.file, model.filtered.count > 3 else { return check("mailbox", false, "not open: \(model.file?.url.path ?? "-"), \(model.messages.count), \(model.filtered.count), \(model.errorMessage ?? "-")") }
        let all = model.messages.sorted { $0.id < $1.id }, original = try? Data(contentsOf: box)
        func raw(_ ms: [MessageMeta]) -> [Data] { ms.map(file.rawMessage) }
        func read(_ urls: [URL]) -> [Data] { urls.compactMap { try? Data(contentsOf: $0) } }

        // Email files
        let eml = folder("eml"), one = [model.filtered[0]], three = Array(model.filtered.prefix(3)).sorted { $0.id < $1.id }
        var r = await answer(model, in: eml, cancel: true) { model.exportSelected([one[0].id]) }
        check("one email, Cancel", names(eml).isEmpty && r.error == nil && r.shown.isEmpty && model.exportProgress == nil, "\(r)")
        r = await answer(model, in: eml) { model.exportSelected([one[0].id]) }
        check("one email", r.error == nil && read(r.shown) == raw(one) && names(eml).count == 1, "\(r)")
        r = await answer(model, in: eml) { model.exportSelected([one[0].id]) }
        check("one email again keeps the first file", read(r.shown) == raw(one) && names(eml).count == 2, "\(names(eml))")
        let several = folder("eml-several")
        model.selection = Set(three.map(\.id))
        r = await answer(model, in: several) { model.exportSelected() }
        check("several emails", r.error == nil && Set(read(r.shown)) == Set(raw(three)) && names(several).count == 3, "\(r)")

        // Mailbox and spreadsheet
        let files = folder("files"), list = files.appendingPathComponent("list.mbox"), old = Data("the old file".utf8)
        func emails(_ u: URL) -> [Data] { (try? MboxFile(url: u)).map { f in MboxScanner.scan(f.data).map(f.rawMessage) } ?? [] }
        /// The blank line between emails belongs to the mailbox format, not to the email.
        func same(_ a: [Data], _ b: [Data]) -> Bool {
            func text(_ d: Data) -> String { String(decoding: d, as: UTF8.self).trimmingCharacters(in: .newlines) }
            return a.map(text) == b.map(text)
        }
        r = await answer(model, in: files, name: "list.mbox", cancel: true) { model.exportMailbox(wholeList: true) }
        check("mailbox, Cancel", names(files).isEmpty && r.error == nil && model.exportProgress == nil, "\(r)")
        r = await answer(model, in: files, name: "list.mbox") { model.exportMailbox(wholeList: true) }
        check("mailbox of \(all.count) emails", r.error == nil && same(emails(list), raw(all)), "\(r), \(emails(list).count) emails")
        try? old.write(to: list)
        r = await answer(model, in: files, name: "list.mbox") { model.exportMailbox(Set(three.map(\.id))) }
        check("mailbox over a file, replaced", r.error == nil && same(emails(list), raw(three)), "\(r)")
        r = await answer(model, in: out, name: "box.mbox") { model.exportMailbox([one[0].id]) }
        check("mailbox over the open one is refused", r.error != nil && (try? Data(contentsOf: box)) == original, "\(r)")
        r = await answer(model, in: files) { model.exportSpreadsheet(wholeList: true) }
        let rows = r.shown.first.flatMap { try? String(contentsOf: $0, encoding: .utf8) }?.components(separatedBy: "\r\n").filter { !$0.isEmpty } ?? []
        check("spreadsheet", r.error == nil && rows.count == all.count + 1, "\(r), \(rows.count) rows")

        // PDF
        let pdf = folder("pdf"), saved = pdf.appendingPathComponent("saved.pdf")
        func text(_ u: URL) -> String { PDFDocument(url: u)?.string?.components(separatedBy: .whitespacesAndNewlines).joined(separator: " ") ?? "" }
        model.groupThreads = true
        await model.filtersSettled()
        model.selection = Set(model.filtered.first { model.threadCount($0) > 1 }.map { [$0.id] } ?? [])
        await wait { model.shownItems.count > 1 }
        let items = model.shownItems
        r = await answer(model, in: pdf, cancel: true) { model.exportShown(conversation: true, pdf: true) }
        check("PDF, Cancel", names(pdf).isEmpty && r.error == nil && model.exportProgress == nil, "\(r)")
        r = await answer(model, in: pdf) { model.exportShown(conversation: true, pdf: true) }
        let whole = r.shown.first.map(text) ?? ""
        check("PDF of \(items.count) emails", r.error == nil && items.count > 1 && items.allSatisfy { whole.contains($0.meta.sender) } && whole.contains(items[0].meta.subject), "\(r), text \(whole.prefix(200))")
        try? old.write(to: saved)
        r = await answer(model, in: pdf, name: "saved.pdf") { model.exportShown(conversation: false, pdf: true) }
        check("PDF over a file, replaced", r.error == nil && text(saved).contains(items.last?.meta.sender ?? "?"), "\(r)")
        r = await answer(model, in: folder("eml-conversation")) { model.exportShown(conversation: true, pdf: false) }
        check("conversation as email files", Set(read(r.shown)) == Set(raw(items.map(\.meta))), "\(r)")
        model.groupThreads = false
        await model.filtersSettled()

        // Attachments
        let atts = folder("attachments"), withFiles = all.filter { !$0.attachments.isEmpty }
        let parts = withFiles.flatMap { ParsedMessage(data: file.rawMessage($0)).allAttachments }
        r = await answer(model, in: atts, cancel: true) { model.saveAttachments(of: Set(withFiles.map(\.id))) }
        check("attachments, Cancel", names(atts).isEmpty && r.error == nil, "\(r)")
        r = await answer(model, in: atts) { model.saveAttachments(of: Set(withFiles.map(\.id))) }
        check("attachments (\(parts.count))", !parts.isEmpty && r.error == nil && read(r.shown) == parts.map { $0.decodedData() }, "\(r)")
        if let part = parts.first {
            let single = atts.appendingPathComponent("single")
            try? old.write(to: single)
            r = await answer(model, in: atts, name: "single", done: { (try? Data(contentsOf: single)) != old }) { model.save(part) }
            check("one attachment over a file, replaced", r.error == nil && (try? Data(contentsOf: single)) == part.decodedData(), "\(r)")
        }

        // The disk fills up: here, no file may grow past 1 KB. An error shows, and the old files stay.
        let full = folder("full")
        model.selection = [one[0].id]
        await wait { model.shownItems.count == 1 }
        for (kind, run) in [("mbox", { model.exportMailbox(wholeList: true) }), ("csv", { model.exportSpreadsheet(wholeList: true) }),
                            ("pdf", { model.exportShown(conversation: false, pdf: true) })] as [(String, () -> Void)] {
            let file = full.appendingPathComponent("old." + kind)
            try? old.write(to: file)
            var limit = rlimit()
            getrlimit(RLIMIT_FSIZE, &limit)
            let usual = limit
            limit.rlim_cur = 1024
            signal(SIGXFSZ, SIG_IGN)
            setrlimit(RLIMIT_FSIZE, &limit)
            r = await answer(model, in: full, name: file.lastPathComponent, run)
            limit = usual
            setrlimit(RLIMIT_FSIZE, &limit)
            check("\(kind) on a full disk keeps the old file", r.error != nil && (try? Data(contentsOf: file)) == old, "\(r)")
        }

        check("mailbox file unchanged", (try? Data(contentsOf: box)) == original)
        model.open(fixture)
        await wait { model.file != nil && !model.indexing }
    }

    // MARK: delete index

    static func deleteIndex(_ model: AppModel, dir: String) async {
        page = "delete-index"
        guard let set = ProcessInfo.processInfo.environment["MBOXER_INDEX_DIR"], IndexStore.directory.path == URL(fileURLWithPath: set).path,
              let fixtures = model.openedURL?.deletingLastPathComponent() else { return check("setup", false, "MBOXER_INDEX_DIR is not set") }
        let ws = Workspace.shared, out = scratch(dir)
        func copy(_ fixture: String, _ name: String) -> URL {
            let to = out.appendingPathComponent(name)
            try? fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.copyItem(at: fixtures.appendingPathComponent(fixture), to: to)
            return to
        }
        func open(_ url: URL) async -> AppModel {
            let m = ws.open([url])
            await wait { m.file != nil && !m.indexing && m.textIndexesDone }
            return m
        }
        /// Names of the mailboxes with an index.
        func indexed() -> Set<String> { Set(IndexStore.stored().map { URL(fileURLWithPath: $0.path).lastPathComponent }) }
        func bytes(_ u: URL) -> Data? { try? Data(contentsOf: u) }

        let a = copy("sample.mbox", "keep.mbox"), b = copy("gallery.mbox", "gone.mbox"), before = bytes(b)
        _ = await open(a)
        var m = await open(b)
        let count = m.messages.count, files = names(IndexStore.directory)
        var text = await choose("Cancel", on: m)
        check("Cancel", text.contains("“gone”") && names(IndexStore.directory) == files && ws.models.contains { $0 === m } && m.messages.count == count, text)
        text = await choose("Delete Index", on: m)
        check("Delete", indexed().isSuperset(of: ["keep.mbox"]) && !indexed().contains("gone.mbox") && names(IndexStore.directory).count < files.count && !ws.models.contains { $0 === m }, "\(indexed()) \(text)")
        check("mailbox file untouched", before != nil && bytes(b) == before)
        m = await open(b)
        check("opens again", m.messages.count == count && indexed().contains("gone.mbox"), "\(m.messages.count) of \(count)")
        ws.close(m)

        // A folder: every mailbox in it is one row of the sidebar.
        let first = copy("plain.mbox", "Mail/first.mbox"), second = copy("inside.mbox", "Mail/second.mbox")
        m = await open(first.deletingLastPathComponent())
        m.switchMailbox(second)
        await wait { m.file != nil && !m.indexing && m.textIndexesDone }
        text = await choose("Delete Index", on: m)
        check("folder", indexed().isDisjoint(with: ["first.mbox", "second.mbox"]) && indexed().contains("keep.mbox") && bytes(first) != nil && bytes(second) != nil && text.contains("2 mailboxes in “Mail”"), "\(indexed()) \(text)")

        // An archive that is gone since: Mboxer's copy is the last one, and the alert has to say so.
        let zip = out.appendingPathComponent("takeout.zip"), p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.arguments = ["-q", "-j", zip.path, copy("plain.mbox", "zip/Inbox.mbox").path, copy("inside.mbox", "zip/Sent.mbox").path]
        try? p.run()
        p.waitUntilExit()
        m = await open(zip)
        try? fm.removeItem(at: zip)
        let unpacked = IndexStore.directory.appendingPathComponent("Unpacked")
        check("archive unpacked", names(unpacked).count == 1 && indexed().contains("Inbox.mbox"), "\(indexed())")
        text = await choose("Cancel", on: m)
        check("archive, Cancel", names(unpacked).count == 1 && text.contains("this email is gone"), text)
        text = await choose("Delete Index", on: m)
        check("archive", names(unpacked).isEmpty && indexed().isDisjoint(with: ["Inbox.mbox", "Sent.mbox"]) && indexed().contains("keep.mbox"), "\(indexed())")

        let maildir = copy("Maildir", "Maildir"), mail = names(maildir.appendingPathComponent("cur"))
        m = await open(maildir)
        let copies = IndexStore.directory.appendingPathComponent("Maildir")
        check("Maildir copied", !names(copies).isEmpty)
        text = await choose("Delete Index", on: m)
        check("Maildir", names(copies).isEmpty && names(maildir.appendingPathComponent("cur")) == mail && text.contains("this email is gone"), text)

        if let keep = ws.model(for: a) { ws.close(keep) }
        _ = await open(fixtures.appendingPathComponent("sample.mbox"))
    }

    /// Picks Delete Index… in the sidebar menu of `m`, then `button` in its alert. Returns what the alert said.
    private static func choose(_ button: String, on m: AppModel) async -> String {
        guard let row = Workspace.shared.models.firstIndex(where: { $0 === m }), let window = Snapshot.mainWindow else { return "no mailbox" }
        try? await Task.sleep(for: .milliseconds(500))   // the sidebar draws the new row
        let lists = window.contentView.map { Snapshot.tables(in: $0) } ?? []   // the sidebar is the leftmost; the emails can be an outline too
        guard let list = lists.filter({ $0 is NSOutlineView }).min(by: { $0.convert(NSPoint.zero, to: nil).x < $1.convert(NSPoint.zero, to: nil).x }) else { return "no sidebar" }
        let r = list.rect(ofRow: row + 1), at = list.convert(NSPoint(x: r.midX, y: r.midY), to: nil)   // below the section's title
        guard let click = NSEvent.mouseEvent(with: .rightMouseDown, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1),
              let found = list.menu(for: click) else { return "no menu" }   // the menu itself never opens: it would cover the user's windows
        nonisolated(unsafe) let menu = found   // used on the main thread only
        menu.update()
        guard let item = menu.items.firstIndex(where: { $0.title == "Delete Index…" }) else { return "no menu item: \(menu.items.map(\.title))" }
        var said = "", closed = false
        let timer = Timer(timeInterval: 0.05, repeats: true) { _ in   // runs while the alert blocks everything else
            MainActor.assumeIsolated {
                guard said.isEmpty, let alert = NSApp.modalWindow, alert.isVisible else { return }
                func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
                let all = alert.contentView.map(views) ?? []
                said = all.compactMap { ($0 as? NSTextField)?.stringValue }.filter { !$0.isEmpty }.joined(separator: " | ")
                Snapshot.log("SNAPSHOT \(page) alert (level \(alert.level.rawValue)): \(said)")
                if let b = all.compactMap({ $0 as? NSButton }).first(where: { $0.title == button }) { b.performClick(nil) } else { NSApp.abortModal() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.perform { MainActor.assumeIsolated { menu.performActionForItem(at: item); closed = true } }
        await wait { closed && !said.isEmpty }
        timer.invalidate()
        try? await Task.sleep(for: .milliseconds(300))   // time for a stopped index task to write again
        return said
    }

    /// Runs `action`, answers the panel it opens, and waits for the result: files shown in Finder, an error, or `done`.
    private static func answer(_ model: AppModel, in folder: URL, name: String? = nil, cancel: Bool = false,
                               done: (() -> Bool)? = nil, _ action: () -> Void) async -> (shown: [URL], error: String?) {
        let before = TestRun.shownInFinder.count
        TestRun.panelAnswer = (folder, name)
        defer { TestRun.panelAnswer = nil }
        action()
        await wait { Snapshot.mainWindow?.attachedSheet is NSSavePanel }
        guard let window = Snapshot.mainWindow, let panel = window.attachedSheet as? NSSavePanel else { return ([], "no panel") }
        await wait { panel.url?.path.contains(folder.lastPathComponent) == true }
        if cancel { panel.cancel(nil) } else { window.endSheet(panel, returnCode: .OK) }
        await wait { window.attachedSheet !== panel }
        if cancel {
            try? await Task.sleep(for: .milliseconds(300))   // time for a wrong export to start
        } else {
            await wait { model.errorMessage != nil || done?() ?? (TestRun.shownInFinder.count > before) }
        }
        let error = model.errorMessage
        model.errorMessage = nil   // closes the app's error alert
        await wait { window.attachedSheet == nil && model.exportProgress == nil }
        return (Array(TestRun.shownInFinder.dropFirst(before)), error)
    }
}
