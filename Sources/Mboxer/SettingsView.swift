import MboxCore
import SwiftUI

/// Which Settings tab to show and which row to point at; set before `openSettings()` (S-084: the reader's
/// "Remote images blocked" badge opens Privacy with Load remote images highlighted).
@MainActor @Observable
final class SettingsRequest {
    static let shared = SettingsRequest()
    var tab = ProcessInfo.processInfo.environment["MBOXER_SETTINGS"] ?? "general"
    var highlight: String? = ProcessInfo.processInfo.environment["MBOXER_SETTINGS_HIGHLIGHT"]

    func show(_ tab: String, highlight: String? = nil) {
        self.tab = tab
        self.highlight = highlight
    }
}

/// One page of the Settings sidebar and the settings on it. Each setting's `id` is the key its row passes to
/// `.settingHighlight`, so a search result can open the page and ring that row.
private struct SettingsPage: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let color: Color
    let settings: [Setting]

    init(id: String, title: String.LocalizationValue, symbol: String, color: Color, settings: [Setting]) {
        (self.id, self.title, self.symbol, self.color, self.settings) = (id, String(localized: title), symbol, color, settings)
    }

    struct Setting: Identifiable {
        let id: String
        let title: String
        var also: [String] = []   // other words people search for

        init(id: String, title: String.LocalizationValue, also: [String] = []) {
            (self.id, self.title, self.also) = (id, String(localized: title), also)
        }

        init(id: String, verbatim title: String, also: [String]) { (self.id, self.title, self.also) = (id, title, also) }

        func matches(_ query: String) -> Bool { ([title] + also).contains { $0.localizedCaseInsensitiveContains(query) } }
    }

    static let all = [
        SettingsPage(id: "general", title: "General", symbol: "gearshape.fill", color: .gray, settings: [
            Setting(id: "appearance", title: "Appearance", also: ["Light", "Dark", "System", "Theme"]),
            Setting(id: "theme", title: "Theme", also: ["Colour", "Color", "Accent", "Palette", "Paper", "Midnight", "Nord", "Solarized", "Forest", "Rose"]),
            Setting(id: "appIcon", title: "App icon", also: ["Dock", "Icon", "Color", "Colour"]),
            Setting(id: "textSize", title: "Text size", also: ["Font", "Bigger", "Smaller", "Zoom"]),
            Setting(id: "groupThreads", title: "Show messages or conversations", also: ["Threads", "Group"]),
            Setting(id: "twoLineRows", title: "Message list rows", also: ["Compact", "Preview"]),
            Setting(id: "readerOnRight", title: "Reader position", also: ["Below", "Right", "Layout", "Split"]),
            Setting(id: "language", title: "Language", also: ["Language", "Translation", "Italian", "Italiano", "English", "Lingua"]),
            Setting(id: "appleIntelligence", title: "Use Apple Intelligence", also: ["AI", "Summarise", "Ask", "Quick Find"]),
        ]),
        SettingsPage(id: "reading", title: "Reading", symbol: "envelope.open.fill", color: .blue, settings: [
            Setting(id: "preferPlainText", title: "Show emails as", also: ["Plain text", "Formatted", "HTML"]),
            Setting(id: "darkSimpleEmails", title: "Dark background for simple emails", also: ["Dark Mode"]),
        ]),
        SettingsPage(id: "privacy", title: "Privacy", symbol: "hand.raised.fill", color: .indigo, settings: [
            Setting(id: "remoteImages", title: "Load remote images", also: ["Tracking", "Pictures"]),
            Setting(id: "loadAvatars", title: "Load sender pictures", also: ["Gravatar", "BIMI", "Avatars", "Logos"]),
            Setting(id: "onlineCheck", title: "Check senders online", also: ["DKIM", "DMARC", "Signature", "Verified", "DNS"]),
            Setting(id: "gallery", title: "Show attachments gallery", also: ["Attachments", "Photos", "Documents", "Files"]),
            Setting(id: "imageText", title: "Find words in photos and scans", also: ["OCR", "Recognize", "Text", "Images", "Scanned", "PDF"]),
            Setting(id: "spotlight", title: "Show emails in Spotlight", also: ["Search", "Index"]),
            Setting(id: "indexes", title: "Mailbox indexes", also: ["Storage", "Disk", "Show in Finder"]),
            Setting(id: "pictureCache", title: "Sender pictures", also: ["Cache", "Clear", "Storage"]),
        ]),
        SettingsPage(id: "shortcuts", title: "Shortcuts", symbol: "keyboard.fill", color: .teal, settings:   // S-135
            Shortcuts.all.map { Setting(id: "shortcut.\($0.id)", verbatim: $0.title, also: [$0.menu, "Shortcut", "Keyboard", "Keys"]) }),
        SettingsPage(id: "about", title: "About", symbol: "info", color: .gray, settings: [
            Setting(id: "version", title: "Version", also: ["Info", "Mboxer"]),
            Setting(id: "build", title: "Build", also: ["Commit", "Date"]),
            Setting(id: "creator", title: "Made by", also: ["Creator", "Author", "Copyright", "Thomas Porro", "GitHub"]),
            Setting(id: "repo", title: "Source code", also: ["GitHub", "Repository", "Stars", "Open source"]),
            Setting(id: "formats", title: "Reads", also: ["Formats", "mbox", "Gmail", "Takeout", "Apple Mail", "Thunderbird"]),
        ]),
    ]

    /// The settings a search shows: all of them when it names the page, else those that match.
    func results(_ query: String) -> [Setting] {
        title.localizedCaseInsensitiveContains(query) ? settings : settings.filter { $0.matches(query) }
    }
}

