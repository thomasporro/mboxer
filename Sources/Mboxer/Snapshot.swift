import AppKit
import MboxCore

/// Snapshot mode: `MBOXER_SNAPSHOT=<dir> Mboxer <fixture.mbox>` saves one PNG per page in light and dark, then quits.
/// `MBOXER_SNAPSHOT_PAGES=list,reader` limits the pages; `MBOXER_READER=<subject words>` picks the reader's email; `MBOXER_SEARCH=<query>` the search pages' query. Never point it at a private mailbox.
@MainActor
enum Snapshot {
    static let dir = ProcessInfo.processInfo.environment["MBOXER_SNAPSHOT"]
    /// Without Screen Recording, snapshots fall back to drawing the view tree, which loses content inside Liquid Glass
    /// (icons vanish, text dims). Draw the pre-macOS 26 material look instead, so the PNGs show what is really there.
    /// The app itself may lack the permission while `screencapture`, run from a terminal that has it, still works.
    static let flatGlass = dir != nil && !CGPreflightScreenCaptureAccess() && !canScreencapture

    private static var canScreencapture: Bool {
        let path = NSTemporaryDirectory() + "mboxer-capture-probe-\(ProcessInfo.processInfo.processIdentifier).png"
        try? FileManager.default.removeItem(atPath: path)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-R0,0,1,1", path]
        try? p.run()
        p.waitUntilExit()
        return FileManager.default.fileExists(atPath: path)
    }
    static let openSettings = Notification.Name("MboxerSnapshotOpenSettings")
    static let openWelcome = Notification.Name("MboxerSnapshotOpenWelcome")
    static func tables(in v: NSView) -> [NSTableView] {
        (v as? NSTableView).map { [$0] } ?? v.subviews.flatMap { tables(in: $0) }
    }

    static let allPages = ["empty", "indexing", "list", "reader", "conversation", "search", "save-search", "search-none", "multi", "settings", "find", "search-options", "loading", "years", "original", "people", "mailboxes", "welcome", "unpacking", "gallery-off", "gallery", "gallery-narrow", "gallery-documents", "gallery-type", "statistics", "trust", "trust-online", "trust-warn", "summary", "conversation-ask", "quick-find", "quick-find-threads", "quick-find-people", "quick-find-highlight", "quick-find-search", "quick-find-open", "quick-find-ask"]
    /// The "loading" page shows the reader's skeleton instead of the email.
    static var forceLoading = false
    nonisolated(unsafe) static var openDelivery = false   // "trust": the reader's Delivery section starts open

