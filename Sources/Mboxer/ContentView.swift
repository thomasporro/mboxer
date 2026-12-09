import MboxCore
import QuickLook
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) var model
    @AppStorage("twoLineRows") private var twoLineRows = false
    @AppStorage("readerOnRight") private var readerOnRight = false
    @AppStorage("groupThreads") private var groupThreads = false
    @AppStorage("listWidth") private var listWidth = 460.0
    @AppStorage("listHeight") private var listHeight = 300.0
    @AppStorage(TextSize.key) private var textStep = 0
    @AppStorage("alwaysLoadRemoteImages") private var alwaysLoadRemoteImages = false
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(Workspace.self) private var workspace
    @AppStorage(WelcomeView.showKey) private var showWelcome = true
    @State private var dropping = false   // a file is dragged over the window

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar()
                .environment(\.sidebarRowSize, TextSize.sidebarRowSize(textStep))   // the sidebar's own native sizes
                .scaledFont(.body)
                .controlSize(TextSize.controlSize(textStep))
                .navigationSplitViewColumnWidth(min: 180, ideal: 230)
        } detail: {
            detail.id(ObjectIdentifier(model))   // each mailbox gets a fresh list and reader: message ids repeat across mailboxes
                .scaledFont(.body)   // the app's text size (S-080) for every view without its own style
                .controlSize(TextSize.controlSize(textStep))
        }
        // text size goes on the columns, not the split view: the toolbar keeps the system's size and round glass (S-132)
        .navigationTitle(model.file == nil ? "Mboxer" : model.mailboxName)
        .navigationSubtitle(model.source?.subtitle ?? "")   // where the mailbox came from (S-041)
        .toolbar { toolbarItems }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            Workspace.shared.open(files)
            return true
        } isTargeted: { dropping = $0 }
        .overlay { if GridOverlay.enabled { GridOverlay() } }   // MBOXER_GRID=1: grid, areas and probes
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Palette.accent, lineWidth: 3)   // grid: ok stroke width
                    .overlay {
                        Label("Drop to Open", systemImage: "tray.and.arrow.down")
                            .scaledFont(.title3, weight: .semibold)
                            .padding(.horizontal, Space.xl).padding(.vertical, Space.md)
                            .glassCapsule()
                    }
                    .padding(Space.sm)
                    .allowsHitTesting(false)
                    .transition(Motion.pop)
            }
        }
        .animation(Motion.ui, value: dropping)
        .alert(model.errorTitle, isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .quickLookPreview($model.previewURL)
        .sheet(item: $model.savedSearchSheet) { SaveSearchSheet(mode: $0) }
        .overlay { if model.quickFind.shown { QuickFindPanel().transition(Motion.pop) } }   // ⌘K (S-117)
        .onAppear {   // test hook: MBOXER_SETTINGS=<tab> opens Settings on that tab
            if ProcessInfo.processInfo.environment["MBOXER_SETTINGS"] != nil { openSettings() }
        }
        .onReceive(NotificationCenter.default.publisher(for: Snapshot.openSettings)) { _ in openSettings() }
        .onReceive(NotificationCenter.default.publisher(for: Snapshot.openWelcome)) { _ in openWindow(id: WelcomeView.id) }
        .onAppear(perform: showWelcomeIfEmpty)
        .onChange(of: workspace.hasOpenMailbox) { _, open in if !open { showWelcomeIfEmpty() } }   // the last one closed
        .onChange(of: groupThreads) { _, v in if model.groupThreads != v { model.groupThreads = v } }   // set in Settings
        .onChange(of: model.originalRequest) { _, ref in
            guard let ref else { return }
            openWindow(id: "original", value: ref)
            model.originalRequest = nil
        }
    }

    /// Nothing open: the welcome window instead of an empty main window (S-086), unless turned off there.
    func showWelcomeIfEmpty() {
        guard Snapshot.dir == nil, PerfProbe.mode == nil, showWelcome, !workspace.hasOpenMailbox else { return }
        openWindow(id: WelcomeView.id)
        dismissWindow(id: "main")
    }

    @ViewBuilder var listPane: some View {
        switch model.page {
        case .people: PeopleTable()
        case .attachments: GalleryView()
        case .statistics: EmptyView()   // shown full size instead of the panes
        case .mail: messageList
        }
    }

    @ViewBuilder var readerPane: some View {
        if model.showPeople { PersonDetail() } else { Reader() }
    }

    var messageList: some View {
        Group {
            // No results: replace the table (headers too) instead of drawing over it.
            if model.filtered.isEmpty, !model.searchText.isEmpty, !(model.bodySearching && model.bodyIndexProgress == nil) {
                NoResults()
            } else if twoLineRows { MessageList().id(model.rowsVersion) } else { MessageTable() }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(listTitle).scaledFont(.headline).lineLimit(1)
                        ListCount()
                        if let c = model.searchCoverage, !model.filtered.isEmpty {
                            Text(c).scaledFont(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    .layoutPriority(1)   // the title keeps its width; the buttons drop their words first
                    Spacer()
                    // icons only when the list column is too narrow for the words
                    ViewThatFits(in: .horizontal) {
                        ListActions(compact: false)
                        ListActions(compact: true)
                    }
                }
                .padding(.horizontal, Space.md)
                .padding(.top, Space.sm)
                .gridProbe("title", area: "list")
                FilterChips().gridProbe("chips", area: "list")
            }
            .background(Palette.pane)
        }
        .onKeyPress(.space) { model.quickLook(); return .handled }   // Space previews, as in Finder and Mail
        .overlay(alignment: .bottom) { StatusBar() }   // only while work runs; the list reaches the card's bottom
        .gridArea("list", inset: 0)
        .paneCard()
    }

    var mailboxName: String { model.listName }

    var listTitle: String {
        if let saved = model.activeSavedSearch { return saved.name }
        return model.searchText.isEmpty ? mailboxName : String(localized: "Search results in \(mailboxName)")
    }

    @ViewBuilder var detail: some View {
        @Bindable var model = model
        if model.indexing {
            IndexingView()
        } else if model.file == nil {
            EmptyWindow()
        } else {
            VStack(spacing: Space.sm) {
            if model.page == .statistics {
                StatisticsView()   // no email to read beside it: the page takes the whole area
            } else {
            // Own split instead of HSplitView/VSplitView: those resize the list to fit whatever email is opened.
            GeometryReader { geo in
                if readerOnRight {
                    HStack(spacing: 0) {
                        listPane.frame(width: min(max(listWidth, 320), max(geo.size.width - 420, 320)))
                        SplitHandle(size: $listWidth, vertical: false)
                        readerPane.frame(maxWidth: .infinity, maxHeight: .infinity).paneCard()
                    }
                } else {
                    VStack(spacing: 0) {
                        listPane.frame(height: min(max(listHeight, 160), max(geo.size.height - 200, 160)))
                            .gridProbe("list pane", area: "panes")
                        SplitHandle(size: $listHeight, vertical: true)
                        readerPane.frame(maxWidth: .infinity, maxHeight: .infinity).paneCard()
                            .gridProbe("reader pane", area: "panes")
                    }
                }
            }
            }
            }
            .padding([.horizontal, .bottom], Space.sm)
            .background(Palette.backdrop)   // a shade darker than the cards, so they read as cards
            .gridArea("panes", inset: Space.sm)
            // System search field (⌘F, Esc) at the trailing end of the toolbar, as in Mail; the query syntax is Gmail's.
            .searchable(text: $model.searchText, prompt: "Search")
            .searchSuggestions { PeopleSuggestions() }
            .modifier(SearchFocus(request: model.searchFocusRequest))
        }
    }
}

