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