    static func run(_ model: AppModel, dir: String, fixture: URL?) async {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let wanted = ProcessInfo.processInfo.environment["MBOXER_SNAPSHOT_PAGES"].flatMap { $0.isEmpty ? nil : $0 }?.split(separator: ",").map(String.init) ?? allPages
        let savedGroup = model.groupThreads   // restored at the end: snapshots must not change the user's settings
        for _ in 0 ..< 100 where model.file == nil && fixture != nil { try? await Task.sleep(for: .milliseconds(100)) }   // launch open
        // macOS leaves the launch window of a background app hidden.
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) { TestRun.show(w) } else { log("SNAPSHOT main window: FAIL (not found)") }
        // MBOXER_WINDOW=900x520 snapshots a smaller window (cramped panes).
        let size = ProcessInfo.processInfo.environment["MBOXER_WINDOW"]?.split(separator: "x").compactMap { Double($0) }
        mainWindow?.setContentSize(size?.count == 2 ? NSSize(width: size![0], height: size![1]) : NSSize(width: 1300, height: 860))
        if wanted.contains("export") { await ActionChecks.export(model, dir: dir) }
        if wanted.contains("delete-index") { await ActionChecks.deleteIndex(model, dir: dir) }
        for (mode, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: look)
            for page in allPages where wanted.contains(page) {
                if page == "empty" { model.close() } else if page == "indexing" || page == "unpacking" { model.previewIndexing(unpacking: page == "unpacking") }
                else if model.file == nil, let fixture { model.open(fixture) }
                while model.indexing && page != "indexing" && page != "unpacking" { try? await Task.sleep(for: .milliseconds(100)) }
                let label = page == "trust-warn" ? "Spam" : ""   // the spoofed email lives in Spam; every other page shows all mail
                if model.selectedLabel != label { model.selectedLabel = label }
                model.groupThreads = page.hasPrefix("conversation") || page == "quick-find-threads"
                model.savedSearches = (page == "search" || page == "save-search")
                    ? [SavedSearch(name: "Invoices", query: "fattura has:attachment")]
                    : []
                model.searchText = page == "search-none" ? "zzqx-no-match" : page == "gallery-type" ? "type:pdf" : (page == "search" || page == "save-search") ? (ProcessInfo.processInfo.environment["MBOXER_SEARCH"] ?? "cucina") : ""
                model.selectedYear = page == "years" ? model.yearCounts.dropFirst().first?.year : nil
                model.showFind = page == "find"
                forceLoading = page == "loading"
                model.findText = page == "find" ? "sabato" : ""
                await model.filtersSettled()
                model.showPeople = page == "people"
                UserDefaults.standard.set(page.hasPrefix("gallery") && page != "gallery-off" || page == "settings" && SettingsRequest.shared.tab == "attachments", forKey: AppModel.galleryKey)   // attachments: the attachment toggles live
                if page.hasPrefix("gallery") {
                    model.page = .attachments
                    model.galleryKind = page == "gallery-documents" ? .document : nil
                    UserDefaults.standard.set(true, forKey: AppModel.imageTextKey)   // the default; an earlier run may have left it off
                    UserDefaults.standard.set(true, forKey: AppModel.scanTextKey)
                    model.galleryChanged(AppModel.galleryOn)
                    for _ in 0 ..< 100 where model.galleryItems == nil && AppModel.galleryOn { try? await Task.sleep(for: .milliseconds(100)) }
                    if page == "gallery-type" { log("SNAPSHOT gallery-type: shown \(model.galleryShown.map(\.name))") }   // S-150
                    if page == "gallery-documents" {   // S-149: PDFs only
                        model.galleryDocType = .pdf
                        log("SNAPSHOT gallery-documents: types \(model.galleryDocTypes.map { "\($0.type)=\($0.count)" }), shown \(model.galleryShown.map(\.name))")
                    }
                    model.gallerySelection = model.galleryShown.first.map { [$0.id] } ?? []
                    try? await Task.sleep(for: .seconds(1))   // thumbnails
                    if page == "gallery" {   // turning the gallery on starts image text without reopening (S-120)
                        log("SNAPSHOT gallery: image text started: \(model.imageTextProgress != nil || model.imageIndex != nil)")
                    }
                } else if page == "statistics" {
                    model.page = .statistics
                    try? await Task.sleep(for: .milliseconds(500))   // counted off the main thread
                } else if model.page == .attachments || model.page == .statistics { model.page = .mail }
                if page == "people" {
                    for _ in 0 ..< 50 where model.people.all.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
                    // an address of a grouped person, so the row shows opened (S-102)
                    model.selectedPerson = (model.people.persons.first { !$0.addresses.isEmpty }?.addresses.last ?? model.people.persons.first)?.id
                }
                openDelivery = page == "trust" || page == "trust-online"
                UserDefaults.standard.set(page == "trust-online", forKey: OnlineCheck.key)   // off: the panel says how to turn it on
                for _ in 0 ..< 30 where model.filtered.isEmpty && (page.hasPrefix("trust") || page == "summary") { try? await Task.sleep(for: .milliseconds(100)) }
                let ids = model.filtered.map(\.id)
                switch page {
                case "trust": model.selection = Set(model.filtered.first { $0.subject == "Preventivo cucina" }.map { [$0.id] } ?? [])
                case "trust-online":
                    if let file = model.file, let m = model.filtered.first(where: { $0.subject == "Preventivo cucina" }) {
                        OnlineCheck.seed(m, in: file, .init(text: "Checked again online: signature valid (key from studio-rossi.it). studio-rossi.it’s DMARC policy: reject.", tone: "ok"))
                        model.selection = [m.id]
                    }
                case "trust-warn": model.selection = Set(ids.prefix(1))
                case "quick-find":   // ⌘K with matches; ↓ is posted to the window to check the arrows reach the panel (S-117)
                    model.selection = []
                    model.quickFind.show()
                    try? await Task.sleep(for: .milliseconds(300))
                    model.quickFind.text = "preventivo"
                    for _ in 0 ..< 30 where model.quickFind.emails.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
                    let down = String(UnicodeScalar(UInt16(NSDownArrowFunctionKey))!)
                    if let w = mainWindow, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                    windowNumber: w.windowNumber, context: nil, characters: down,
                                                                    charactersIgnoringModifiers: down, isARepeat: false, keyCode: 125) { NSApp.postEvent(e, atStart: false) }
                    try? await Task.sleep(for: .milliseconds(300))
                    log("SNAPSHOT quick-find: \(model.quickFind.emails.count) emails, ↓ moved the highlight: \(model.quickFind.highlight == 1)")
                case "quick-find-threads":   // conversations grouped: one row per conversation with a match (S-125)
                    model.selection = []
                    model.quickFind.show()
                    model.quickFind.text = "preventivo"
                    model.quickFind.textChanged(model)
                    for _ in 0 ..< 30 where model.quickFind.searching { try? await Task.sleep(for: .milliseconds(100)) }
                    let rows = model.quickFind.emails.compactMap { model.meta($0.id) }
                    log("SNAPSHOT quick-find-threads: \(rows.count) rows, \(Set(rows.map(\.thread)).count) conversations, counts \(rows.map(model.threadCount))")
                case "quick-find-people":   // "@an": people to pick, as under the Search field; picking fills the name in (S-127)
                    model.selection = []
                    model.quickFind.show()
                    model.quickFind.text = "@an"
                    model.quickFind.textChanged(model)
                    for _ in 0 ..< 30 where model.quickFind.searching { try? await Task.sleep(for: .milliseconds(100)) }
                    let people = model.quickFind.rows(ask: model.ask, aiOn: false, people: model.people).filter { if case .person = $0 { true } else { false } }
                    if let first = people.first, case .person(_, let filled) = first {
                        log("SNAPSHOT quick-find-people: \(people.count) people, picking fills \"\(filled)\"")
                    } else { log("SNAPSHOT quick-find-people: no people") }
                case "quick-find-highlight":   // Return on an email: the reader marks the words, the list keeps its search (S-126)
                    model.selection = []
                    model.quickFind.show()
                    model.quickFind.text = "sabato cena"
                    model.quickFind.textChanged(model)
                    for _ in 0 ..< 30 where model.quickFind.searching { try? await Task.sleep(for: .milliseconds(100)) }
                    if let first = model.quickFind.emails.first { model.run(.email(first.id)) }
                    try? await Task.sleep(for: .milliseconds(800))
                    let marks = try? await ReaderWeb.view?.evaluateJavaScript("document.querySelectorAll('mark.mbv-hit').length") as? Int
                    log("SNAPSHOT quick-find-highlight: list search \"\(model.searchText)\", marks \(marks ?? -1)")
                case "quick-find-search":   // typed words become filters; Search puts them in the field and the chips (S-123)
                    model.selection = []
                    model.quickFind.show()
                    model.quickFind.text = "luca fattura pdf"
                    model.quickFind.textChanged(model)
                    for _ in 0 ..< 30 where model.quickFind.searching { try? await Task.sleep(for: .milliseconds(100)) }
                    let runs = model.quickFind.query
                    model.run(.search)
                    await model.filtersSettled()
                    log("SNAPSHOT quick-find-search: runs \(runs), field \(model.searchText == runs), \(model.filtered.count) emails")
                case "quick-find-open":   // an email far below the fold: openEmail must center it in the list (S-119, S-134)
                    model.selection = []
                    if ProcessInfo.processInfo.environment["MBOXER_THREADS"] == "1" { model.groupThreads = true }
                    if !ids.isEmpty { model.openEmail(ids[ids.count * 2 / 3]) }
                    try? await Task.sleep(for: .milliseconds(500))
                    let table = mainWindow?.contentView.flatMap { Self.tables(in: $0) }?.first { $0.selectedRow >= 0 }
                    // where the row sits in the visible part: 0 top edge (under the header), 0.5 middle (S-134)
                    let at = table.map { t in (t.rect(ofRow: t.selectedRow).midY - t.visibleRect.minY) / t.visibleRect.height } ?? -1
                    log("SNAPSHOT quick-find-open: row \(table?.selectedRow ?? -1) of \(ids.count), grouped \(model.groupThreads), at \(String(format: "%.2f", at)) of the visible list")
                case "quick-find-ask":   // a canned answer: snapshots never run the model
                    model.selection = []
                    if let m = model.filtered.first(where: { $0.subject == "Fattura novembre" }) {
                        model.ask = AppModel.Ask(question: "When did Luca send the November invoice?", query: "person:luca fattura OR invoice",
                                                 sources: [AppModel.AskSource(id: m.id, from: m.sender, subject: m.subject, date: m.date,
                                                                              snippet: "In allegato la fattura di novembre.")],
                                                 answer: "Luca Bianchi sent the November invoice on Thursday, as a PDF attachment [1].")
                    }
                    model.quickFind.text = model.ask.question
                    model.quickFind.show(ask: true)
                    model.quickFind.asking = true
                case "summary":   // a canned summary: snapshots never run the model
                    model.selection = Set(model.filtered.first { $0.subject == "Preventivo cucina" }.map { [$0.id] } ?? [])
                    for _ in 0 ..< 30 where model.shownItems.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
                    if let first = model.shownItems.first?.id {
                        model.showCannedSummary("Anna sends the updated quote for the kitchen and signs off; no reply is needed yet.", key: first)
                    }
                case "reader", "original":   // MBOXER_READER=<subject words> picks that email; else the first with attachments (To, Cc, chips)
                    let want = ProcessInfo.processInfo.environment["MBOXER_READER"]
                    model.selection = Set(model.filtered.first { want.map($0.subject.contains) ?? !$0.attachments.isEmpty }.map { [$0.id] } ?? [])
                case "search", "save-search": model.selection = Set(ids.last.map { [$0] } ?? [])   // oldest match ("Preventivo cucina") has the word in its body
                case "loading": model.selection = Set(ids.prefix(1))
                case "find": model.selection = Set(ids.prefix(1))
                case "conversation-ask":   // a canned answer citing the thread's emails: snapshots never run the model (S-122)
                    model.selection = Set(model.filtered.first { model.threadCount($0) > 1 }.map { [$0.id] } ?? [])
                    for _ in 0 ..< 30 where model.shownItems.count < 2 { try? await Task.sleep(for: .milliseconds(100)) }
                    let items = model.shownItems
                    if let first = items.first {
                        model.openThreadAsk(first.id)
                        model.threadAsk = AppModel.Ask(question: "What did they agree on?",
                                                       sources: items.map { AppModel.AskSource(id: $0.id, from: $0.meta.sender, subject: $0.meta.subject, date: $0.meta.date, snippet: "") },
                                                       answer: "They agreed to meet on Saturday morning [1], and to bring the drawings [2].")
                    }
                case "conversation": model.selection = Set(model.filtered.first { model.threadCount($0) > 1 }.map { [$0.id] } ?? [])
                case "multi": model.selection = Set(ids.prefix(3))
                case "gallery", "gallery-documents", "gallery-type": model.selection = Set(model.galleryShown.first.map { [$0.message] } ?? [])
                default: model.selection = []
                }
                if page == "settings" {
                    NotificationCenter.default.post(name: openSettings, object: nil)
                    if SettingsRequest.shared.tab == "shortcuts" {   // every standard shortcut parses, reads back the same, and is unique (S-135)
                        let texts = Shortcuts.all.map(\.standard)
                        let parsed = texts.filter { Shortcuts.parse($0) != nil }.count
                        let same = Shortcuts.all.filter { Shortcuts.text($0.id, Shortcuts.decode(Shortcuts.encode([$0.id: $0.standard]))) == $0.standard }.count
                        log("SNAPSHOT shortcuts: \(texts.count) commands, \(parsed) parse, \(same) round-trip, \(texts.count - Set(texts).count) clashes")
                        // a change reaches the menu at once: remap Clear Filters, read the menu item, put it back
                        func item(_ t: String, _ m: NSMenu?) -> NSMenuItem? {
                            for i in m?.items ?? [] { if i.title == t { return i }; if let f = item(t, i.submenu) { return f } }
                            return nil
                        }
                        let saved = UserDefaults.standard.string(forKey: Shortcuts.key)
                        UserDefaults.standard.set(Shortcuts.encode(["clearFilters": "⌃⌘J"]), forKey: Shortcuts.key)
                        try? await Task.sleep(for: .milliseconds(300))
                        model.searchText = "x"   // so Clear Filters is on
                        try? await Task.sleep(for: .milliseconds(300))
                        let press = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .command], timestamp: 0,
                                                     windowNumber: mainWindow?.windowNumber ?? 0, context: nil, characters: "\u{0A}",
                                                     charactersIgnoringModifiers: "j", isARepeat: false, keyCode: 38)
                        let handled = press.map { NSApp.mainMenu?.performKeyEquivalent(with: $0) ?? false } ?? false
                        try? await Task.sleep(for: .milliseconds(200))
                        let it = item("Clear Filters", NSApp.mainMenu)
                        log("SNAPSHOT shortcuts live: ⌃⌘J handled \(handled), search cleared \(model.searchText.isEmpty), menu shows '\(it?.keyEquivalent ?? "?")'")
                        model.searchText = ""
                        UserDefaults.standard.set(saved, forKey: Shortcuts.key)
                    }
                }
                if page == "welcome" { NotificationCenter.default.post(name: openWelcome, object: nil) }
                model.showSearchOptions = page == "search-options"
                model.savedSearchSheet = page == "save-search" ? .save : nil
                if page == "original" { try? await Task.sleep(for: .milliseconds(300)); model.showOriginal() }
                var second: AppModel?   // "mailboxes": a second open mailbox in the sidebar (S-087)
                if page == "mailboxes", let fixture {
                    second = Workspace.shared.open([fixture.deletingLastPathComponent().appendingPathComponent("plain.mbox")])
                    while second?.indexing == true { try? await Task.sleep(for: .milliseconds(100)) }
                    Workspace.shared.current = model
                }
                let fullSize = mainWindow?.contentLayoutRect.size
                if page == "gallery-narrow" { mainWindow?.setContentSize(NSSize(width: 900, height: fullSize?.height ?? 860)) }   // the window's minimum (S-113)
                try? await Task.sleep(for: .milliseconds(1500))   // let lists, web views and glass settle
                let main = mainWindow
                let settings = NSApp.windows.first { $0.isVisible && $0 !== main && $0.frame.width > 200 && $0.title != WelcomeView.title }
                let popover = NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
                let original = NSApp.windows.first { $0.isVisible && $0.title.hasPrefix("Original") }
                let welcome = NSApp.windows.first { $0.isVisible && $0.title == WelcomeView.title }
                let window = page == "settings" ? settings : page == "search-options" ? popover : page == "original" ? original
                    : page == "welcome" ? welcome : main
                if let window { capture(window, "\(dir)/\(page)-\(mode).png") } else { log("SNAPSHOT \(page)-\(mode): no window; \(NSApp.windows.map { "\(type(of: $0)) \($0.title) vis=\($0.isVisible) main=\($0.canBecomeMain)" })") }
                if page == "gallery-narrow", let fullSize { mainWindow?.setContentSize(fullSize) }
                if page == "search", mode == "light" { await sidebarClicks() }   // after the capture: the clicks change the page
                if page == "people", mode == "light" { await peopleReturn(model) }
                settings?.close()
                original?.close()
                welcome?.close()
                model.showSearchOptions = false
                model.savedSearchSheet = nil
                model.quickFind.close()
                model.closeThreadAsk()
                if page == "indexing" || page == "unpacking" { model.close() }
                if let second { Workspace.shared.close(second) }
                if page == "mailboxes", mode == "light", let fixture { await restoreCheck(fixture.deletingLastPathComponent(), shown: model) }
            }
        }
        model.groupThreads = savedGroup
        log("SNAPSHOT done \(dir)")
        NSApp.terminate(nil)
    }

    /// S-145: a folder of mailboxes, saved and restored (in a scratch defaults domain), comes back as the whole folder
    /// showing the mailbox it showed; a path gone since quit is skipped.
    static func restoreCheck(_ dir: URL, shown model: AppModel) async {
        let ws = Workspace.shared, suite = "mboxer-snapshot-\(UUID().uuidString)"
        guard let d = UserDefaults(suiteName: suite) else { return }
        defer { d.removePersistentDomain(forName: suite); ws.current = model }
        let m = ws.open([dir])
        let count = m.folder?.mailboxes.count ?? 0, other = m.folder?.mailboxes.last
        if let other { m.switchMailbox(other) }
        ws.save(to: d)
        d.set((d.array(forKey: "openMailboxGroups") ?? []) + [["open": ["/gone/since/quit.mbox"]]], forKey: "openMailboxGroups")
        ws.close(m)
        let before = ws.models.count
        ws.restore(from: d)
        let back = ws.model(for: dir)
        log("SNAPSHOT restore folder: \(back?.folder?.mailboxes.count ?? 0) of \(count) mailboxes, shows the saved one \(back?.openedURL == other), models +\(ws.models.count - before) (1 expected)")
        if let back { ws.close(back) }
    }

    /// Clicks every sidebar row from Mailboxes down, with real mouse events. A row whose ForEach id is not its
    /// selection tag snaps back to the old row, so a click on it does nothing (saved searches did).
    static func sidebarClicks() async {
        guard let w = mainWindow, let outline = w.contentView.flatMap({ tables(in: $0) })?.compactMap({ $0 as? NSOutlineView }).first
        else { return log("SNAPSHOT sidebar clicks: no sidebar") }
        func isHeader(_ r: Int) -> Bool { outline.item(atRow: r).map { outline.delegate?.outlineView?(outline, isGroupItem: $0) ?? false } ?? false }
        // Open Mailboxes and the folder's mailboxes come first and switch mailbox instead of staying selected.
        let headers = (0 ..< outline.numberOfRows).filter(isHeader)
        guard headers.count > 1 else { return log("SNAPSHOT sidebar clicks: no sections") }
        var clicked = 0, stuck: [Int] = []
        for row in (headers[1] ..< outline.numberOfRows) where !isHeader(row) {
            outline.scrollRowToVisible(row)
            let r = outline.rect(ofRow: row), at = outline.convert(NSPoint(x: r.midX, y: r.midY), to: nil)
            func mouse(_ t: NSEvent.EventType) -> NSEvent? {
                NSEvent.mouseEvent(with: t, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            }
            if let up = mouse(.leftMouseUp) { NSApp.postEvent(up, atStart: false) }   // queued first: the table's mouse-down loop waits for it
            if let down = mouse(.leftMouseDown) { w.sendEvent(down) }
            try? await Task.sleep(for: .milliseconds(300))
            clicked += 1
            if outline.selectedRow != row { stuck.append(row) }
        }
        log("SNAPSHOT sidebar clicks: \(clicked) rows, " + (stuck.isEmpty ? "all select" : "STUCK rows \(stuck.map(String.init).joined(separator: ", "))"))
    }

    /// People with the keyboard: click a person, Return shows their messages; back on People, ↓ then Return must show
    /// the next person's, not the first one's again (the bug: Return kept the person picked first).
    static func peopleReturn(_ model: AppModel) async {
        guard let w = mainWindow else { return log("SNAPSHOT people return: no window") }
        func key(_ code: UInt16, _ chars: String) {
            for t in [NSEvent.EventType.keyDown, .keyUp] {
                if let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: w.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                            isARepeat: false, keyCode: code) { NSApp.sendEvent(e) }
            }
        }
        func person(_ table: NSTableView, _ row: Int) -> Person? { ((table as? NSOutlineView)?.item(atRow: row) as AnyObject?).flatMap { Mirror(reflecting: $0).children.first { $0.label == "person" }?.value as? Person } }
        var shown: [String] = []
        for step in 0 ..< 3 {
            model.showPeople = true
            try? await Task.sleep(for: .milliseconds(600))
            // Looked up each time: Return leaves the page, and coming back builds a new table.
            guard let table = w.contentView.flatMap({ tables(in: $0) })?.first(where: { $0.tableColumns.count > 2 }), table.numberOfRows > 2
            else { return log("SNAPSHOT people return: no table") }
            if step != 1 {
                let r = table.rect(ofRow: step == 0 ? 0 : 2), at = table.convert(NSPoint(x: r.midX, y: r.midY), to: nil)
                for t in [NSEvent.EventType.leftMouseUp, .leftMouseDown] {
                    guard let e = NSEvent.mouseEvent(with: t, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
                    if t == .leftMouseUp { NSApp.postEvent(e, atStart: false) } else { w.sendEvent(e) }
                }
            } else {
                w.makeFirstResponder(table)
                key(125, String(UnicodeScalar(NSDownArrowFunctionKey)!))
            }
            // The keyboard focus follows a click a moment later. After ↓, Return comes at once: no time for the detail pane to redraw.
            if step != 1 { try? await Task.sleep(for: .milliseconds(100)) }
            let want = person(table, step)?.address ?? "?"   // the row clicked, or reached with ↓
            key(36, "\r")
            try? await Task.sleep(for: .milliseconds(400))
            shown.append(model.searchText.contains(want) ? "ok" : "WRONG (wanted \(want), got \(model.searchText.prefix(60)))")
        }
        model.searchText = ""
        log("SNAPSHOT people return: click+Return \(shown[0]), ↓+Return \(shown[1]), click another+Return \(shown[2])")
    }

    static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.canBecomeMain && $0.title != "General" && !$0.title.contains("Settings")
            && $0.title != WelcomeView.title }
    }

    static func capture(_ w: NSWindow, _ path: String) {
        TestRun.show(w)
        GridProbes.shared.write(to: path.replacingOccurrences(of: ".png", with: "-layout.json"), window: w.contentView?.bounds.size ?? .zero)
        try? FileManager.default.removeItem(atPath: path)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l", "\(w.windowNumber)", path]
        try? p.run()
        p.waitUntilExit()
        if FileManager.default.fileExists(atPath: path) { return log("SNAPSHOT \(path)") }
        // No Screen Recording permission: draw the view hierarchy (no glass, no web content).
        guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return log("SNAPSHOT \(path): failed") }
        v.cacheDisplay(in: v.bounds, to: rep)
        // The window's own background isn't part of the view tree: paint it behind, or dark pages come out transparent (white).
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        w.effectiveAppearance.performAsCurrentDrawingAppearance { NSColor.windowBackgroundColor.set() }
        NSRect(origin: .zero, size: rep.size).fill(using: .destinationOver)
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        log("SNAPSHOT \(path) (fallback: no Screen Recording permission)")
    }

    nonisolated static func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }
}