/// Window toolbar: actions for the mailbox and the selected message (S-020).
extension ContentView {
    @ToolbarContentBuilder var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button { Workspace.shared.openPanel() } label: { Label("Open Mailbox…", systemImage: "tray.and.arrow.down") }
                .help("Open an mbox file or an Apple Mail export (⌘O)")
        }
        if model.file != nil {
            ToolbarItem(placement: .navigation) {   // swaps the whole content area, so it sits with the mailbox, not the message actions
                Toggle(isOn: Binding(get: { model.page == .statistics }, set: { model.page = $0 ? .statistics : .mail })) {
                    Label("Statistics", systemImage: "chart.bar")
                }
                .toggleStyle(.button)
                .help("Show who and what these emails come from (⇧⌘S)")
            }
        }
        if model.file != nil {
            ToolbarItemGroup(placement: .primaryAction) {
                ExportMenu()   // a document icon, not the Share glyph: it saves files, it doesn't share
                let atts = model.shownMessages.flatMap(\.allAttachments)
                Button { model.saveAll(atts) } label: { Label("Save Attachments…", systemImage: "paperclip") }
                    .disabled(atts.isEmpty)
                    .help(atts.isEmpty ? String(localized: "This message has no attachments") : String(inflecting: "Save ^[\(atts.count) attachment](inflect: true) to a folder"))
                Button { model.remoteImagesID = model.newestShownID } label: { Label("Load Remote Images", systemImage: "photo") }
                    .disabled(!model.canLoadRemoteImages(always: alwaysLoadRemoteImages))
                    .help("Load this message's pictures from the internet; the sender can see that you opened it")
            }
        }
    }
}

