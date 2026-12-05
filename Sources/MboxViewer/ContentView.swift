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
    @Environment(\.openSettings) private var openSettings
    @State private var dropping = false   // a file is dragged over the window

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 180, ideal: 230)
        } detail: {
            detail
        }
        .navigationTitle(model.file.map { $0.url.deletingPathExtension().lastPathComponent } ?? "MboxViewer")
        .hiddenToolbarTitle()   // Outlook-style: centred search instead; the mailbox name heads the list
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: \.isFileURL) else { return false }
            model.open(url)
            return true
        } isTargeted: { dropping = $0 }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .overlay {
                        Label("Drop to Open", systemImage: "tray.and.arrow.down")
                            .font(.title3.weight(.semibold))
                            .padding(.horizontal, 18).padding(.vertical, 10)
                            .glassCapsule()
                    }
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .alert(model.errorTitle, isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .quickLookPreview($model.previewURL)
        .onAppear {   // test hook: MBOXVIEWER_SETTINGS=<tab> opens Settings on that tab
            if ProcessInfo.processInfo.environment["MBOXVIEWER_SETTINGS"] != nil { openSettings() }
        }
        .onReceive(NotificationCenter.default.publisher(for: Snapshot.openSettings)) { _ in openSettings() }
        .onChange(of: groupThreads) { _, v in if model.groupThreads != v { model.groupThreads = v } }   // set in Settings
    }

    var messageList: some View {
        Group {
            // No results: replace the table (headers too) instead of drawing over it.
            if model.filtered.isEmpty, !model.searchText.isEmpty, !(model.bodySearching && model.bodyIndexProgress == nil) {
                NoResults()
            } else if twoLineRows { MessageList() } else { MessageTable() }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(model.searchText.isEmpty ? mailboxName : "Search results in \(mailboxName)").font(.headline).lineLimit(1)
                    Spacer()
                    SortMenu().menuStyle(.borderlessButton).fixedSize()
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
                FilterChips()
            }
            .background(.background)
        }
        .safeAreaInset(edge: .bottom) { StatusBar() }   // rows scroll under the floating glass bar
        .paneCard()
    }

    var mailboxName: String {
        let l = model.selectedLabel
        return l.isEmpty ? "All Messages" : GmailLabels.isCategory(l) ? GmailLabels.categoryName(l) : l
    }

    @ViewBuilder var detail: some View {
        @Bindable var model = model
        if model.indexing {
            IndexingView()
        } else if model.file == nil {
            EmptyWindow()
        } else {
            VStack(spacing: 6) {
            CommandBar()
            // Own split instead of HSplitView/VSplitView: those resize the list to fit whatever email is opened.
            GeometryReader { geo in
                if readerOnRight {
                    HStack(spacing: 0) {
                        messageList.frame(width: min(max(listWidth, 320), max(geo.size.width - 420, 320)))
                        SplitHandle(size: $listWidth, vertical: false)
                        Reader().frame(maxWidth: .infinity, maxHeight: .infinity).paneCard()
                    }
                } else {
                    VStack(spacing: 0) {
                        messageList.frame(height: min(max(listHeight, 160), max(geo.size.height - 200, 160)))
                        SplitHandle(size: $listHeight, vertical: true)
                        Reader().frame(maxWidth: .infinity, maxHeight: .infinity).paneCard()
                    }
                }
            }
            }
            .padding([.horizontal, .bottom], 8)
            // System search field (Liquid Glass, ⌘F, Esc), centred like Outlook; the query syntax is Gmail's.
            .searchable(text: $model.searchText, placement: .toolbarPrincipal, prompt: "Search mail")
        }
    }
}

/// Gmail's search options panel: fills the query from fields (and the fields from the current query).
struct SearchOptions: View {
    @Environment(AppModel.self) var model
    @State private var form = SearchForm()
    @State private var label = ""