/// Settings laid out like System Settings: a sidebar of pages, each a grouped form. Searching lists the matching
/// settings under their pages; choosing one opens its page and rings its row.
struct SettingsView: View {
    @State private var request = SettingsRequest.shared
    @State private var query = ProcessInfo.processInfo.environment["MBOXER_SETTINGS_SEARCH"] ?? ""

    var body: some View {
        let page = SettingsPage.all.first { $0.id == request.tab } ?? SettingsPage.all[0]
        let found = SettingsPage.all.map { ($0, $0.results(query)) }.filter { !$0.1.isEmpty }
        NavigationSplitView {
            List(selection: Binding(get: { query.isEmpty ? request.tab : request.highlight }, set: { open($0) })) {
                if query.isEmpty {
                    ForEach(SettingsPage.all) { SettingLabel(verbatim: $0.title, $0.symbol, $0.color).tag($0.id) }
                } else {
                    ForEach(found, id: \.0.id) { p, settings in
                        Section(p.title) {
                            ForEach(settings) { Text($0.title).help($0.title).tag($0.id) }
                        }
                    }
                }
            }
            .overlay { if !query.isEmpty && found.isEmpty { ContentUnavailableView.search(text: query) } }
            .searchable(text: $query, placement: .sidebar)
            .onSubmit(of: .search) { open(found.first?.1.first?.id) }
            .frame(minWidth: 240)   // grid: ok the Settings window ignores navigationSplitViewColumnWidth
            .navigationSplitViewColumnWidth(240)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            ScrollViewReader { proxy in
                Group {
                    switch page.id {
                    case "reading": ReadingSettings()
                    case "privacy": PrivacySettings()
                    case "shortcuts": ShortcutsSettings()
                    case "about": AboutSettings()
                    default: GeneralSettings()
                    }
                }
                .task(id: request.highlight) {   // a highlighted setting below the fold scrolls into view
                    guard let h = request.highlight else { return }
                    try? await Task.sleep(for: .milliseconds(100))   // after the page lays out
                    withAnimation(Motion.ui) { proxy.scrollTo(h, anchor: .center) }
                }
            }
            .navigationTitle(page.title)
        }
        .frame(width: 880, height: 560)   // grid: ok fixed like System Settings; the detail scrolls
        .background(NoInitialFocus())   // AppKit would focus the search field: a ring and a cursor at open
        .environment(request)
    }

    /// A page id opens that page; a setting id opens its page and rings the setting.
    func open(_ id: String?) {
        guard let id else { return }
        if let page = SettingsPage.all.first(where: { $0.settings.contains { $0.id == id } }) {
            request.show(page.id, highlight: id)
        } else {
            request.show(id)
        }
    }
}

