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
    /// The open mailbox's name: file name without .mbox, or the Apple Mail export folder's name (window title, PDF header).
    private(set) var mailboxName = ""
    /// Read state, stars and Important the open mailbox records: the list offers only those filter chips.
    private(set) var recorded = RecordedStates()
    /// Where the open mailbox came from (window subtitle); nil while nothing is open.
    private(set) var source: MailboxSource?
    /// What the user opened for the mailbox being shown (an Apple Mail folder, not the mbox file inside it).
    private(set) var openedURL: URL?
    /// Mailboxes opened together (a folder of them, or several files), listed in the sidebar; nil for one mailbox (S-057).
    struct MailboxFolder: Equatable {
        let name: String
        let mailboxes: [URL]
        var counts: [URL: Int] = [:]   // from saved indexes; missing until a mailbox is indexed
    }
    private(set) var folder: MailboxFolder?
    /// What the user picked (a folder, several files, a Takeout archive): reopened as such at the next launch (S-145).
    var picked: [URL] = []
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
    /// Per-label match counts while a search is active (S-050); nil when Search is empty.
    private(set) var searchCounts: SearchCounts?
    private(set) var failedCount = 0
    private(set) var indexing = false
    private(set) var progress = 0.0
    private(set) var indexingFound = 0      // messages found so far while indexing
    private(set) var indexingName = ""      // mailbox being opened
    private(set) var unpacking = false      // a Takeout archive is being unpacked before indexing (S-098)
    /// Short note under the list title ("Exported 12 messages"); set by the model only, clears itself after 6 s.
    var info = "" {
        didSet {
            infoClear?.cancel()
            guard !info.isEmpty else { return }
            infoClear = Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { self?.info = "" }
            }
        }
    }
    @ObservationIgnored private var infoClear: Task<Void, Never>?
    private(set) var bodySearching = false
    private(set) var bodyIndexProgress: Double?      // non-nil while the body index builds
    private(set) var attachmentIndexProgress: Double?   // then the attachment-text index (S-074)
    private(set) var imageTextProgress: Double?   // then text recognised in photos and scans (S-099)
    nonisolated static let imageTextKey = "recognizeImageText"   // Settings › Privacy, photos, on by default, only with the gallery
    nonisolated static let scanTextKey = "recognizeScans"   // and scanned PDFs, a switch of their own
    nonisolated static let galleryKey = "showAttachmentsGallery"   // Settings › Privacy, off by default (S-112)
    nonisolated static var galleryOn: Bool { UserDefaults.standard.bool(forKey: galleryKey) }
    var exportProgress: (done: Int, total: Int)?   // set by the model only (AppModel+Actions)
    var errorMessage: String?
    var errorTitle = String(localized: "Couldn't Open Mailbox")
    var previewURL: URL?
    var sortOrder = [KeyPathComparator(\MessageMeta.sortDate, order: .reverse)] {
        didSet { resort() }
    }
    var selection = Set<Int>() { didSet { if selection != oldValue { loadReader() } } }
    /// The row of an email opened from outside the list (Quick Find, a source); the list centers it, then clears this (S-134).
    var listReveal: Int?
    var selectedLabel = "" { didSet { page = .mail; if !selectedLabel.isEmpty { selectedYear = nil }; refilter() } }   // "" = all messages
    /// A year picked in the sidebar's Years section: all of that year's mail, instead of a label (S-058).
    var selectedYear: Int? { didSet { if selectedYear != nil { page = .mail }; if selectedYear != nil, !selectedLabel.isEmpty { selectedLabel = "" }; if selectedYear != oldValue { refilter() } } }
    /// Messages per year, newest first (sidebar Years section).
    private(set) var yearCounts: [(year: Int, count: Int)] = []
    var searchText = "" {
        didSet {
            if !searchText.isEmpty { quickFind.opened = nil; if showPeople { showPeople = false } }   // a search marks its own words
            scheduleBodySearch(); refilter(debounce: true)
        }
    }
    /// What the list pane shows: messages, People (S-075) or the attachments gallery (S-100). A label or year goes back
    /// to messages; a search goes back from People but filters the gallery (`from:`, `after:` pick a person or year).
    enum Page {
        case mail, people, attachments, statistics
        /// The gallery and Statistics (S-154) count every message, not one per thread.
        var everyMessage: Bool { self == .attachments || self == .statistics }
    }
    var page = Page.mail {
        didSet {
            guard page != oldValue else { return }
            if page == .attachments, Self.galleryOn { loadGallery() }
            if page.everyMessage != oldValue.everyMessage { refilter() } else if page == .statistics { updateStats() }
        }
    }
    var showPeople: Bool {
        get { page == .people }
        set { if newValue { page = .people } else if page == .people { page = .mail } }
    }
    /// Every attachment, newest first, each file once; nil until the gallery index is ready (S-100).
    private(set) var galleryItems: [GalleryItem]?
    private(set) var galleryProgress: Double?
    /// The gallery's kind filter (nil: all) and what it shows: the attachments of the messages the search finds.
    var galleryKind: GalleryItem.Kind? {
        didSet { if galleryKind != .document, galleryDocType != nil { galleryDocType = nil } else { updateGalleryShown() } }
    }
    /// The Document Type menu's pick (S-149; nil: All Types), and the types this mailbox has, with their file counts.
    var galleryDocType: GalleryItem.DocumentType? { didSet { updateGalleryShown() } }
    private(set) var galleryDocTypes: [(type: GalleryItem.DocumentType, count: Int)] = []
    private(set) var galleryShown: [GalleryItem] = []
    var gallerySelection = Set<GalleryItem.ID>() {
        didSet {
            let messages = Set(galleryShown.filter { gallerySelection.contains($0.id) }.map(\.message))
            if messages.count == 1, selection != messages { selection = messages }   // the reader shows its email
        }
    }
    @ObservationIgnored lazy var thumbnails = Thumbnails()
    @ObservationIgnored private var galleryTask: Task<Void, Never>?
    var selectedPerson: Person.ID?
    /// Set by Show Original; ContentView opens the window and clears it.
    var originalRequest: OriginalRef?
    /// Find in Message bar over the reader, and its text (kept between messages).
    var showFind = false
    /// Bumped by Edit › Find › Search (⌘F): the toolbar search field takes focus (S-081).
    var searchFocusRequest = 0
    var findText = ""
    /// Gmail-style "search options" panel under the search field.
    var showSearchOptions = false
    /// Non-nil while the Save Search or Rename Saved Search sheet is open (S-052).
    enum SavedSearchSheet: Identifiable, Equatable {
        case save
        case rename(SavedSearch)
        var id: String {
            switch self {
            case .save: return "save"
            case .rename(let s): return s.id.uuidString
            }
        }
    }
    var savedSearchSheet: SavedSearchSheet?
    private static let savedSearchesKey = "savedSearches"
    /// Searches saved to the sidebar (snapshot mode starts empty and never writes UserDefaults).
    var savedSearches: [SavedSearch] = Snapshot.dir == nil
        ? SavedSearchStore.decode(UserDefaults.standard.data(forKey: savedSearchesKey))
        : [] {
        didSet {
            if Snapshot.dir == nil, let data = SavedSearchStore.encode(savedSearches) {
                UserDefaults.standard.set(data, forKey: Self.savedSearchesKey)
            }
        }
    }
    var activeSavedSearch: SavedSearch? {
        SavedSearchStore.matching(savedSearches, query: searchText, label: selectedLabel)
    }
    var canSaveSearch: Bool {
        file != nil && !SavedSearch.normalizedQuery(searchText).isEmpty && activeSavedSearch == nil
    }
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
    @ObservationIgnored private(set) var threadIDs: [String: [Int]] = [:]

    @ObservationIgnored private(set) var byID: [MessageMeta] = []
    /// The reader's newest load; an older load's result is dropped (S-068).
    @ObservationIgnored private var readerLoads = Latest()
    @ObservationIgnored private var fields: [SearchFields] = []
    @ObservationIgnored private var textHits: [String: Set<Int>] = [:]   // body-index hits per search word, kept while typing
    @ObservationIgnored private var bodyIndex: BodyIndex?
    @ObservationIgnored private var attachmentIndex: BodyIndex?
    @ObservationIgnored private(set) var imageIndex: BodyIndex?
    @ObservationIgnored private(set) var textIndexesDone = false   // body and attachment text indexes finished (PerfProbe)
    @ObservationIgnored private var bodyIndexFlag: CancelFlag?
    @ObservationIgnored private var bodySearchTask: Task<Void, Never>?
    @ObservationIgnored var exportFlag: CancelFlag?   // the running .eml export (AppModel+Actions)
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

    func open(_ url: URL) { open([url]) }

    /// Opens the first mailbox of what the user picked; with several (a folder of them, or several files) the sidebar
    /// lists them all (S-057).
    func open(_ urls: [URL], name: String? = nil) {
        if let archive = urls.first(where: Archive.isArchive) { return unpack(archive) }
        let found = urls.flatMap(MailboxSource.mailboxes(in:))
        guard let first = found.first, let picked = urls.first else {
            close()
            errorTitle = String(localized: "Couldn't Open Mailbox")
            errorMessage = String(localized: "No mailboxes in “\(urls.first?.lastPathComponent ?? "")”. Choose an .mbox file or a folder that holds some.")
            return
        }
        folder = found.count > 1
            ? MailboxFolder(name: name ?? (urls.count == 1 ? picked.lastPathComponent : picked.deletingLastPathComponent().lastPathComponent), mailboxes: found)
            : nil
        load(first)
        guard folder != nil else { return }
        Task.detached(priority: .utility) { [weak self] in
            let counts = Dictionary(uniqueKeysWithValues: found.compactMap { u in IndexStore.cachedCount(of: u).map { (u, $0) } })
            await self?.addFolderCounts(counts, for: found)
        }
    }

    /// A Takeout .zip/.tgz or an .mbox.gz: unpacked once into the cache, then opened like a folder (S-098).
    private func unpack(_ archive: URL) {
        let name = Archive.displayName(archive)
        if let done = Archive.unpacked(archive) { return open([done], name: name) }
        close()
        indexing = true
        unpacking = true
        indexingName = archive.lastPathComponent
        let flag = CancelFlag()
        openFlag = flag
        let t0 = Date()
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                var shown = -1
                let folder = try Archive.unpack(archive, progress: { p in
                    let pct = Int(p * 100)
                    guard pct != shown else { return }   // one update per percent, not per block
                    shown = pct
                    Task { @MainActor in if let self, self.openFlag === flag { self.progress = p } }
                }, isCancelled: { flag.cancelled })
                if PerfProbe.mode != nil { PerfProbe.log(String(format: "unpacked in %.1f s, memory peak %.0f MB", Date().timeIntervalSince(t0), PerfProbe.memory().peak)) }
                await self?.finishUnpack(folder, name: name, flag)
            } catch is CancellationError {
            } catch {
                await self?.fail(error.localizedDescription, flag)
            }
        }
    }

    private func finishUnpack(_ folder: URL, name: String, _ flag: CancelFlag) {
        guard openFlag === flag, !flag.cancelled else { return }
        unpacking = false
        open([folder], name: name)
    }

    /// Shows another mailbox of the open folder, keeping the folder in the sidebar.
    func switchMailbox(_ url: URL) {
        guard url != openedURL, folder?.mailboxes.contains(url) == true else { return }
        load(url)
    }

    private func addFolderCounts(_ counts: [URL: Int], for mailboxes: [URL]) {
        guard folder?.mailboxes == mailboxes else { return }   // another folder opened meanwhile
        folder?.counts.merge(counts) { old, _ in old }
    }

    /// Back to the empty window: no mailbox open.
    func close() {
        reset()
        folder = nil
        picked = []
    }

    /// Everything but the open folder, so switching mailboxes keeps it.
    private func reset() {
        openFlag?.cancelled = true
        openFlag = nil
        sortTask?.cancel()
        filterTask?.cancel()
        bodyIndexFlag?.cancelled = true
        bodySearchTask?.cancel()
        file = nil; source = nil; openedURL = nil; mailboxName = ""; recorded = RecordedStates(); messages = []; filtered = []; topSenders = []; people = People(); page = .mail; galleryTask?.cancel(); galleryItems = nil; galleryProgress = nil; galleryShown = []; galleryDocTypes = []; gallerySelection = []; statsTask?.cancel(); stats = nil; thumbnails = Thumbnails(); selectedPerson = nil; labelCounts = []; searchCounts = nil; selection = []; byID = []; fields = []; threadIDs = [:]; threadMessages = []; snippets.file = nil
        selectedLabel = ""; selectedYear = nil; yearCounts = []; searchText = ""; textHits = [:]; bodyIndex = nil; bodyIndexProgress = nil; attachmentIndex = nil; attachmentIndexProgress = nil; imageIndex = nil; imageTextProgress = nil; bodySearching = false
        indexing = false; unpacking = false; progress = 0; indexingFound = 0; info = ""; failedCount = 0
    }

    /// Snapshot mode only: the indexing screen part way through.
    func previewIndexing(unpacking: Bool = false) {
        close()
        indexing = true; indexingName = "All mail Including Spam and Trash"; progress = 0.42; indexingFound = 8_912
        if unpacking { self.unpacking = true; indexingName = "takeout-20261207T101010Z-001.zip" }
    }

    private func load(_ url: URL) {
        reset()
        openedURL = url
        indexing = true
        indexingName = MailboxSource.name(url)   // resolve would copy a Maildir here, on the main thread
        let flag = CancelFlag()
        openFlag = flag
        let order = sortOrder
        PerfProbe.openStarted = Date()
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let t0 = Date()
                let (fileURL, name) = try MailboxSource.resolve(url)   // an Apple Mail folder reads its mbox file
                let f = try MboxFile(url: fileURL)
                let source = MailboxSource.detect(opened: url, file: fileURL, head: f.data.prefix(MailboxSource.headBytes))
                let (idx, cached) = try IndexStore.loadOrBuild(f, progress: { p, n in
                    Task { @MainActor in if let self, self.openFlag === flag { self.progress = p; self.indexingFound = n } }
                }, isCancelled: { flag.cancelled })
                async let sorted = idx.messages.inOrder(order)   // beside the folding, which leaves cores free at its end
                async let counts = OpenCounts(idx.messages)
                let fields = SearchFields.all(idx.messages)
                let recorded = RecordedStates(fields)
                let (rows, tallies) = await (sorted, counts)
                let secs = Date().timeIntervalSince(t0)
                await self?.finishOpen(f, idx, opened: url, name: name, source: source, recorded: recorded, sorted: rows, order: order, fields: fields, counts: tallies, info: cached ? String(localized: "Index loaded from cache") : String(localized: "Indexed in \(secs.formatted(.number.precision(.fractionLength(1)))) s"), flag)
            } catch {
                await self?.fail(error.localizedDescription, flag)
            }
        }
    }

    /// What the sidebar and conversations need of every message, counted off the main thread before the list shows.
    private struct OpenCounts: Sendable {
        let threads: [String: [Int]], years: [(year: Int, count: Int)], labels: [LabelCount]

        init(_ ms: [MessageMeta]) {
            threads = Dictionary(grouping: ms.map(\.id), by: { ms[$0].thread })
            years = MessageFilter.yearCounts(ms)
            var counts: [String: Int] = [:]
            for m in ms { for l in m.labels { counts[l, default: 0] += 1 } }
            labels = counts.map { LabelCount(name: $0.key, count: $0.value) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    private func fail(_ msg: String, _ flag: CancelFlag) {
        guard openFlag === flag, !flag.cancelled else { return }   // superseded by a newer open or close
        reset()   // keeps the folder, so another of its mailboxes is one click away
        errorTitle = String(localized: "Couldn't Open Mailbox")
        errorMessage = msg
    }

    private func finishOpen(_ f: MboxFile, _ idx: MboxIndex, opened: URL, name: String, source: MailboxSource, recorded: RecordedStates, sorted: [MessageMeta], order: [KeyPathComparator<MessageMeta>],
                            fields: [SearchFields], counts: OpenCounts, info: String, _ flag: CancelFlag) {
        guard openFlag === flag, !flag.cancelled else { return }   // superseded by a newer open or close
        guard !idx.messages.isEmpty else {
            return fail(String(localized: "“\(opened.lastPathComponent)” contains no messages. Choose an .mbox file, such as one from Google Takeout."), flag)
        }
        openFlag = nil
        byID = idx.messages
        threadIDs = counts.threads
        self.fields = fields
        let all = idx.messages
        Task { [weak self] in   // ~0.3 s on 21k messages: after the list shows, so opening doesn't wait for it
            let people = await Task.detached(priority: .utility) { () -> People in
                let t = Date(), people = People(all, fixes: PeopleFixes.load())
                if PerfProbe.mode != nil || ProcessInfo.processInfo.environment["MBOXER_PEOPLE_TEST"] != nil {
                    let g = Date()
                    _ = People.grouped(people.all)
                    PerfProbe.log(String(format: "people index %.0f ms, of which grouping %.0f ms (%d addresses, %d people)",
                                         Date().timeIntervalSince(t) * 1000 - Date().timeIntervalSince(g) * 1000,
                                         Date().timeIntervalSince(g) * 1000, people.all.count, people.persons.count))
                }
                return people
            }.value
            if let self, self.file === f {
                self.people = people
                if self.searchText.localizedCaseInsensitiveContains("person:") { self.refilter() }   // typed before People was ready
            }
        }
        messages = order == sortOrder ? sorted : idx.messages.inOrder(sortOrder)   // re-sort only if changed meanwhile
        failedCount = idx.failedCount
        yearCounts = counts.years
        labelCounts = counts.labels
        self.info = info
        file = f
        self.source = source
        self.recorded = recorded
        mailboxName = name
        if folder?.mailboxes.contains(opened) == true { folder?.counts[opened] = idx.messages.count }
        snippets.file = f
        indexing = false
        if Self.galleryOn { loadGallery() }   // the sidebar shows the attachment count before the page is opened
        // What the user opened (an Apple Mail folder, not the mbox file inside it), so reopening shows the same name.
        recentPaths = [opened.path] + recentPaths.filter { $0 != opened.path }.prefix(9)
        if Snapshot.dir == nil {   // snapshots use a fixture
            UserDefaults.standard.set(opened.path, forKey: Self.lastMailboxKey)
            UserDefaults.standard.set(recentPaths, forKey: Self.recentKey)
        }
        refilter()
        startBodyIndex(f, idx.messages)
        SpotlightIndexer.index(opened: opened, mailbox: name, file: f, idx.messages)
        // Test hook: MBOXER_SELECT=<row> selects that row after opening.
        if let s = ProcessInfo.processInfo.environment["MBOXER_SELECT"], let i = Int(s) {
            Task { await filtersSettled(); if filtered.indices.contains(i) { selection = [filtered[i].id] } }
        }
        // Test hook: MBOXER_EXPORT_PDF=<file.pdf> saves the longest conversation (or first email) as a PDF, then quits.
        if let path = ProcessInfo.processInfo.environment["MBOXER_EXPORT_PDF"] {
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
        // Test hook: MBOXER_LABEL=<label> shows that mailbox or label at launch.
        if let l = ProcessInfo.processInfo.environment["MBOXER_LABEL"] { selectedLabel = l }
        // Test hook: MBOXER_SEARCH=<query> searches at launch.
        if let q = ProcessInfo.processInfo.environment["MBOXER_SEARCH"] { searchText = q }
        if let q = ProcessInfo.processInfo.environment["MBOXER_TYPE_TEST"] { Task { await PerfProbe.typeTest(self, query: q) } }
        if ProcessInfo.processInfo.environment["MBOXER_PEOPLE_TEST"] != nil { Task { await PerfProbe.peopleTest(self) } }
        if let mode = PerfProbe.mode { Task { await PerfProbe.run(self, mode: mode, opened: info) } }
        if ProcessInfo.processInfo.environment["MBOXER_SEARCH_OPTIONS"] != nil {
            Task { try? await Task.sleep(for: .seconds(1)); showSearchOptions = true }
        }
    }

    /// Filters off the main thread; the newest call wins. `debounce` waits for a pause in typing.
    private func refilter(debounce: Bool = false) {
        filterTask?.cancel()
        let query = SearchQuery(searchText, people: people)
        let label = selectedLabel, year = selectedYear, hits = textHits, fields = fields, messages = messages, group = groupThreads, gallery = page == .attachments, every = page.everyMessage
        filterTask = Task { [weak self] in
            if debounce {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
                // Message-text hits are on their way and refilter when they land: show both at once, one list rebuild.
                if let self, self.bodyIndex != nil, self.bodySearching { return }
            }
            let (rows, top, counts) = await Task.detached(priority: .userInitiated) {
                let rows = MessageFilter.rows(messages, query: query, label: label, year: year, hits: hits, fields: fields, oneRowPerThread: group && !every)
                let counts = query.isEmpty ? nil : MessageFilter.labelCounts(messages, query: query, hits: hits, fields: fields)
                return (rows, MessageFilter.topSenders(rows), counts)
            }.value
            guard let self, !Task.isCancelled else { return }
            if rows.map(\.id) != self.filtered.map(\.id) { self.rowsVersion += 1 }
            self.filtered = rows
            if gallery { self.updateGalleryShown() }
            if self.page == .statistics { self.updateStats() }
            if top != self.topSenders { self.topSenders = top }
            if counts != self.searchCounts { self.searchCounts = counts }
            let shown = Set(rows.map(\.id))
            if !self.selection.isSubset(of: shown) { self.selection = self.selection.intersection(shown) }   // reader never shows a hidden row
        }
    }

    /// Statistics of the listed emails (S-154), counted once the filter has settled: counting on appear read the
    /// one-row-per-thread list still showing, so the page flashed other numbers first. Kept between visits.
    private(set) var stats: MailStats?
    @ObservationIgnored private var statsTask: Task<Void, Never>?

    private func updateStats() {
        statsTask?.cancel()
        let ms = filtered
        let me = Set(people.persons.first { $0.id == people.me }
            .map { [$0.address] + $0.addresses.map(\.address) }?.map { $0.lowercased() } ?? [])
        statsTask = Task { [weak self] in
            let s = await Task.detached(priority: .userInitiated) { MailStats(ms, me: me) }.value   // addresses of 200k emails
            guard let self, !Task.isCancelled else { return }
            self.stats = s
        }
    }

    /// Sorts off the main thread (Sender/Subject use localized comparison: slow on 21k rows); the newest order wins.
    private func resort() {
        sortTask?.cancel()
        let order = sortOrder, rows = messages
        sortTask = Task { [weak self] in
            let sorted = await Task.detached(priority: .userInitiated) { rows.inOrder(order) }.value
            guard let self, !Task.isCancelled, self.sortOrder == order else { return }
            self.messages = sorted
            self.refilter()
        }
    }

    /// Waits for the latest body search and refilter (tests and snapshots).
    func filtersSettled() async {
        await bodySearchTask?.value
        await filterTask?.value
    }


    // MARK: reader

    private func loadReader() {
        guard selection.count == 1, let id = selection.first, let m = meta(id), let file else {
            threadMessages = []
            conversation = nil
            readingID = nil
            reading = nil
            _ = readerLoads.next()   // a load still running is now stale
            return
        }
        if groupThreads, let ids = threadIDs[m.thread], ids.count > 1 {
            let metas = ids.compactMap(meta).sorted { $0.sortDate < $1.sortDate }
            guard metas.map(\.id) != threadMessages.map(\.id) else { return }
            threadMessages = metas
            conversation = nil
            readingID = nil
            reading = nil
            let ticket = readerLoads.next()
            Task.detached(priority: .userInitiated) { [weak self] in
                // Long conversation: show the newest email at once, then all of them.
                let newest = ConversationItem(meta: metas[metas.count - 1], msg: ParsedMessage(data: file.rawMessage(metas[metas.count - 1])))
                if metas.count > 5 { await self?.finishConversation([newest], ticket) }
                let items = metas.dropLast().map { ConversationItem(meta: $0, msg: ParsedMessage(data: file.rawMessage($0))) } + [newest]
                await self?.finishConversation(items, ticket)
            }
        } else {
            threadMessages = []
            conversation = nil
            read(id)
        }
    }

    private func finishConversation(_ items: [ConversationItem], _ ticket: Int) {
        guard readerLoads.isCurrent(ticket) else { return }  // selection moved on
        conversation = items
    }

    /// Shows one message in the reader (also used to switch between messages of a conversation).
    func read(_ id: Int) {
        guard readingID != id, let m = meta(id), let file else { return }
        readingID = id
        reading = nil
        let ticket = readerLoads.next()
        Task.detached(priority: .userInitiated) { [weak self] in
            let parsed = ParsedMessage(data: file.rawMessage(m))
            await self?.finishRead(parsed, ticket)
        }
    }

    private func finishRead(_ parsed: ParsedMessage, _ ticket: Int) {
        guard readerLoads.isCurrent(ticket) else { return }  // selection moved on
        reading = parsed
    }

    // MARK: gallery (S-100)

    /// Builds (once per mailbox, then saved) or loads the list of attachments, in the background.
    private func loadGallery() {
        guard galleryItems == nil, galleryTask == nil, let f = file else { return }
        let metas = byID
        galleryProgress = 0
        galleryTask = Task { [weak self] in
            let items = await Task.detached(priority: .userInitiated) { () -> [GalleryItem]? in
                let all = Gallery.load(for: f, expectedCount: metas.count) ?? (try? Gallery.build(f, metas, progress: { p in
                    Task { @MainActor in if let self, self.file === f, self.galleryProgress != nil { self.galleryProgress = p } }
                }, isCancelled: { Task.isCancelled }))
                let distant = Date.distantPast
                return all.map { Gallery.unique($0.sorted { (metas[$0.message].date ?? distant) > (metas[$1.message].date ?? distant) }) }
            }.value
            guard let self, self.file === f, !Task.isCancelled else { return }
            self.galleryTask = nil
            self.galleryProgress = nil
            self.galleryItems = items ?? []
            self.updateGalleryShown()
        }
    }

    /// Settings turned the gallery on or off (S-112): on loads the list (page and sidebar count); off stops reading images.
    func galleryChanged(_ on: Bool) {
        if on { loadGallery(); startImageText() } else { stopImageText() }
    }

    private func updateGalleryShown() {
        guard let items = galleryItems else { galleryDocTypes = []; return galleryShown = [] }
        let counts = Dictionary(grouping: items.compactMap(\.documentType), by: \.self).mapValues(\.count)
        galleryDocTypes = GalleryItem.DocumentType.allCases.compactMap { t in counts[t].map { (t, $0) } }
        if let t = galleryDocType, counts[t] == nil { return galleryDocType = nil }   // another mailbox lacks it; didSet comes back
        let ids = Set(filtered.map(\.id)), kind = galleryKind, type = galleryDocType, query = SearchQuery(searchText)
        galleryShown = items.filter {
            ids.contains($0.message) && (kind == nil || $0.kind == kind) && (type == nil || $0.documentType == type) && query.matchesDocument($0.documentType)
        }
        gallerySelection.formIntersection(galleryShown.map(\.id))
    }

    // MARK: ask (S-109)

    struct AskSource: Identifiable, Equatable {
        let id: Int
        let from, subject: String
        let date: Date?
        let snippet: String
    }
    struct Ask: Equatable {
        var question = ""
        var query = ""          // the search the question became, runnable as is
        var sources: [AskSource] = []
        var answer = ""
        var error: String?
        var busy = false
    }
    let quickFind = QuickFind()   // ⌘K (S-117)
    var ask = Ask()
    @ObservationIgnored var askTask: Task<Void, Never>?
    /// Ask about one conversation, in its header (S-122): shown while `threadAskKey` is that conversation's first id.
    var threadAsk = Ask()
    var threadAskKey: Int?
    @ObservationIgnored var threadAskTask: Task<Void, Never>?

    /// The search field's search, off the main thread, for Ask: the `limit` newest matches with their opening words.
    /// `threads`: one row per conversation, its newest match (Quick Find with conversations grouped, S-125).
    func search(forAsk q: String, limit: Int = 20, threads: Bool = false) async -> [AskSource] {
        guard let file, !q.isEmpty else { return [] }
        let query = SearchQuery(q, people: people)
        let index = bodyIndex, atts = attachmentIndex, images = imageIndex, messages = messages, fields = fields
        return await Task.detached(priority: .userInitiated) {
            var hits: [String: Set<Int>] = [:]
            for t in query.textTerms { hits[t] = BodyIndex.matches(t, body: index, attachments: atts, images: images) }
            let rows = MessageFilter.rows(messages, query: query, label: "", hits: hits, fields: fields, oneRowPerThread: threads)
            return Self.sources(rows.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }.prefix(limit), in: file)
        }.value
    }

    /// These emails, newest first, with their opening words (Ask about one conversation, S-118).
    func sources(of ids: [Int], limit: Int = 20) async -> [AskSource] {
        guard let file else { return [] }
        let metas = ids.compactMap(meta).sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }.prefix(limit)
        return await Task.detached(priority: .userInitiated) { Self.sources(metas, in: file) }.value
    }

    nonisolated private static func sources(_ metas: some Sequence<MessageMeta>, in file: MboxFile) -> [AskSource] {
        metas.map { m in
            let text = ParsedMessage(data: file.rawMessage(m), forDisplay: false).searchText
            let own = Quote.textStart(text).map { String(text[..<$0]) } ?? text
            return AskSource(id: m.id, from: m.sender, subject: m.subject, date: m.date,
                             snippet: String(own.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(300)))
        }
    }

    // MARK: summary (S-108)

    struct Summary: Equatable {
        let key: Int   // the conversation's first email
        var text = ""
        var error: String?
    }
    private(set) var summary: Summary?
    @ObservationIgnored private var summaryTask: Task<Void, Never>?
    @ObservationIgnored private var summaries: [Int: String] = [:]   // this session only; nothing goes to disk

    /// Summarise the conversation in the reader, streaming into `summary`.
    func summarise(_ items: [ConversationItem]) {
        guard #available(macOS 26, *), let key = items.first?.id else { return }
        summaryTask?.cancel()
        if let done = summaries[key] { summary = Summary(key: key, text: done); return }
        summary = Summary(key: key)
        let emails = items.map { SummaryText.email(from: $0.meta.sender, date: $0.meta.date, body: $0.msg.searchText) }
        summaryTask = Task { [weak self] in
            do {
                for try await text in Summariser.stream(emails) {
                    guard let self, self.summary?.key == key else { return }
                    self.summary?.text = text
                }
                if let self, let s = self.summary, s.key == key { self.summaries[key] = s.text }
            } catch is CancellationError {
            } catch {
                if let self, self.summary?.key == key { self.summary?.error = Summariser.message(for: error) }
            }
        }
    }

    func summaryFinished(_ key: Int) -> Bool { summaries[key] != nil }

    /// Closing it, or showing another conversation, stops a summary still being written.
    func closeSummary() {
        summaryTask?.cancel()
        summary = nil
    }

    /// Snapshot page "summary": a canned summary, no model.
    func showCannedSummary(_ text: String, key: Int) { summary = Summary(key: key, text: text) }

    /// "Searched 21,178 of 21,181 emails (3 could not be read); attachments not yet included" (S-107), from counts the
    /// model already holds, so "no results" can be trusted. Nil when not searching.
    var searchCoverage: String? {
        guard !searchText.trimmingCharacters(in: .whitespaces).isEmpty, !messages.isEmpty else { return nil }
        let all = messages.count
        var s = String(localized: "Searched \(all - failedCount) of \(all) emails")
        if failedCount > 0 { s += String(localized: " (\(failedCount) could not be read)") }
        let pending = bodyIndexProgress != nil ? String(localized: "message text and attachments")   // attachments are indexed after
            : attachmentIndexProgress != nil ? String(localized: "attachments") : imageTextProgress != nil ? String(localized: "text in images") : nil
        if let pending { s += String(localized: "; \(pending) not yet included") }
        return s
    }

    /// After a hand fix in People (S-103): regroup the addresses already counted.
    func regroupPeople(_ fixes: PeopleFixes) {
        people = people.regrouped(fixes)
        if searchText.localizedCaseInsensitiveContains("person:") { refilter() }
    }

    /// The file's bytes, from its email or the .zip in it (call off the main thread).
    nonisolated static func data(_ item: GalleryItem, in file: MboxFile, _ meta: MessageMeta) -> Data? {
        Gallery.data(item, in: ParsedMessage(data: file.rawMessage(meta), forDisplay: false).allAttachments)
    }

    func previewGalleryItem(_ item: GalleryItem) {
        guard let file, let m = meta(item.message) else { return }
        preview { dir in
            guard let data = Self.data(item, in: file, m) else { return nil }
            let url = Exporter.uniqueURL(in: dir, name: Exporter.safeName(item.name, fallback: "attachment"))
            try data.write(to: url)
            return url
        }
    }

    // MARK: body search

    private func startBodyIndex(_ f: MboxFile, _ metas: [MessageMeta]) {
        let flag = CancelFlag()
        bodyIndexFlag = flag
        bodyIndexProgress = 0
        textIndexesDone = false
        Task.detached(priority: .utility) { [weak self] in
            let idx = BodyIndex.load(for: f, expectedCount: metas.count)
                ?? (try? BodyIndex.build(f, metas, progress: { p in
                    Task { @MainActor in
                        guard let self, !flag.cancelled, self.bodyIndexProgress != nil else { return }
                        self.bodyIndexProgress = p
                    }
                }, isCancelled: { flag.cancelled }))
            await self?.finishBodyIndex(idx, flag)
            // Then the text inside attachments, while message text already searches (S-074).
            guard idx != nil, !flag.cancelled else { return }
            var atts = BodyIndex.load(for: f, expectedCount: metas.count, kind: .attachments)
            if atts == nil {
                await self?.setAttachmentProgress(0, flag)
                atts = try? BodyIndex.build(f, metas, kind: .attachments, progress: { p in
                    Task { @MainActor in self?.setAttachmentProgress(p, flag) }
                }, isCancelled: { flag.cancelled })
            }
            await self?.finishAttachmentIndex(atts, flag)
            // Last, the slowest: words in photos and scanned PDFs (S-099).
            await self?.startImageText(after: flag)
        }
    }

    private static var photosOn: Bool { UserDefaults.standard.object(forKey: imageTextKey) as? Bool ?? true }
    private static var scansOn: Bool { UserDefaults.standard.object(forKey: scanTextKey) as? Bool ?? true }
    /// `mbox` in the app bundle reads photos in its own process; nil in builds without it.
    nonisolated static let imageTextHelper: URL? = {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/mbox")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }()
    private static var imageTextOn: Bool { galleryOn && (photosOn || scansOn) }

    /// Reads words in photos and scans once the text indexes are ready, at most half the cores: at open, or as soon as
    /// Settings turns the gallery or image text on (S-120). A saved result loads instead of reading again.
    func startImageText(after chain: CancelFlag? = nil) {
        if let chain { guard !chain.cancelled else { return } }
        else { guard bodyIndexProgress == nil, attachmentIndexProgress == nil, imageTextProgress == nil, imageIndex == nil else { return } }
        guard let f = file, attachmentIndex != nil, Self.imageTextOn else { if let chain { finishImageText(nil, chain) }; return }
        let flag = chain ?? CancelFlag()
        bodyIndexFlag = flag   // close() and stopImageText() cancel it
        let metas = byID, photos = Self.photosOn, scans = Self.scansOn
        Task.detached(priority: .utility) { [weak self] in
            var images = BodyIndex.load(for: f, expectedCount: metas.count, kind: .images)
            if images == nil {
                await self?.setImageTextProgress(0, flag)
                images = ImageTextHelper.read(f, metas, photos: photos, scans: scans, helper: Self.imageTextHelper, progress: { [weak self] p in
                    Task { @MainActor in self?.setImageTextProgress(p, flag) }
                }, isCancelled: { flag.cancelled })
            }
            await self?.finishImageText(images, flag)
        }
    }

    private func setImageTextProgress(_ p: Double, _ flag: CancelFlag) {
        guard !flag.cancelled else { return }
        if PerfProbe.mode != nil, Int(p * 20) != Int((imageTextProgress ?? -1) * 20) {
            PerfProbe.log(String(format: "image text %.0f%% at %.0f s, memory %.0f MB", p * 100, Date().timeIntervalSince(PerfProbe.openStarted), PerfProbe.memory().now))
        }
        imageTextProgress = p
    }

    private func finishImageText(_ idx: BodyIndex?, _ flag: CancelFlag) {
        guard !flag.cancelled else { return }
        textIndexesDone = true
        imageTextProgress = nil
        guard let idx else { return }
        imageIndex = idx
        textHits = [:]   // plain words now match image text too
        scheduleBodySearch()
        refilter()
    }

    /// Settings turned image text off: stop reading images and forget their text.
    func stopImageText() {
        guard imageTextProgress != nil || imageIndex != nil else { return }
        bodyIndexFlag?.cancelled = true
        imageTextProgress = nil
        imageIndex = nil
        textHits = [:]
        scheduleBodySearch()
        refilter()
    }

    private func setAttachmentProgress(_ p: Double, _ flag: CancelFlag) {
        if !flag.cancelled { attachmentIndexProgress = p }
    }

    private func finishAttachmentIndex(_ idx: BodyIndex?, _ flag: CancelFlag) {
        guard !flag.cancelled else { return }
        if PerfProbe.mode != nil { PerfProbe.log(String(format: "attachment text index ready at %.2f s", Date().timeIntervalSince(PerfProbe.openStarted))) }
        attachmentIndex = idx
        attachmentIndexProgress = nil
        textHits = [:]   // plain words now match attachment text too
        scheduleBodySearch()
        refilter()
    }

    private func finishBodyIndex(_ idx: BodyIndex?, _ flag: CancelFlag) {
        guard !flag.cancelled else { return }
        bodyIndex = idx
        bodyIndexProgress = nil
        if idx == nil { textIndexesDone = true }   // the attachment index never starts
        if idx == nil { info = String(localized: "Message text search unavailable") }   // headers still search; no need to interrupt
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
        let atts = attachmentIndex, images = imageIndex
        bodySearchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))   // same pause as the header filter; a lookup takes ~25 ms
            if Task.isCancelled { return }
            let found = await Task.detached(priority: .userInitiated) { missing.map { ($0, BodyIndex.matches($0, body: index, attachments: atts, images: images)) } }.value
            guard let self, !Task.isCancelled else { return }
            for (t, h) in found { self.textHits[t] = h }
            self.bodySearching = false
            self.refilter()
        }
    }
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