/// Draggable divider between the list and the reader; the list keeps its size until the user drags it.
struct SplitHandle: View {
    @Binding var size: Double
    let vertical: Bool   // true: list above, reader below
    @State private var start: Double?

    var body: some View {
        Color.clear   // the gap between the two cards is the handle
            .frame(width: vertical ? nil : 8, height: vertical ? 8 : nil)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { (vertical ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    if start == nil { start = size }
                    size = max(160, start! + (vertical ? g.translation.height : g.translation.width))
                }
                .onEnded { _ in start = nil })
            .accessibilityElement()
            .accessibilityLabel(vertical ? "List height" : "List width")
            .accessibilityValue("\(Int(size)) points")
            .accessibilityAdjustableAction { d in size = max(160, size + (d == .increment ? 40 : -40)) }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) var model
    static let all = "\u{1}all"          // sidebar tag of All Messages (model: selectedLabel "")
    static let savedPrefix = "\u{1}saved:"
    static let boxPrefix = "\u{1}box:"
    static let yearPrefix = "\u{1}year:"
    static let people = "\u{1}people"     // sidebar tag of the People page (S-075)
    static let attachments = "\u{1}attachments"   // and of the attachments gallery (S-100)
    static let openPrefix = "\u{1}open:"  // an open mailbox's row (S-087): selecting it switches mailbox
    @Environment(Workspace.self) var workspace
    @AppStorage("sidebarYearsExpanded") private var yearsExpanded = false

    @ViewBuilder var body: some View {
        if model.file == nil {
            // Only the open folder's mailboxes until a mailbox is open.
            List(selection: Binding<String?>(get: { nil }, set: { tag in
                if let tag, tag.hasPrefix(Self.boxPrefix) { model.switchMailbox(URL(fileURLWithPath: String(tag.dropFirst(Self.boxPrefix.count)))) }
                if let tag, tag.hasPrefix(Self.openPrefix) { workspace.select(Int(tag.dropFirst(Self.openPrefix.count)) ?? 0) }
            })) {
                OpenMailboxes()
                folderSection
            }
        } else {
            labels
        }
    }

    /// The mailboxes of the open folder (S-057); the one shown is bold. Selecting a row switches mailbox, so the
    /// selection itself stays on the mailbox's labels.
    @ViewBuilder var folderSection: some View {
        if let folder = model.folder {
            Section(folder.name) {
                ForEach(folder.mailboxes, id: \.boxTag) { url in
                    let open = url == model.openedURL
                    Label(MailboxSource.name(url), systemImage: open ? "archivebox.fill" : "archivebox")
                        .fontWeight(open ? .semibold : nil)
                        .lineLimit(1)
                        .help(url.path)
                        .badge(folder.counts[url].map { Text($0, format: .number) } ?? Text("—"))
                        .tag(Optional(Self.boxPrefix + url.path))
                }
            }
        }
    }

    private func count(_ l: LabelCount) -> Int {
        guard let sc = model.searchCounts else { return l.count }
        return l.name == Self.all ? sc.all : (sc.labels[l.name] ?? 0)
    }

