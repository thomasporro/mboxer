import AppKit
import MboxCore
import SwiftUI

struct LabelCount: Identifiable, Hashable {
    let name: String
    let count: Int
    var id: String { name }
}

final class CancelFlag: @unchecked Sendable {
    var cancelled = false
}

@MainActor
@Observable
final class AppModel {
    private(set) var file: MboxFile?
    private(set) var messages: [MessageMeta] = []   // in sortOrder
    private(set) var filtered: [MessageMeta] = []
    /// Changes with every new result set: the AppKit table reloads, the two-line SwiftUI list is rebuilt via `.id`
    /// (diffing 21k rows on the main thread froze typing for up to 0.3 s).
    private(set) var rowsVersion = 0
    /// Most frequent senders in `filtered` (From chip), computed with it off the main thread.
    private(set) var topSenders: [TopSender] = []
    /// Everyone in the mailbox, for the suggestions under Search.
    private(set) var people = People()
    private(set) var labelCounts: [LabelCount] = []
    private(set) var failedCount = 0
    private(set) var indexing = false
    private(set) var progress = 0.0
    private(set) var indexingFound = 0      // messages found so far while indexing
    private(set) var indexingName = ""      // mailbox being opened
    private(set) var info = ""
    private(set) var bodySearching = false
    private(set) var bodyIndexProgress: Double?      // non-nil while the body index builds
    private(set) var exportProgress: (done: Int, total: Int)?
    var errorMessage: String?
    var errorTitle = "Couldn't Open Mailbox"
    var previewURL: URL?
    var sortOrder = [KeyPathComparator(\MessageMeta.sortDate, order: .reverse)] {
        didSet { resort() }
    }
    var selection = Set<Int>() { didSet { if selection != oldValue { loadReader() } } }
    var selectedLabel = "" { didSet { refilter() } }   // "" = all messages
    var searchText = "" { didSet { scheduleBodySearch(); refilter(debounce: true) } }
    /// Find in Message bar over the reader, and its text (kept between messages).
    var showFind = false
    var findText = ""
    /// Gmail-style "search options" panel under the search field.
    var showSearchOptions = false
    /// Parsed message shown in the reader. Kept here, not in view state, because the split view
    /// recreates its children and would reset (and endlessly restart) a view-owned load.
    private(set) var reading: ParsedMessage?
    private(set) var readingID: Int?
    /// Message whose remote images the user chose to load (opt-in, one message at a time).
    var remoteImagesID: Int?
    /// All emails of the selected conversation, oldest first (grouping on, thread with several messages).
    private(set) var conversation: [ConversationItem]?
    let snippets = SnippetStore()
    var groupThreads = UserDefaults.standard.bool(forKey: "groupThreads") {
        didSet { UserDefaults.standard.set(groupThreads, forKey: "groupThreads"); refilter(); loadReader() }
    }
    /// Messages of the selected conversation, newest first (empty unless grouping and the thread has several).
    private(set) var threadMessages: [MessageMeta] = []
    @ObservationIgnored private var threadIDs: [String: [Int]] = [:]

    @ObservationIgnored private var byID: [MessageMeta] = []
    @ObservationIgnored private var fields: [SearchFields] = []
    @ObservationIgnored private var textHits: [String: Set<Int>] = [:]   // body-index hits per search word, kept while typing
    @ObservationIgnored private var bodyIndex: BodyIndex?
    @ObservationIgnored private var bodyIndexFlag: CancelFlag?
    @ObservationIgnored private var bodySearchTask: Task<Void, Never>?
    @ObservationIgnored private var exportFlag: CancelFlag?
    @ObservationIgnored private var openFlag: CancelFlag?
    @ObservationIgnored private var filterTask: Task<Void, Never>?
    @ObservationIgnored private var sortTask: Task<Void, Never>?   // the open in progress; a newer open or close() cancels it
    private static let lastMailboxKey = "lastMailboxPath"
    private static let recentKey = "recentMailboxes"
    /// Paths of mailboxes opened before, newest first (snapshot mode starts empty and saves nothing).
    private(set) var recentPaths: [String] = Snapshot.dir == nil
        ? UserDefaults.standard.stringArray(forKey: recentKey) ?? UserDefaults.standard.string(forKey: lastMailboxKey).map { [$0] } ?? []
        : []
    var recentMailboxes: [URL] {
        recentPaths.filter { FileManager.default.fileExists(atPath: $0) }.prefix(5).map { URL(fileURLWithPath: $0) }
    }