/// First words of each message's text for two-line rows, parsed off the main thread when a row asks; while searching,
/// a message with attachments whose hit is only inside one shows that instead (S-147).
/// Not observable: each row keeps its own snippet, so one arriving never redraws the others.
@MainActor
final class SnippetStore {
    private var cache: [Int: AttributedString] = [:]
    private var hits: [Int: AttributedString] = [:]   // rows with attachments, for `hitTerms`
    private var hitTerms: [String] = []
    private let gate = Gate(4)
    var file: MboxFile? {
        didSet { cache = [:]; hits = [:] }
    }

    func cached(_ id: Int, terms: [String]) -> AttributedString? { (!terms.isEmpty && terms == hitTerms ? hits[id] : nil) ?? cache[id] }

    /// Call from the row's `.task`: a row scrolled away before its turn is skipped.
    func load(_ m: MessageMeta, terms: [String]) async -> AttributedString? {
        if terms != hitTerms { hitTerms = terms; hits = [:] }
        let check = !terms.isEmpty && !m.attachments.isEmpty
        if let s = check ? hits[m.id] : cache[m.id] { return s }
        await gate.enter()
        defer { gate.leave() }
        guard !Task.isCancelled, let file else { return nil }
        let s = await Task.detached(priority: .utility) {
            let msg = ParsedMessage(data: file.rawMessage(m), forDisplay: false)
            if check, let (text, hit) = msg.attachmentSnippet(terms) {
                var word = AttributedString(text[hit])
                word.inlinePresentationIntent = .stronglyEmphasized
                return AttributedString(text[..<hit.lowerBound]) + word + AttributedString(text[hit.upperBound...])
            }
            return AttributedString(String(msg.searchText.split(whereSeparator: \.isWhitespace).prefix(40).joined(separator: " ").prefix(200)))
        }.value
        guard file === self.file else { return nil }   // mailbox changed meanwhile
        if !check { cache[m.id] = s } else if terms == hitTerms { hits[m.id] = s }
        return s
    }
}