private struct GeneralSettings: View {
    @AppStorage("groupThreads") private var groupThreads = false
    @AppStorage("twoLineRows") private var twoLineRows = false
    @AppStorage("readerOnRight") private var readerOnRight = false
    @AppStorage(AppAppearance.key) private var appearance = ""
    @AppStorage(AppIcon.key) private var appIcon = AppIcon.standard
    @Bindable private var theme = ThemeStore.shared
    @State private var language = AppLanguage.chosen
    @State private var launchLanguage = AppLanguage.chosen
    @AppStorage(TextSize.key) private var textStep = 0
    @AppStorage(Summarise.key) private var useAI = true

    var body: some View {
        Form {
            Section {
                HStack(spacing: Space.lg) {
                    Spacer(minLength: 0)
                    AppearanceTile(name: "System", value: "", selection: $appearance)
                    AppearanceTile(name: "Light", value: "light", selection: $appearance)
                    AppearanceTile(name: "Dark", value: "dark", selection: $appearance)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, Space.xs)
                .onChange(of: appearance) { _, v in AppAppearance.apply(v) }
                .settingHighlight("appearance")
                VStack(alignment: .leading, spacing: Space.md) {
                    SettingLabel("Theme", "paintpalette.fill", .orange)
                    HStack(spacing: Space.sm) {
                        Spacer(minLength: 0)
                        ForEach(Theme.all) { ThemeTile(theme: $0, selection: $theme.themeID) }
                        Spacer(minLength: 0)
                    }
                }
                .padding(.vertical, Space.xs)
                .settingHighlight("theme")
                VStack(alignment: .leading, spacing: Space.md) {   // the tiles get the row's full width
                    SettingLabel("App icon", "app.badge", .purple)
                    HStack(spacing: Space.md) {
                        Spacer(minLength: 0)
                        ForEach(AppIcon.all, id: \.id) { AppIconTile(id: $0.id, name: $0.name, selection: $appIcon) }
                        Spacer(minLength: 0)
                    }
                }
                .padding(.vertical, Space.xs)
                .onChange(of: appIcon) { _, v in AppIcon.apply(v) }
                .settingHighlight("appIcon")
                LabeledContent {
                    HStack(spacing: Space.sm) {
                        Image(systemName: "textformat.size.smaller").foregroundStyle(.secondary).accessibilityHidden(true)
                        Slider(value: Binding(get: { Double(textStep) }, set: { textStep = Int($0.rounded()) }),
                               in: Double(TextSize.range.lowerBound)...Double(TextSize.range.upperBound), step: 1)
                            .accessibilityValue("\(Int(13 + textStep)) points")
                        Image(systemName: "textformat.size.larger").foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                    .frame(maxWidth: 220)
                } label: {
                    SettingLabel("Text size", "textformat.size", .blue)
                }
                .settingHighlight("textSize")
            } header: {
                Text("Appearance")
            } footer: {
                Text("A theme colours the window and the accent, in light and dark. The app icon colour shows in the Dock and in Finder. Text size applies to the whole window. View › Bigger (⌘+) and Smaller (⌘-) change it too.").settingsFooter()
            }
            Section {
                Picker(selection: $groupThreads) {
                    Text("Messages").tag(false)
                    Text("Conversations").tag(true)
                } label: { SettingLabel("Show", "bubble.left.and.bubble.right", .green) }
                .settingHighlight("groupThreads")
                Picker(selection: $twoLineRows) {
                    Text("Compact").tag(false)
                    Text("With Preview").tag(true)
                } label: { SettingLabel("Rows", "list.bullet.rectangle", .orange) }
                .settingHighlight("twoLineRows")
                Picker(selection: $readerOnRight) {
                    Label("Below the List", systemImage: "rectangle.split.1x2").tag(false)
                    Label("Right of the List", systemImage: "rectangle.split.2x1").tag(true)
                } label: { SettingLabel("Reader", "rectangle.split.2x1", .indigo) }
                .settingHighlight("readerOnRight")
            } header: {
                Text("Message List")
            } footer: {
                Text(groupThreads ? "One row per conversation; selecting it shows every email in the thread."
                                  : "One row per email. Drag the divider between the list and the reader to resize them.")
                    .settingsFooter()
            }
            if Summarise.device != nil {   // absent where the Mac can't run it
                Section {
                    Toggle(isOn: $useAI) { SettingLabel("Use Apple Intelligence", "apple.intelligence", .purple) }
                        .settingHighlight("appleIntelligence")
                } header: {
                    Text("Apple Intelligence")
                } footer: {
                    Text("Adds Summarise and Ask to conversations, and answers questions in Quick Find (⌘K). It runs on this Mac; your mail never leaves it.")
                        .settingsFooter()
                }
            }
            Section {
                Picker(selection: $language) {
                    Text("System (\(AppLanguage.name(AppLanguage.system)))").tag("")
                    ForEach(AppLanguage.available, id: \.self) { Text(verbatim: AppLanguage.name($0)).tag($0) }
                } label: { SettingLabel("Language", "globe", .blue) }
                .onChange(of: language) { _, v in AppLanguage.chosen = v }
                .settingHighlight("language")
            } footer: {
                Text(language == launchLanguage ? "Missing a language? CONTRIBUTING.md on GitHub says how to add one."
                                                : "Mboxer uses the new language the next time it opens.")
                    .settingsFooter()
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
    }
}

private struct ReadingSettings: View {
    @AppStorage("preferPlainText") private var preferPlainText = false
    @AppStorage("darkSimpleEmails") private var darkSimpleEmails = true

    var body: some View {
        Form {
            Section {
                Picker(selection: $preferPlainText) {
                    Text("Formatted").tag(false)
                    Text("Plain Text When Available").tag(true)
                } label: { SettingLabel("Show emails as", "doc.richtext", .blue) }
                .settingHighlight("preferPlainText")
                Toggle(isOn: $darkSimpleEmails) { SettingLabel("Dark background for simple emails", "moon.fill", .indigo) }
                    .settingHighlight("darkSimpleEmails")
            } footer: {
                Text("Plain text skips the sender's layout, colours and images. In Dark Mode, emails that are mostly text are shown light-on-dark; designed newsletters keep their own colours.")
                    .settingsFooter()
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
    }
}

private struct PrivacySettings: View {
    @AppStorage("alwaysLoadRemoteImages") private var alwaysLoadRemoteImages = false
    @AppStorage("loadAvatars") private var loadAvatars = false
    @AppStorage(OnlineCheck.key) private var checkOnline = false
    @AppStorage(SpotlightIndexer.enabledKey) private var showInSpotlight = true
    @AppStorage(AppModel.imageTextKey) private var imageText = true
    @AppStorage(AppModel.galleryKey) private var gallery = false
    @State private var indexSize: Int64 = 0
    @State private var stored: [IndexStore.Stored] = []
    @State private var pictureSize: Int64 = 0

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $alwaysLoadRemoteImages) { SettingLabel("Load remote images", "photo.badge.arrow.down", .blue) }
                    .settingHighlight("remoteImages")
                Toggle(isOn: $loadAvatars) { SettingLabel("Load sender pictures", "person.crop.circle", .teal) }
                    .settingHighlight("loadAvatars")
                Toggle(isOn: $checkOnline) { SettingLabel("Check senders online", "checkmark.seal", .green) }
                    .settingHighlight("onlineCheck")
            } header: {
                Text("Internet")
            } footer: {
                Text("Senders can tell when you open their email. When off, emails show “Remote images blocked” with Load Once. Sender pictures come from Gravatar (it receives a hash of each address) and BIMI logos. Checking senders online looks up each sender’s signing key and DMARC policy in DNS, so their domain can see the lookup.")
                    .settingsFooter()
            }
            Section {
                Toggle(isOn: $gallery) { SettingLabel("Show attachments gallery", "photo.on.rectangle.angled", .blue) }
                    .onChange(of: gallery) { _, on in Workspace.shared.models.forEach { $0.galleryChanged(on) } }
                    .settingHighlight("gallery")
                Toggle(isOn: $imageText) { SettingLabel("Find words in photos and scans", "text.viewfinder", .orange) }
                    .disabled(!gallery)
                    .onChange(of: imageText) { _, on in
                        guard !on else { return Workspace.shared.models.forEach { $0.startImageText() } }
                        Workspace.shared.models.forEach { $0.stopImageText() }
                        IndexStore.deleteImageText()
                        refresh()
                    }
                    .settingHighlight("imageText")
            } header: {
                Text("Attachments")
            } footer: {
                Text(!gallery
                     ? "The Attachments page lists every photo and document once per mailbox, then keeps the list on this Mac. Words in photos and scans need it."
                     : imageText
                     ? "Text in photos and scanned PDFs is read on this Mac, using half its cores and pausing in Low Power Mode, so searches find receipts and scans."
                     : "Turning this on reads photos and scans in the background, then keeps their text on this Mac.")
                    .settingsFooter()
            }
            Section {
                Toggle(isOn: $showInSpotlight) { SettingLabel("Show emails in Spotlight", "magnifyingglass", .gray) }
                    .onChange(of: showInSpotlight) { _, on in if !on { SpotlightIndexer.removeAll() } }
                    .settingHighlight("spotlight")
            } footer: {
                Text(showInSpotlight
                     ? "Subjects, senders and dates of the mailboxes you open can be found with Spotlight on this Mac. Message text is not added."
                     : "Turning this on adds each mailbox to Spotlight the next time you open it.")
                    .settingsFooter()
            }
            Section("Stored on This Mac") {
                LabeledContent {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([IndexStore.directory]) }
                } label: {
                    SettingLabel("Mailbox indexes", "internaldrive", .gray, detail: String(localized: "\(size(indexSize)) · rebuilt when needed"))
                }
                .settingHighlight("indexes")
                ForEach(stored) { s in   // one row per mailbox, so space can be freed one at a time (S-130)
                    let name = Self.mailboxName(s.path), bytes = size(s.bytes)
                    LabeledContent {
                        Button("Delete…") {
                            Workspace.shared.deleteIndex(path: s.path, name: name, size: bytes)
                            refresh()
                        }
                        .help("Delete this mailbox’s index; opening the mailbox again rebuilds it")
                    } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(name).lineLimit(1)
                            Text(FileManager.default.fileExists(atPath: s.path) ? "\(bytes) · \(Self.folder(s.path))" : "\(bytes) · mailbox moved or deleted")
                                .scaledFont(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        .padding(.leading, 30)   // grid: ok lines up with the labels above, past the 20 pt icon tile and its gap
                        .help(s.path)
                    }
                }
                LabeledContent {
                    Button("Clear") {
                        AvatarStore.shared.clearCache()
                        refresh()
                    }
                    .disabled(pictureSize == 0)
                } label: {
                    SettingLabel("Sender pictures", "photo.stack", .gray, detail: size(pictureSize))
                }
                .settingHighlight("pictureCache")
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .onAppear(perform: refresh)
    }

    func size(_ n: Int64) -> String { n == 0 ? String(localized: "Empty") : ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

    func refresh() {
        indexSize = Self.folderSize(IndexStore.directory)
        stored = IndexStore.stored()
        pictureSize = Self.folderSize(AvatarStore.shared.dir)
    }

    /// "Inbox" for Apple Mail's ".../Inbox.mbox/mbox", else the file name without its extension.
    static func mailboxName(_ path: String) -> String {
        let u = URL(fileURLWithPath: path)
        let file = u.lastPathComponent == "mbox" ? u.deletingLastPathComponent() : u
        return file.deletingPathExtension().lastPathComponent
    }

    /// The folder holding the mailbox, with ~ for the home folder.
    static func folder(_ path: String) -> String {
        (URL(fileURLWithPath: path).deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    static func folderSize(_ url: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
        return (files?.allObjects as? [URL] ?? []).reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
}

/// The app's icon, name and version, as in System Settings › General › About.
private struct AboutSettings: View {
    let info = Bundle.main.infoDictionary ?? [:]
    static let author = URL(string: "https://github.com/thomasporro")!
    static let repo = URL(string: "https://github.com/thomasporro/mbox-viewer")!
    @State private var stars: Int?

    /// The repo's star count from GitHub's public API; nil while the repo is private or offline.
    static func fetchStars() async -> Int? {
        guard let api = URL(string: "https://api.github.com/repos/thomasporro/mbox-viewer"),
              let (data, response) = try? await URLSession.shared.data(from: api),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["stargazers_count"] as? Int
    }

    /// "2026-12-08 · 596a789" from build.sh; a development build has neither.
    var build: String {
        let parts = [info["MBVBuildDate"], info["MBVCommit"]].compactMap { $0 as? String }
        return parts.isEmpty ? String(localized: "Development build") : parts.joined(separator: " · ")
    }

    /// "Version 1.1 (2)", or without the build when the bundle has none.
    var version: String {
        let short = info["CFBundleShortVersionString"] as? String ?? "–"
        return (info["CFBundleVersion"] as? String).map { String(localized: "Version \(short) (\($0))") } ?? String(localized: "Version \(short)")
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: Space.sm) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 96, height: 96)   // grid: ok app icon
                        .accessibilityHidden(true)
                    Text("Mboxer").font(.title2.bold())
                    Text(version).font(.callout).foregroundStyle(.secondary)
                    if let c = info["NSHumanReadableCopyright"] as? String {
                        Text(c).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Space.md)
                .settingHighlight("version")
            }
            Section {
                // build.sh stamps the date and commit; a development build has neither
                LabeledContent("Build", value: build)
                    .settingHighlight("build")
                LabeledContent("Made by") { Link("Thomas Porro", destination: Self.author).help(Self.author.absoluteString) }
                    .settingHighlight("creator")
                LabeledContent("Source code") {
                    HStack(spacing: Space.sm) {
                        if let stars {
                            Label("\(stars)", systemImage: "star.fill").imageScale(.small)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel(String(inflecting: "^[\(stars) star](inflect: true) on GitHub"))
                        }
                        Link("GitHub", destination: Self.repo).help(Self.repo.absoluteString)
                    }
                }
                .settingHighlight("repo")
                LabeledContent("Runs on", value: "macOS 14 or later · Apple Intelligence features on macOS 26")
                LabeledContent("Reads", value: "mbox, Gmail Takeout, Apple Mail, Thunderbird")
                    .settingHighlight("formats")
            } footer: {
                Text("Mboxer only reads your mailboxes; it never changes or moves them. This page asks GitHub for the star count.").settingsFooter()
            }
        }
        .formStyle(.grouped)
        .textSelection(.enabled)
        .task { stars = Snapshot.dir != nil ? 128 : await Self.fetchStars() }   // snapshots stay offline
    }
}

/// A row title with its coloured symbol tile, as in System Settings.
private struct SettingLabel: View {
    let title: String
    let symbol: String
    let color: Color
    var detail: String?

    init(_ title: String.LocalizationValue, _ symbol: String, _ color: Color, detail: String? = nil) {
        (self.title, self.symbol, self.color, self.detail) = (String(localized: title), symbol, color, detail)
    }

    init(verbatim title: String, _ symbol: String, _ color: Color) {
        (self.title, self.symbol, self.color) = (title, symbol, color)
    }

    var body: some View {
        Label {
            Text(title)
            if let detail { Text(detail) }
        } icon: {
            // Resizable at a fixed size: a sidebar List scales symbol fonts up until they fill the tile.
            Image(systemName: symbol)
                .resizable()
                .scaledToFit()
                .frame(width: 12, height: 12)   // grid: ok System Settings tile glyph
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)   // grid: ok System Settings tile
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 5, style: .continuous))   // grid: ok System Settings icon radius
                .accessibilityHidden(true)
        }
    }
}