    static let within: [(String, Int)] = [("Any time", 0), ("1 day", 1), ("3 days", 3), ("1 week", 7), ("2 weeks", 14),
                                          ("1 month", 30), ("2 months", 61), ("6 months", 183), ("1 year", 365)]

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("From", text: $form.from, prompt: Text("Name or address"))
                TextField("To", text: $form.to, prompt: Text("Name or address (also Cc, Bcc)"))
                TextField("Subject", text: $form.subject)
                TextField("Has the words", text: $form.words)
                TextField("Doesn't have", text: $form.without)
                LabeledContent("Size") {
                    HStack(spacing: 6) {
                        Picker("Size", selection: $form.sizeLarger) {
                            Text("greater than").tag(true)
                            Text("less than").tag(false)
                        }
                        .labelsHidden().fixedSize()
                        TextField("Size", value: $form.size, format: .number, prompt: Text("any"))
                            .labelsHidden().frame(width: 60).multilineTextAlignment(.trailing)
                        Picker("Unit", selection: $form.sizeUnit) {
                            Text("MB").tag("M")
                            Text("KB").tag("K")
                            Text("bytes").tag("")
                        }
                        .labelsHidden().fixedSize()
                    }
                }
                LabeledContent("Date within") {
                    HStack(spacing: 6) {
                        Picker("Date within", selection: $form.withinDays) {
                            ForEach(Self.within, id: \.1) { Text($0.0).tag($0.1) }
                        }
                        .labelsHidden().fixedSize()
                        if form.withinDays > 0 {
                            Text("of").foregroundStyle(.secondary)
                            DatePicker("Date", selection: $form.date, displayedComponents: .date)
                                .labelsHidden().datePickerStyle(.field)
                        }
                    }
                }
                Picker("Search in", selection: $label) {
                    Text("All Mail").tag("")
                    Divider()
                    ForEach(model.labelCounts) { l in
                        Text(GmailLabels.isCategory(l.name) ? GmailLabels.categoryName(l.name) : l.name).tag(l.name)
                    }
                }
                Toggle("Has attachment", isOn: $form.attachment)
            }
            .formStyle(.grouped)
            HStack {
                Button("Clear") { form = SearchForm(); label = "" }
                Spacer()
                Button("Cancel") { model.showSearchOptions = false }
                    .keyboardShortcut(.cancelAction)
                Button("Search") {
                    model.selectedLabel = label
                    model.searchText = form.query()
                    model.showSearchOptions = false
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 16)
        }
        .frame(width: 460)
        .onAppear {
            form = SearchForm(model.searchText)
            label = model.selectedLabel
        }
    }
}

/// Gmail-style quick filters under the list title; each edits the search query, so they combine with typed operators.
struct FilterChips: View {
    @Environment(AppModel.self) var model

    static let timeOps: Set<String> = ["after", "before", "older", "newer", "older_than", "newer_than"]
    static let times: [(String, String)] = [("Last 7 days", "newer_than:7d"), ("Last 30 days", "newer_than:30d"),
                                            ("Last year", "newer_than:1y"), ("Older than a week", "older_than:7d"),
                                            ("Older than a month", "older_than:1m"), ("Older than 6 months", "older_than:6m"),
                                            ("Older than a year", "older_than:1y")]

    var tokens: [String] { SearchQuery.tokens(model.searchText) }
    func value(_ op: String) -> String? {
        tokens.lazy.map(SearchQuery.split).first { !$0.negated && $0.op == op }?.value
    }

    var body: some View {
        @Bindable var model = model
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                senderChip
                timeChip
                toggle("Has attachment", "paperclip", "has:attachment")
                toggle("Unread", "envelope.badge", "is:unread")
                toggle("Starred", "star", "is:starred")
                toggle("Important", "flag", "is:important")
                Button { model.showSearchOptions = true } label: { Label("Search Options", systemImage: "slider.horizontal.3") }
                    .buttonStyle(.plain)
                    .chip(active: false)
                    .help("Gmail's search options: from, to, subject, words, size, dates, label")
                    .popover(isPresented: $model.showSearchOptions, arrowEdge: .bottom) { SearchOptions() }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .glassGroup(spacing: 6)
        }
        .padding(.bottom, 4)
    }

    var senderChip: some View {
        let current = value("from")
        return Menu {
            if current != nil {
                Button("Any Sender") { set(["from"], nil) }
                Divider()
            }
            Section("Frequent in This List") {
                ForEach(topSenders, id: \.addr) { s in
                    Button("\(s.name) (\(s.count))") { set(["from"], "from:" + s.addr) }
                }
            }
        } label: {
            Text(current.map { "From: \($0)" } ?? "From")
        }
        .chip(active: current != nil)
    }

    var timeChip: some View {
        let current = tokens.first { SearchQuery.split($0).op.map(Self.timeOps.contains) ?? false }
        let name = current.map { c in Self.times.first { $0.1 == c }?.0 ?? "Custom dates" }
        return Menu {
            Button("Any Time") { set(Self.timeOps, nil) }
            Divider()
            ForEach(Self.times, id: \.1) { t in
                Toggle(t.0, isOn: Binding(get: { current == t.1 }, set: { _ in set(Self.timeOps, t.1) }))
            }
            Divider()
            Button("Custom Range…") { model.showSearchOptions = true }
        } label: {
            Text(name ?? "Any Time")
        }
        .chip(active: current != nil)
    }

    func toggle(_ title: String, _ icon: String, _ token: String) -> some View {
        let on = SearchQuery.contains(token, in: model.searchText)
        return Button { model.searchText = SearchQuery.toggling(token, in: model.searchText) } label: {
            Label(title, systemImage: on ? "checkmark" : icon)
        }
        .buttonStyle(.plain)
        .chip(active: on)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    func set(_ ops: Set<String>, _ token: String?) {
        model.searchText = SearchQuery.replacing(ops, in: model.searchText, with: token)
    }

    /// Most frequent senders among the rows shown now.
    var topSenders: [(name: String, addr: String, count: Int)] {
        var counts: [String: (String, Int)] = [:]
        for m in model.filtered.prefix(5000) {
            let a = emailAddress(m.from).lowercased()
            counts[a] = (m.sender, (counts[a]?.1 ?? 0) + 1)
        }
        return counts.sorted { $0.value.1 > $1.value.1 }.prefix(10).map { ($0.value.0, $0.key, $0.value.1) }
    }
}