    @ViewBuilder var labels: some View {
        let system = model.labelCounts.filter { GmailLabels.systemRank($0.name) != nil }
            .sorted { GmailLabels.systemRank($0.name)! < GmailLabels.systemRank($1.name)! }
        let categories = model.labelCounts.filter { GmailLabels.isCategory($0.name) }
        let own = model.labelCounts.filter { GmailLabels.isUser($0.name) }
        // Rows are selected by their ForEach id: a static "All Messages" row (tag "") could never be selected, so clicking it
        // did nothing. It is a ForEach row with a sentinel id instead.
        let deleted = model.labelCounts.first { $0.name == MailFlags.deleted }?.count ?? 0   // not in All Messages
        let mailboxes = [LabelCount(name: Self.all, count: model.messages.count - deleted),
                         LabelCount(name: Self.people, count: model.people.persons.count),
                LabelCount(name: Self.attachments, count: model.galleryItems?.count ?? 0)] + system
        let sc = model.searchCounts
        List(selection: Binding<String?>(
            get: {
                if model.showPeople { return Self.people }
                if model.page == .attachments { return Self.attachments }
                if model.page == .statistics { return nil }   // opened from the toolbar: any row goes back to the mail
                if let saved = model.activeSavedSearch { return saved.savedTag }
                if let y = model.selectedYear { return Self.yearPrefix + String(y) }
                return model.selectedLabel.isEmpty ? Self.all : model.selectedLabel
            },
            set: { tag in
                guard let tag else { return }
                if tag == Self.attachments {
                    model.page = .attachments
                } else if tag == Self.people {
                    model.showPeople = true
                    if model.selectedPerson == nil { model.selectedPerson = model.people.persons.first?.id }
                } else if tag.hasPrefix(Self.yearPrefix) {
                    model.selectedYear = Int(tag.dropFirst(Self.yearPrefix.count))
                } else if tag.hasPrefix(Self.openPrefix) {
                    workspace.select(Int(tag.dropFirst(Self.openPrefix.count)) ?? 0)
                } else if tag.hasPrefix(Self.boxPrefix) {
                    model.switchMailbox(URL(fileURLWithPath: String(tag.dropFirst(Self.boxPrefix.count))))
                } else if tag.hasPrefix(Self.savedPrefix) {
                    let raw = String(tag.dropFirst(Self.savedPrefix.count))
                    if let s = model.savedSearches.first(where: { $0.id.uuidString == raw }) { model.applySavedSearch(s) }
                } else if tag == Self.all {
                    if model.activeSavedSearch?.label.isEmpty == true { model.searchText = "" }
                    model.selectedLabel = ""
                    model.selectedYear = nil
                } else {
                    model.selectedLabel = tag
                }
            }
        )) {
            OpenMailboxes()
            folderSection
            Section("Mailboxes") {
                ForEach(mailboxes) { l in
                    let all = l.name == Self.all, people = l.name == Self.people, files = l.name == Self.attachments
                    let c = people || files ? l.count : count(l)
                    Label(all ? String(localized: "All Messages") : people ? String(localized: "People") : files ? String(localized: "Attachments") : l.name,
                          systemImage: all ? "tray.full" : people ? "person.2" : files ? "photo.on.rectangle" : GmailLabels.icon(l.name))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .trailing) {   // a spinner in the badge's place while the attachment list loads
                            if files, let p = model.galleryProgress {
                                ProgressView().controlSize(.mini).accessibilityLabel(Text("Finding attachments \(Int(p * 100))%"))
                            }
                        }
                        // People and Attachments show totals, not search matches: never dimmed
                        .opacity(sc != nil && c == 0 && !people && !files ? 0.45 : 1)
                        .badge(files && model.galleryProgress != nil ? 0 : c).tag(Optional(l.name))
                }
            }
            if !model.savedSearches.isEmpty {
                Section("Saved Searches") {
                    ForEach(model.savedSearches, id: \.savedTag) { s in
                        SavedSearchRow(search: s, selected: model.activeSavedSearch?.id == s.id)
                            .tag(Optional(s.savedTag))
                    }
                }
            }
            if !categories.isEmpty {
                Section("Categories") {
                    ForEach(categories) { l in
                        let c = count(l)
                        Label(GmailLabels.categoryName(l.name), systemImage: "square.grid.2x2")
                            .opacity(sc != nil && c == 0 ? 0.45 : 1)
                            .badge(c).tag(Optional(l.name))
                    }
                }
            }
            if !own.isEmpty {
                Section("Labels") {
                    ForEach(own) { l in
                        let c = count(l)
                        Label {
                            Text(l.name)
                        } icon: {
                            Image(systemName: "tag.fill").foregroundStyle(stableColor(l.name))
                        }
                        .opacity(sc != nil && c == 0 ? 0.45 : 1)
                        .badge(c)
                        .tag(Optional(l.name))
                    }
                }
            }
            if model.yearCounts.count > 1 {
                // Open while a year is selected, so the selected row never hides.
                Section("Years", isExpanded: Binding(get: { yearsExpanded || model.selectedYear != nil }, set: { yearsExpanded = $0 })) {
                    ForEach(model.yearCounts, id: \.year.yearTag) { y in
                        let c = sc.map { $0.years[y.year] ?? 0 } ?? y.count
                        Label(String(y.year), systemImage: "calendar")
                            .opacity(sc != nil && c == 0 ? 0.45 : 1)
                            .badge(c).tag(Optional(Self.yearPrefix + String(y.year)))
                    }
                }
            }
        }
    }
}