/// System, Light or Dark as a small picture of a window, as in System Settings › Appearance.
private struct AppearanceTile: View {
    let name: LocalizedStringKey
    let value: String
    @Binding var selection: String

    var body: some View {
        let on = selection == value
        Button { selection = value } label: {
            VStack(spacing: Space.xs) {
                preview
                    .frame(width: 68, height: 46)   // grid: ok appearance thumbnail
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))   // grid: ok thumbnail radius, as System Settings
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)   // grid: ok thumbnail radius, as System Settings
                        .strokeBorder(on ? Palette.accent : Color.secondary.opacity(0.3), lineWidth: on ? 3 : 1))   // grid: ok selection ring
                Text(name).font(.callout).foregroundStyle(on ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder var preview: some View {
        switch value {
        case "light": window(light: true)
        case "dark": window(light: false)
        default: HStack(spacing: 0) { window(light: true); window(light: false) }
        }
    }

    func window(light: Bool) -> some View { ThemeWindow(theme: ThemeStore.shared.theme, light: light) }
}

/// A small picture of the window in a theme: backdrop, a pane card, an accent bar.
private struct ThemeWindow: View {
    let theme: Theme
    let light: Bool

    var body: some View {
        let s = theme.surfaces
        ZStack(alignment: .topLeading) {
            s.map { Color(hex: light ? $0.backdrop.light : $0.backdrop.dark) } ?? (light ? Color(white: 0.93) : Color(white: 0.17))
            RoundedRectangle(cornerRadius: 3)   // grid: ok thumbnail detail
                .fill(s.map { Color(hex: light ? $0.pane.light : $0.pane.dark) } ?? (light ? Color.white : Color(white: 0.28)))
                .padding(.top, Space.sm).padding(.leading, Space.sm)
            RoundedRectangle(cornerRadius: 2).fill(theme.accent.map { Color(hex: $0) } ?? .accentColor)
                .frame(width: 18, height: 4)   // grid: ok thumbnail detail
                .padding(.top, Space.md).padding(.leading, Space.md)
        }
    }
}