    func meta(_ id: Int) -> MessageMeta? { byID.indices.contains(id) ? byID[id] : nil }
    func threadCount(_ m: MessageMeta) -> Int { threadIDs[m.thread]?.count ?? 1 }

    // MARK: opening

    func openPanel() {
        let panel = NSOpenPanel()
        panel.message = "Choose an mbox file"
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func openLast() {
        guard let p = UserDefaults.standard.string(forKey: Self.lastMailboxKey), FileManager.default.fileExists(atPath: p) else { return }
        open(URL(fileURLWithPath: p))
    }

    /// Back to the empty window: no mailbox open.
    func close() {
        openFlag?.cancelled = true
        openFlag = nil
        sortTask?.cancel()
        filterTask?.cancel()
        bodyIndexFlag?.cancelled = true
        bodySearchTask?.cancel()
        file = nil; messages = []; filtered = []; topSenders = []; people = People(); labelCounts = []; selection = []; byID = []; fields = []; threadIDs = [:]; threadMessages = []; snippets.file = nil
        selectedLabel = ""; searchText = ""; textHits = [:]; bodyIndex = nil; bodyIndexProgress = nil; bodySearching = false
        indexing = false; progress = 0; indexingFound = 0; info = ""; failedCount = 0
    }

    /// Snapshot mode only: the indexing screen part way through.
    func previewIndexing() {
        close()
        indexing = true; indexingName = "All mail Including Spam and Trash"; progress = 0.42; indexingFound = 8_912
    }

    func open(_ url: URL) {
        close()
        indexing = true
        indexingName = url.deletingPathExtension().lastPathComponent
        let flag = CancelFlag()
        openFlag = flag
        let order = sortOrder
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let t0 = Date()
                let f = try MboxFile(url: url)
                let (idx, cached) = try IndexStore.loadOrBuild(f, progress: { p, n in
                    Task { @MainActor in if let self, self.openFlag === flag { self.progress = p; self.indexingFound = n } }
                }, isCancelled: { flag.cancelled })
                let fields = SearchFields.all(idx.messages)
                let sorted = idx.messages.sorted(using: order)
                let secs = Date().timeIntervalSince(t0)
                await self?.finishOpen(f, idx, sorted: sorted, order: order, fields: fields, info: cached ? "Index loaded from cache" : String(format: "Indexed in %.1f s", secs), flag)
            } catch {
                await self?.fail(error.localizedDescription, flag)
            }
        }
    }

    private func fail(_ msg: String, _ flag: CancelFlag) {
        guard openFlag === flag, !flag.cancelled else { return }   // superseded by a newer open or close
        close()
        errorTitle = "Couldn't Open Mailbox"
        errorMessage = msg
    }

    private func finishOpen(_ f: MboxFile, _ idx: MboxIndex, sorted: [MessageMeta], order: [KeyPathComparator<MessageMeta>],
                            fields: [SearchFields], info: String, _ flag: CancelFlag) {
        guard openFlag === flag, !flag.cancelled else { return }   // superseded by a newer open or close
        guard !idx.messages.isEmpty else {
            return fail("“\(f.url.lastPathComponent)” contains no messages. Choose an .mbox file, such as one from Google Takeout.", flag)
        }
        openFlag = nil
        byID = idx.messages
        threadIDs = Dictionary(grouping: idx.messages.map(\.id), by: { idx.messages[$0].thread })
        self.fields = fields
        let all = idx.messages
        Task { [weak self] in   // ~0.3 s on 21k messages: after the list shows, so opening doesn't wait for it
            let people = await Task.detached(priority: .utility) { People(all) }.value
            if let self, self.file === f { self.people = people }
        }
        messages = order == sortOrder ? sorted : idx.messages.sorted(using: sortOrder)   // re-sort only if changed meanwhile
        failedCount = idx.failedCount
        var counts: [String: Int] = [:]
        for m in idx.messages { for l in m.labels { counts[l, default: 0] += 1 } }
        labelCounts = counts.map { LabelCount(name: $0.key, count: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        self.info = info
        file = f
        snippets.file = f
        indexing = false
        recentPaths = [f.url.path] + recentPaths.filter { $0 != f.url.path }.prefix(9)
        if Snapshot.dir == nil {   // snapshots use a fixture
            UserDefaults.standard.set(f.url.path, forKey: Self.lastMailboxKey)
            UserDefaults.standard.set(recentPaths, forKey: Self.recentKey)
        }
        refilter()
        startBodyIndex(f, idx.messages)
        // Test hook: MBOXVIEWER_SELECT=<row> selects that row after opening.
        if let s = ProcessInfo.processInfo.environment["MBOXVIEWER_SELECT"], let i = Int(s) {
            Task { await filtersSettled(); if filtered.indices.contains(i) { selection = [filtered[i].id] } }
        }
        // Test hook: MBOXVIEWER_EXPORT_PDF=<file.pdf> saves the longest conversation (or first email) as a PDF, then quits.
        if let path = ProcessInfo.processInfo.environment["MBOXVIEWER_EXPORT_PDF"] {
            Task {
                try? await Task.sleep(for: .seconds(1))
                await filtersSettled()
                guard let row = filtered.max(by: { threadCount($0) < threadCount($1) }) else { return }
                selection = [row.id]
                var tries = 0
                while shownItems.isEmpty && tries < 100 { try? await Task.sleep(for: .milliseconds(100)); tries += 1 }
                do { try await PDFExport.write(shownItems, mailbox: mailboxName, to: URL(fileURLWithPath: path)); Snapshot.log("EXPORT_PDF \(shownItems.count) emails \(path)") }
                catch { Snapshot.log("EXPORT_PDF failed: \(error)") }
                NSApp.terminate(nil)
            }
        }
        // Test hook: MBOXVIEWER_LABEL=<label> shows that mailbox or label at launch.
        if let l = ProcessInfo.processInfo.environment["MBOXVIEWER_LABEL"] { selectedLabel = l }
        // Test hook: MBOXVIEWER_SEARCH=<query> searches at launch.
        if let q = ProcessInfo.processInfo.environment["MBOXVIEWER_SEARCH"] { searchText = q }
        if let q = ProcessInfo.processInfo.environment["MBOXVIEWER_TYPE_TEST"] { Task { await PerfProbe.typeTest(self, query: q) } }
        if ProcessInfo.processInfo.environment["MBOXVIEWER_SEARCH_OPTIONS"] != nil {
            Task { try? await Task.sleep(for: .seconds(1)); showSearchOptions = true }
        }
    }

    /// Filters off the main thread; the newest call wins. `debounce` waits for a pause in typing.
    private func refilter(debounce: Bool = false) {
        filterTask?.cancel()
        let query = SearchQuery(searchText)
        let label = selectedLabel, hits = textHits, fields = fields, messages = messages, group = groupThreads
        filterTask = Task { [weak self] in
            if debounce {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
                // Message-text hits are on their way and refilter when they land: show both at once, one list rebuild.
                if let self, self.bodyIndex != nil, self.bodySearching { return }
            }
            let (rows, top) = await Task.detached(priority: .userInitiated) {
                let rows = MessageFilter.rows(messages, query: query, label: label, hits: hits, fields: fields, oneRowPerThread: group)
                return (rows, MessageFilter.topSenders(rows))
            }.value
            guard let self, !Task.isCancelled else { return }
            if rows.map(\.id) != self.filtered.map(\.id) { self.rowsVersion += 1 }
            self.filtered = rows
            if top != self.topSenders { self.topSenders = top }
            let shown = Set(rows.map(\.id))
            if !self.selection.isSubset(of: shown) { self.selection = self.selection.intersection(shown) }   // reader never shows a hidden row
        }
    }

    /// Sorts off the main thread (Sender/Subject use localized comparison: slow on 21k rows); the newest order wins.
    private func resort() {
        sortTask?.cancel()
        let order = sortOrder, rows = messages
        sortTask = Task { [weak self] in
            let sorted = await Task.detached(priority: .userInitiated) { rows.sorted(using: order) }.value
            guard let self, !Task.isCancelled, self.sortOrder == order else { return }
            self.messages = sorted
            self.refilter()
        }
    }

    /// Waits for the latest refilter (tests and snapshots).
    func filtersSettled() async { await filterTask?.value }


    // MARK: reader

    private func loadReader() {
        guard selection.count == 1, let id = selection.first, let m = meta(id), let file else {
            threadMessages = []
            conversation = nil
            readingID = nil
            reading = nil
            return
        }
        if groupThreads, let ids = threadIDs[m.thread], ids.count > 1 {
            let metas = ids.compactMap(meta).sorted { $0.sortDate < $1.sortDate }
            guard metas.map(\.id) != threadMessages.map(\.id) else { return }
            threadMessages = metas
            conversation = nil
            readingID = nil
            reading = nil
            let ids = metas.map(\.id)
            Task.detached(priority: .userInitiated) { [weak self] in
                // Long conversation: show the newest email at once, then all of them.
                let newest = ConversationItem(meta: metas[metas.count - 1], msg: ParsedMessage(data: file.rawMessage(metas[metas.count - 1])))
                if metas.count > 5 { await self?.finishConversation([newest], of: ids) }
                let items = metas.dropLast().map { ConversationItem(meta: $0, msg: ParsedMessage(data: file.rawMessage($0))) } + [newest]
                await self?.finishConversation(items, of: ids)
            }
        } else {
            threadMessages = []
            conversation = nil
            read(id)
        }
    }

    private func finishConversation(_ items: [ConversationItem], of ids: [Int]) {
        guard ids == threadMessages.map(\.id) else { return }  // selection moved on
        conversation = items
    }

    /// Shows one message in the reader (also used to switch between messages of a conversation).
    func read(_ id: Int) {
        guard readingID != id, let m = meta(id), let file else { return }
        readingID = id
        reading = nil
        Task.detached(priority: .userInitiated) { [weak self] in
            let parsed = ParsedMessage(data: file.rawMessage(m))
            await self?.finishRead(id, parsed)
        }
    }

    private func finishRead(_ id: Int, _ parsed: ParsedMessage) {
        guard readingID == id else { return }  // selection moved on
        reading = parsed
    }

    // MARK: body search

    private func startBodyIndex(_ f: MboxFile, _ metas: [MessageMeta]) {
        let flag = CancelFlag()
        bodyIndexFlag = flag
        bodyIndexProgress = 0
        Task.detached(priority: .utility) { [weak self] in
            let idx = BodyIndex.load(for: f, expectedCount: metas.count)
                ?? (try? BodyIndex.build(f, metas, progress: { p in
                    Task { @MainActor in
                        guard let self, !flag.cancelled, self.bodyIndexProgress != nil else { return }
                        self.bodyIndexProgress = p
                    }
                }, isCancelled: { flag.cancelled }))
            await self?.finishBodyIndex(idx, flag)
        }
    }

    private func finishBodyIndex(_ idx: BodyIndex?, _ flag: CancelFlag) {
        guard !flag.cancelled else { return }
        bodyIndex = idx
        bodyIndexProgress = nil
        if idx == nil { info = "Message text search unavailable" }   // headers still search; no need to interrupt
        scheduleBodySearch()
        refilter()
    }

    /// Body search runs as you type once the body index is ready (debounced).
    private func scheduleBodySearch() {
        bodySearchTask?.cancel()
        let terms = SearchQuery(searchText).textTerms
        textHits = textHits.filter { terms.contains($0.key) }
        let missing = terms.filter { textHits[$0] == nil }
        guard !missing.isEmpty else { bodySearching = false; return }
        guard let index = bodyIndex else { bodySearching = bodyIndexProgress != nil; return }  // resumes when ready
        bodySearching = true
        bodySearchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))   // same pause as the header filter; a lookup takes ~25 ms
            if Task.isCancelled { return }
            let found = await Task.detached(priority: .userInitiated) { missing.map { ($0, index.matches($0)) } }.value
            guard let self, !Task.isCancelled else { return }
            for (t, h) in found { self.textHits[t] = h }
            self.bodySearching = false
            self.refilter()
        }
    }

    // MARK: message commands

    /// What the reader shows: the whole conversation or the single email.
    var shownMessages: [ParsedMessage] {
        guard selection.count == 1 else { return [] }
        if !threadMessages.isEmpty { return conversation?.map(\.msg) ?? [] }
        return reading.map { [$0] } ?? []
    }
    /// The newest email in the reader (the one Load Remote Images applies to).
    var newestShownID: Int? { threadMessages.isEmpty ? readingID : conversation?.last?.id }
    /// Load Remote Images has something to do: the shown email asks for remote pictures not loaded yet.
    func canLoadRemoteImages(always: Bool) -> Bool {
        !always && newestShownID != nil && remoteImagesID != newestShownID && shownMessages.contains(where: \.hasRemoteImages)
    }

    /// Selects the next (+1) or previous (-1) row of the list; the first row when nothing is selected.
    func step(_ d: Int) {
        guard !filtered.isEmpty else { return }
        let i = selection.count == 1 ? filtered.firstIndex { selection.contains($0.id) } : nil
        let j = i.map { min(max($0 + d, 0), filtered.count - 1) } ?? 0
        selection = [filtered[j].id]
    }

    /// Quick Look one message (default: the selected one) as an .eml; Mail's previewer draws it.
    func quickLook(_ id: Int? = nil) {
        guard let file, let id = id ?? (selection.count == 1 ? selection.first : nil), let m = meta(id) else { return }
        clearPreviews()
        let dir = Self.previewDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            previewURL = try Exporter.export(file, [m], to: dir).first
        } catch {
            errorTitle = "Couldn't Preview Message"
            errorMessage = error.localizedDescription
        }
    }

    // MARK: export

    /// Exports `rows` (the right-clicked rows), or the selection.
    func exportSelected(_ rows: Set<Int>? = nil) {
        let ids = messageIDs(rows ?? selection)
        let metas = messages.filter { ids.contains($0.id) }
        guard let file, !metas.isEmpty, exportProgress == nil else { return }
        Task { if let dir = await chooseFolder(prompt: "Export") { export(file, metas, to: dir) } }
    }

    private func export(_ file: MboxFile, _ metas: [MessageMeta], to dir: URL) {
        guard exportProgress == nil else { return }
        let flag = CancelFlag()
        exportFlag = flag
        exportProgress = (0, metas.count)
        Task.detached(priority: .userInitiated) { [weak self] in
            var urls: [URL] = []
            var failure: Error?
            for (i, m) in metas.enumerated() {
                if flag.cancelled { break }
                do { urls += try Exporter.export(file, [m], to: dir) } catch { failure = error; break }
                if i % 20 == 0 { await self?.setExportProgress(i + 1, metas.count) }
            }
            await self?.finishExport(urls, dir: dir, failure: failure)
        }
    }

    /// The emails in the reader, oldest first: the conversation, or the one email.
    var shownItems: [ConversationItem] {
        guard selection.count == 1 else { return [] }
        if !threadMessages.isEmpty { return conversation ?? [] }
        guard let id = readingID, let m = meta(id), let msg = reading else { return [] }
        return [ConversationItem(meta: m, msg: msg)]
    }

    /// The open mailbox's file name, without .mbox.
    var mailboxName: String { file?.url.deletingPathExtension().lastPathComponent ?? "" }

    /// Exports what the reader shows: the newest email or the whole conversation, as one PDF or as .eml files.
    func exportShown(conversation whole: Bool, pdf: Bool) {
        let all = shownItems
        guard let newest = all.last else { return }
        export(whole ? all : [newest], pdf: pdf)
    }

    /// Exports one message of the reader (by message id) as a PDF or an .eml file.
    func exportMessage(_ id: Int, pdf: Bool) {
        if let it = shownItems.first(where: { $0.id == id }) { export([it], pdf: pdf) }
    }

    /// Saves `items` as one PDF (save panel) or as .eml files (folder panel), then shows them in Finder.
    func export(_ items: [ConversationItem], pdf: Bool) {
        guard let file, let newest = items.last, exportProgress == nil else { return }
        if !pdf {
            Task { if let dir = await chooseFolder(prompt: "Export") { export(file, items.map(\.meta), to: dir) } }
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = (Exporter.emlName(newest.meta) as NSString).deletingPathExtension + ".pdf"
        Task {
            guard let url = await runSheet(panel) else { return }
            exportProgress = (0, 1)
            do {
                try await PDFExport.write(items, mailbox: mailboxName, to: url)
                NSWorkspace.shared.activateFileViewerSelecting([url])
                info = "Exported \(url.lastPathComponent)"
            } catch {
                errorTitle = "Couldn't Export PDF"
                errorMessage = error.localizedDescription
            }
            exportProgress = nil
        }
    }

    /// In conversation mode a row stands for its whole thread.
    func messageIDs(_ rows: Set<Int>) -> Set<Int> {
        groupThreads ? Set(rows.flatMap { id in meta(id).flatMap { threadIDs[$0.thread] } ?? [id] }) : rows
    }

    /// Saves the attachments of right-clicked rows; parses those messages off the main thread first.
    func saveAttachments(of rows: Set<Int>) {
        guard let file else { return }
        let metas = messageIDs(rows).compactMap(meta).filter { !$0.attachments.isEmpty }
        guard !metas.isEmpty else { return }
        Task {
            let parts = await Task.detached(priority: .userInitiated) {
                metas.flatMap { ParsedMessage(data: file.rawMessage($0)).attachments }
            }.value
            saveAll(parts)
        }
    }

    func cancelExport() { exportFlag?.cancelled = true }

    private func setExportProgress(_ done: Int, _ total: Int) {
        if exportProgress != nil { exportProgress = (done, total) }
    }

    private func finishExport(_ urls: [URL], dir: URL, failure: Error?) {
        exportProgress = nil
        exportFlag = nil
        if let failure {
            errorTitle = "Export Stopped"
            errorMessage = "\(urls.count) messages were exported before an error: \(failure.localizedDescription)"
        }
        if urls.count > 0 && urls.count <= 200 {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        } else if !urls.isEmpty {
            NSWorkspace.shared.open(dir)
        }
        info = "Exported \(urls.count) .eml file\(urls.count == 1 ? "" : "s")"
    }

    // MARK: attachments

    private static var previewDir: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("MboxViewer-Preview", isDirectory: true)
    }

    /// Quick Look needs a file: decode (off the main thread) into a private temp folder, cleared on next preview and at quit.
    func preview(_ part: MimePart) {
        clearPreviews()
        let dir = Self.previewDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        Task {
            do {
                previewURL = try await Task.detached(priority: .userInitiated) {
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                            attributes: [.posixPermissions: 0o700])
                    return try Exporter.saveAttachments([part], to: dir).first
                }.value
            } catch {
                errorTitle = "Couldn't Preview Attachment"
                errorMessage = error.localizedDescription
            }
        }
    }

    func clearPreviews() {
        try? FileManager.default.removeItem(at: Self.previewDir)
    }

    func save(_ part: MimePart) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = part.displayName
        Task {
            guard let url = await runSheet(panel) else { return }
            do {
                try await Task.detached(priority: .userInitiated) { try part.decodedData().write(to: url, options: .atomic) }.value
            } catch {
                errorTitle = "Couldn't Save Attachment"
                errorMessage = error.localizedDescription
            }
        }
    }

    func saveAll(_ parts: [MimePart]) {
        guard !parts.isEmpty else { return }
        Task {
            guard let dir = await chooseFolder(prompt: "Save") else { return }
            do {
                let urls = try await Task.detached(priority: .userInitiated) { try Exporter.saveAttachments(parts, to: dir) }.value
                NSWorkspace.shared.activateFileViewerSelecting(urls)
            } catch {
                errorTitle = "Couldn't Save Attachments"
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// Runs a save/open panel as a sheet on the main window (a free panel when there is none).
@MainActor
func runSheet(_ panel: NSSavePanel) async -> URL? {
    if let w = NSApp.mainWindow { return await panel.beginSheetModal(for: w) == .OK ? panel.url : nil }
    return panel.runModal() == .OK ? panel.url : nil
}

@MainActor
func chooseFolder(prompt: String) async -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.prompt = prompt
    return await runSheet(panel)
}


/// Lets at most `limit` callers run at once; the rest wait in order.
@MainActor
final class Gate {
    private let limit: Int
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    init(_ limit: Int) { self.limit = limit }

    func enter() async {
        while running >= limit { await withCheckedContinuation { waiters.append($0) } }
        running += 1
    }

    func leave() {
        running -= 1
        if !waiters.isEmpty { waiters.removeFirst().resume() }
    }
}

/// First words of each message's text for two-line rows, parsed off the main thread when a row asks.
/// Not observable: each row keeps its own snippet, so one arriving never redraws the others.
@MainActor
final class SnippetStore {
    private var cache: [Int: String] = [:]
    private let gate = Gate(4)
    var file: MboxFile? {
        didSet { cache = [:] }
    }

    func cached(_ id: Int) -> String? { cache[id] }

    /// Call from the row's `.task`: a row scrolled away before its turn is skipped.
    func load(_ m: MessageMeta) async -> String? {
        if let s = cache[m.id] { return s }
        await gate.enter()
        defer { gate.leave() }
        guard !Task.isCancelled, let file else { return nil }
        let s = await Task.detached(priority: .utility) {
            let text = ParsedMessage(data: file.rawMessage(m), forDisplay: false).searchText
            return String(text.split(whereSeparator: \.isWhitespace).prefix(40).joined(separator: " ").prefix(200))
        }.value
        guard file === self.file else { return nil }   // mailbox changed meanwhile
        cache[m.id] = s
        return s
    }
}