struct Reader: View {
    @Environment(AppModel.self) var model
    @State private var shown: [ConversationItem]?   // last loaded page: kept while the next one parses, so the web view is reused

    /// The email or conversation to show, nil while it is still being parsed.
    var current: [ConversationItem]? { model.shownItems.isEmpty ? nil : model.shownItems }

    var body: some View {
        if model.selection.count == 1 {
            let current = current
            Group {
                // While the next email parses, the previous page stays mounted (the web view is reused) under the skeleton.
                if let items = current ?? shown { ConversationView(items: items, pending: current == nil) } else { MessageSkeleton() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) { if model.showFind { FindBar().padding(Space.md).transition(Motion.rise) } }
            .animation(Motion.ui, value: model.showFind)
            .onChange(of: current?.map(\.id)) { _, ids in
                if ids != nil { shown = current }
                if let s = model.summary, ids?.first != s.key { model.closeSummary() }   // another conversation
                if let k = model.threadAskKey, ids?.first != k { model.closeThreadAsk() }
            }
            .onAppear { shown = current }
        } else {
            let n = model.selection.count
            ContentUnavailableView {
                Label(n == 0 ? String(localized: "No Message Selected") : model.groupThreads
                      ? String(inflecting: "^[\(n) Conversation](inflect: true) Selected") : String(inflecting: "^[\(n) Message](inflect: true) Selected"), systemImage: n == 0 ? "envelope" : "envelope.stack")
                    .contentTransition(.numericText())
                    .animation(Motion.numberRoll, value: n)
            } actions: {
                if n > 1 {
                    HStack {
                        Button("Export as Email Files…") { model.exportSelected() }.disabled(model.exportProgress != nil)
                        Button("Export as Mailbox…") { model.exportMailbox() }.disabled(model.exportProgress != nil)
                        Button("Save Attachments…") { model.saveAttachments(of: model.selection) }
                            .disabled(!model.groupThreads && model.selection.compactMap(model.meta).allSatisfy { $0.attachments.isEmpty })
                    }
                    .fixedSize()
                }
            }
        }
    }
}

/// A saved search in the sidebar. Its Rename and Delete sit behind a "…" button that shows on hover
/// or while selected, as in Mail's sidebar, and on right-click.
private struct SavedSearchRow: View {
    @Environment(AppModel.self) var model
    let search: SavedSearch
    let selected: Bool
    @State private var hover = false

    var body: some View {
        Label(search.name, systemImage: "magnifyingglass")
            .lineLimit(1)
            .help(search.label.isEmpty ? search.query : "\(search.query) — in \(search.label)")
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .trailing) {
                Menu { actions } label: { Image(systemName: "ellipsis.circle").foregroundStyle(.secondary) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .opacity(hover || selected ? 1 : 0)
                    .accessibilityLabel(Text("Options for \(search.name)"))
                    .help("Rename or delete this saved search")
            }
            .onHover { hover = $0 }
            .contextMenu { actions }
    }

    @ViewBuilder private var actions: some View {
        Button("Rename…") { model.savedSearchSheet = .rename(search) }
        Divider()
        Button("Delete", role: .destructive) { model.deleteSavedSearch(search.id) }
    }
}

// The sidebar List selects rows by their ForEach id, so rows outside the label list use their selection tag as id.
private extension Int { var yearTag: String { Sidebar.yearPrefix + String(self) } }
private extension URL { var boxTag: String { Sidebar.boxPrefix + path } }
private extension SavedSearch { var savedTag: String { Sidebar.savedPrefix + id.uuidString } }

/// ⌘F puts the cursor in the toolbar search field, as Mail's mailbox search (S-081).
private struct SearchFocus: ViewModifier {
    let request: Int
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.searchFocused($focused).onChange(of: request) { focused = true }
        } else {
            content
        }
    }
}