/// One theme: its window in light and dark, ringed when chosen.
private struct ThemeTile: View {
    let theme: Theme
    @Binding var selection: String

    var body: some View {
        let on = selection == theme.id
        Button { selection = theme.id } label: {
            VStack(spacing: Space.xs) {
                HStack(spacing: 0) { ThemeWindow(theme: theme, light: true); ThemeWindow(theme: theme, light: false) }
                    .frame(width: 52, height: 36)   // grid: ok theme thumbnail
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(on ? Palette.accent : Color.secondary.opacity(0.3), lineWidth: on ? 3 : 1))   // grid: ok selection ring
                Text(theme.name).font(.caption).foregroundStyle(on ? .primary : .secondary).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// One Dock icon colour: its picture, ringed when chosen.
private struct AppIconTile: View {
    let id: String
    let name: String
    @Binding var selection: String

    var body: some View {
        let on = selection == id
        Button { selection = id } label: {
            Group {
                // Scaled past the picture's transparent Dock margin (412 of 512 px), so the icon fills its 48 pt box.
                if let image = AppIcon.image(id) { Image(nsImage: image).resizable().scaleEffect(512 / 412) } else { Color.clear }
            }
            .frame(width: 48, height: 48)   // grid: ok icon thumbnail
            .padding(Space.xs)
            // Concentric with the icon's corner (about 11 pt at 48 pt) plus the 4 pt gap.
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(on ? Palette.accent : Color.clear, lineWidth: 2))   // grid: ok selection ring
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Draws an accent ring around the row Settings was opened for, for two seconds.
private struct SettingHighlight: ViewModifier {
    let key: String
    @Environment(SettingsRequest.self) private var request
    @State private var pulse = false

    func body(content: Content) -> some View {
        // Out to just inside the grouped Form row's edges (its content sits 10 pt in): the whole row is ringed, and
        // the ring stays clear of the section card, which clips anything past the row.
        content
            .padding(Space.sm)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Palette.accent.opacity(request.highlight == key ? 0.15 : 0)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Palette.accent, lineWidth: 2)   // grid: ok focus ring
                .opacity(request.highlight == key ? (pulse ? 1 : 0.35) : 0))
            .padding(-Space.sm)
            .id(key)   // SettingsView scrolls to it
            .animation(Motion.ui, value: request.highlight)
            .task(id: request.highlight) {
                guard request.highlight == key else { return }
                for _ in 0 ..< 3 {
                    withAnimation(Motion.ui) { pulse.toggle() }
                    try? await Task.sleep(for: .milliseconds(350))
                }
                pulse = true
                guard Snapshot.dir == nil else { return }   // snapshots keep the ring to show it
                try? await Task.sleep(for: .seconds(2))
                if request.highlight == key { request.highlight = nil }
            }
    }
}

extension View {
    func settingHighlight(_ key: String) -> some View { modifier(SettingHighlight(key: key)) }
}

extension Text {
    func settingsFooter() -> some View {
        font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Clears the first responder AppKit picks when the window shows, and again each time it reopens (Settings keeps
/// its views when closed), so the window opens with nothing focused.
private struct NoInitialFocus: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ probe: Probe, context: Context) {}

    final class Probe: NSView {
        private var reopened = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            NotificationCenter.default.removeObserver(self)
            clear(window)
            NotificationCenter.default.addObserver(self, selector: #selector(willClose),
                                                   name: NSWindow.willCloseNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(didBecomeKey),
                                                   name: NSWindow.didBecomeKeyNotification, object: window)
        }

        @objc private func willClose(_ note: Notification) { reopened = true }

        @objc private func didBecomeKey(_ note: Notification) {
            guard reopened, let window else { return }
            reopened = false
            clear(window)
        }

        private func clear(_ window: NSWindow) { DispatchQueue.main.async { window.makeFirstResponder(nil) } }
    }
}