private struct Chip: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        content
            .font(.callout)
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .foregroundStyle(active ? Color.accentColor : Color.primary)
            .contentShape(Capsule())
            .glassChip(active: active)
    }
}

extension View {
    func chip(active: Bool) -> some View { modifier(Chip(active: active)) }
}

/// Actions for the selection, under the title bar (Outlook-style command bar).
struct CommandBar: View {
    @Environment(AppModel.self) var model
    @AppStorage("alwaysLoadRemoteImages") private var alwaysLoadRemoteImages = false

    /// What the reader shows: the whole conversation or the single email.
    var shown: [ParsedMessage] {
        guard model.selection.count == 1 else { return [] }
        if !model.threadMessages.isEmpty { return model.conversation?.map(\.msg) ?? [] }
        return model.reading.map { [$0] } ?? []
    }
    var newestID: Int? { model.threadMessages.isEmpty ? model.readingID : model.conversation?.last?.id }

    var body: some View {
        HStack(spacing: 8) {
            Button { model.openPanel() } label: { Label("Open Mailbox…", systemImage: "tray.and.arrow.down") }
                .glassButton(prominent: true)
                .help("Open another .mbox file")
            HStack(spacing: 6) {
                Button { model.exportSelected() } label: { Label("Export .eml", systemImage: "square.and.arrow.up") }
                    .disabled(model.selection.isEmpty || model.exportProgress != nil)
                    .help("Save the selected messages as .eml files")
                let atts = shown.flatMap(\.attachments)
                Button { model.saveAll(atts) } label: { Label("Save Attachments", systemImage: "paperclip") }
                    .disabled(atts.isEmpty)
                    .help(atts.isEmpty ? "No attachments" : "Save \(atts.count) attachment\(atts.count == 1 ? "" : "s")…")
                Button { model.remoteImagesID = newestID } label: { Label("Load Images", systemImage: "photo") }
                    .disabled(alwaysLoadRemoteImages || newestID == nil || model.remoteImagesID == newestID)
                    .help("Load remote images for this email; the sender can see that you opened it")
            }
            .glassButton()
            .labelStyle(.titleAndIcon)
            .glassGroup(spacing: 6)
            Spacer()
        }
        .controlSize(.large)
        .padding(.horizontal, 2)
        .padding(.vertical, 2)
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

/// A search with no rows; says when message text isn't searchable yet.
struct NoResults: View {
    @Environment(AppModel.self) var model

    var body: some View {
        ContentUnavailableView {
            Label("No Results", systemImage: "magnifyingglass")
        } description: {
            Text("No messages match “\(model.searchText)”.")
            if let p = model.bodyIndexProgress {
                Text("Message text is still being indexed (\(Int(p * 100))%). Matches in message text will appear when it finishes.")
            }
        } actions: {
            Button("Clear Search") { model.searchText = "" }
            Button("Search Options…") { model.showSearchOptions = true }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// First open of a mailbox: which one, how far, how many found, and a way out.
struct IndexingView: View {
    @Environment(AppModel.self) var model

    var body: some View {
        VStack(spacing: 12) {
            Text("Indexing “\(model.indexingName)”").font(.title3.weight(.semibold))
                .lineLimit(1).truncationMode(.middle)
            ProgressView(value: model.progress)
                .accessibilityValue("\(Int(model.progress * 100)) percent")
            Text("\(model.indexingFound.formatted()) messages found").monospacedDigit().foregroundStyle(.secondary)
            Text("Only needed the first time. Next time this mailbox opens instantly.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Cancel") { model.close() }.keyboardShortcut(.cancelAction)
        }
        .frame(width: 380)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// No mailbox open: what the app is for, and the ways to open one.
struct EmptyWindow: View {
    @Environment(AppModel.self) var model

    var body: some View {
        ContentUnavailableView {
            Label("No Mailbox Open", systemImage: "tray")
        } description: {
            Text("Open a Gmail Takeout .mbox file, or drop one here. MboxViewer only reads it and never changes it.")
        } actions: {
            VStack(spacing: 16) {
                Button("Open Mailbox…") { model.openPanel() }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
                let recents = model.recentMailboxes
                if !recents.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Recent Mailboxes").font(.headline).foregroundStyle(.secondary)
                        ForEach(recents, id: \.self) { url in
                            Button { model.open(url) } label: {
                                Label(url.deletingPathExtension().lastPathComponent, systemImage: "tray.full")
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            .buttonStyle(.link)
                            .help(url.deletingLastPathComponent().path)
                        }
                    }
                    .frame(maxWidth: 360, alignment: .leading)
                }
            }
        }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) var model

    @ViewBuilder var body: some View {
        if model.file == nil {
            List {}   // nothing to list until a mailbox is open
        } else {
            labels
        }
    }

    @ViewBuilder var labels: some View {
        let system = model.labelCounts.filter { GmailLabels.systemRank($0.name) != nil }
            .sorted { GmailLabels.systemRank($0.name)! < GmailLabels.systemRank($1.name)! }
        let categories = model.labelCounts.filter { GmailLabels.isCategory($0.name) }
        let own = model.labelCounts.filter { GmailLabels.isUser($0.name) }
        List(selection: Binding<String?>(get: { model.selectedLabel }, set: { model.selectedLabel = $0 ?? "" })) {
            Section("Mailboxes") {
                Label("All Messages", systemImage: "tray.full")
                    .badge(model.messages.count)
                    .tag(Optional(""))
                ForEach(system) { l in
                    Label(l.name, systemImage: GmailLabels.icon(l.name)).badge(l.count).tag(Optional(l.name))
                }
            }
            if !categories.isEmpty {
                Section("Categories") {
                    ForEach(categories) { l in
                        Label(GmailLabels.categoryName(l.name), systemImage: "square.grid.2x2")
                            .badge(l.count).tag(Optional(l.name))
                    }
                }
            }
            if !own.isEmpty {
                Section("Labels") {
                    ForEach(own) { l in
                        Label {
                            Text(l.name)
                        } icon: {
                            Image(systemName: "tag.fill").foregroundStyle(stableColor(l.name))
                        }
                        .badge(l.count)
                        .tag(Optional(l.name))
                    }
                }
            }
        }
    }
}

struct MessageTable: View {
    @Environment(AppModel.self) var model

    var body: some View {
        @Bindable var model = model
        Table(model.filtered, selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn("From", value: \.sender) { m in Text(m.sender).lineLimit(1).help(m.from) }
                .width(min: 100, ideal: 190)
            TableColumn("Subject", value: \.subject) { m in
                HStack {
                    Text(m.subject.isEmpty ? "(no subject)" : m.subject).lineLimit(1)
                    ThreadBadge(n: model.groupThreads ? model.threadCount(m) : 1)
                }
            }
            .width(min: 150, ideal: 480)
            TableColumn("Labels") { m in LabelChips(labels: m.labels) }
                .width(min: 60, ideal: 150)
            TableColumn("Date", value: \.sortDate) { m in
                Text(Fmt.smart(m.date)).foregroundStyle(.secondary)
                    .help(m.date.map { Fmt.full.string(from: $0) } ?? "")
            }
            .width(min: 70, ideal: 90, max: 140)
        }
        .exportContextMenu(model)
    }
}

/// Mail-style two-line rows (option in Settings).
struct MessageList: View {
    @Environment(AppModel.self) var model

    var body: some View {
        @Bindable var model = model
        List(model.filtered, selection: $model.selection) { m in
            MessageRow(m: m, threadCount: model.groupThreads ? model.threadCount(m) : 1, snippets: model.snippets)
        }
        .listStyle(.inset)
        .exportContextMenu(model)
    }
}

struct MessageRow: View {
    let m: MessageMeta
    let threadCount: Int
    let snippets: SnippetStore
    @State private var snippet: String?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Avatar(name: m.sender, key: m.from)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(m.sender).fontWeight(.semibold).lineLimit(1).help(m.from)
                    ThreadBadge(n: threadCount)
                    Spacer()
                    Text(Fmt.smart(m.date)).font(.caption).foregroundStyle(.secondary)
                        .help(m.date.map { Fmt.full.string(from: $0) } ?? "")
                }
                Text(m.subject.isEmpty ? "(no subject)" : m.subject).lineLimit(1)
                Text(snippet ?? snippets.cached(m.id) ?? " ").font(.callout).foregroundStyle(.secondary).lineLimit(2)
                LabelChips(labels: m.labels)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .task(id: m.id) { snippet = await snippets.load(m) }
    }
}

/// Sort for two-line rows (the table sorts by its column headers); the button names the current order.
struct SortMenu: View {
    @Environment(AppModel.self) var model

    static let options: [(name: String, order: KeyPathComparator<MessageMeta>)] = [
        ("Newest First", KeyPathComparator(\MessageMeta.sortDate, order: .reverse)),
        ("Oldest First", KeyPathComparator(\MessageMeta.sortDate)),
        ("Sender", KeyPathComparator(\MessageMeta.sender)),
        ("Subject", KeyPathComparator(\MessageMeta.subject)),
    ]

    var current: String {
        Self.options.first { $0.order == model.sortOrder.first }?.name ?? "Sort"
    }

    var body: some View {
        Menu {
            ForEach(Self.options, id: \.name) { o in
                Toggle(o.name, isOn: Binding(get: { model.sortOrder.first == o.order }, set: { _ in model.sortOrder = [o.order] }))
            }
        } label: {
            Label(current, systemImage: "arrow.up.arrow.down").labelStyle(.titleAndIcon)
        }
        .help("Sort messages")
        .accessibilityLabel("Sort: \(current)")
    }
}

struct StatusBar: View {
    @Environment(AppModel.self) var model

    var body: some View {
        // Narrow list: show only the count instead of truncating every item.
        ViewThatFits(in: .horizontal) {
            full
            Text(model.groupThreads ? "\(model.filtered.count) conversations" : "\(model.filtered.count) of \(model.messages.count)")
                .font(.caption).lineLimit(1)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .glassCapsule()
                .padding(8)
        }
    }

    var full: some View {
        HStack(spacing: 12) {
            Text(model.groupThreads ? "\(model.filtered.count) conversations" : "\(model.filtered.count) of \(model.messages.count) messages")
            if model.failedCount > 0 {
                Label("\(model.failedCount) unreadable", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help("\(model.failedCount) messages couldn't be read; their headers are damaged.")
            }
            if let p = model.bodyIndexProgress {
                ProgressView(value: p).frame(width: 80)
                Text("Preparing body search \(Int(p * 100))%")
            }
            if model.bodySearching && model.bodyIndexProgress == nil {
                ProgressView().controlSize(.small)
                Text("Searching bodies…")
            }
            if let e = model.exportProgress {
                ProgressView(value: Double(e.done), total: Double(max(e.total, 1))).frame(width: 80)
                Text("Exporting \(e.done) of \(e.total)")
                Button("Cancel") { model.cancelExport() }.controlSize(.small)
            }
            Text(model.info).foregroundStyle(.secondary)
        }
        .font(.caption)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .glassCapsule()
        .padding(8)
    }
}

struct Reader: View {
    @Environment(AppModel.self) var model
    @State private var shown: [ConversationItem]?   // last loaded page: kept while the next one parses, so the web view is reused
    @State private var slow = false                 // loading for over 150 ms: show a spinner

    /// The email or conversation to show, nil while it is still being parsed.
    var current: [ConversationItem]? {
        if !model.threadMessages.isEmpty { return model.conversation }
        guard let id = model.readingID, let m = model.meta(id), let msg = model.reading else { return nil }
        return [ConversationItem(meta: m, msg: msg)]
    }

    var body: some View {
        if model.selection.count == 1 {
            let current = current
            ZStack {
                if let items = current ?? shown { ConversationView(items: items).opacity(current == nil ? 0.4 : 1) }
                if current == nil && (slow || shown == nil) { ProgressView() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: current?.map(\.id)) { _, ids in if ids != nil { shown = current } }
            .onAppear { shown = current }
            .task(id: current == nil) {
                slow = false
                guard current == nil else { return }
                try? await Task.sleep(for: .milliseconds(150))
                if !Task.isCancelled { slow = true }
            }
        } else {
            ContentUnavailableView(model.selection.isEmpty ? "No Message Selected" : "\(model.selection.count) Messages Selected",
                                   systemImage: "envelope")
        }
    }
}
