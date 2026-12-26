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
            Setting(id: "language", title: "Language", also: ["Language", "Translation", "Italian", "Italiano", "English", "Lingua"]),
            Setting(id: "appleIntelligence", title: "Use Apple Intelligence", also: ["AI", "Summarise", "Ask", "Quick Find"]),
            Setting(id: "spotlight", title: "Show emails in Spotlight", also: ["Search", "Index"]),
            Setting(id: "updates", title: "Check for updates automatically", also: ["Update", "Upgrade", "Version", "GitHub"]),
        ]),
        SettingsPage(id: "appearance", title: "Appearance", symbol: "circle.lefthalf.filled", color: .blue, settings: [
            Setting(id: "lightDark", title: "Appearance", also: ["Light", "Dark", "System", "Theme"]),
            Setting(id: "theme", title: "Theme", also: ["Colour", "Color", "Accent", "Palette", "Paper", "Midnight", "Nord", "Solarized", "Forest", "Rose"]),
            Setting(id: "appIcon", title: "App icon", also: ["Dock", "Icon", "Color", "Colour"]),
            Setting(id: "textSize", title: "Text size", also: ["Font", "Bigger", "Smaller", "Zoom"]),
        ]),
        SettingsPage(id: "reading", title: "Reading", symbol: "envelope.open.fill", color: .cyan, settings: [
            Setting(id: "groupThreads", title: "Show messages or conversations", also: ["Threads", "Group", "Message List"]),
            Setting(id: "twoLineRows", title: "Message list rows", also: ["Compact", "Preview"]),
            Setting(id: "readerOnRight", title: "Reader position", also: ["Below", "Right", "Layout", "Split"]),
            Setting(id: "preferPlainText", title: "Show emails as", also: ["Plain text", "Formatted", "HTML"]),
            Setting(id: "darkSimpleEmails", title: "Dark background for simple emails", also: ["Dark Mode"]),
        ]),
        SettingsPage(id: "attachments", title: "Attachments", symbol: "paperclip", color: .orange, settings: [
            Setting(id: "gallery", title: "Show attachments gallery", also: ["Attachments", "Photos", "Documents", "Files"]),
            Setting(id: "imageText", title: "Find words in photos", also: ["OCR", "Recognize", "Text", "Images", "Pictures"]),
            Setting(id: "scanText", title: "Find words in scanned documents", also: ["OCR", "Recognize", "Text", "Scans", "Scanned", "PDF"]),
            Setting(id: "everyLanguage", title: "Read every language", also: ["OCR", "Alphabet", "Chinese", "Japanese", "Arabic", "Cyrillic", "Greek"]),
        ]),
        SettingsPage(id: "privacy", title: "Privacy", symbol: "hand.raised.fill", color: .indigo, settings: [
            Setting(id: "remoteImages", title: "Load remote images", also: ["Tracking", "Pictures", "Internet"]),
            Setting(id: "loadAvatars", title: "Load sender pictures", also: ["Gravatar", "BIMI", "Avatars", "Logos"]),
            Setting(id: "onlineCheck", title: "Check senders online", also: ["DKIM", "DMARC", "Signature", "Verified", "DNS"]),
        ]),
        SettingsPage(id: "storage", title: "Storage", symbol: "internaldrive.fill", color: .gray, settings: [
            Setting(id: "pictureCache", title: "Sender pictures", also: ["Cache", "Clear", "Storage"]),
            Setting(id: "indexes", title: "Mailbox indexes", also: ["Storage", "Disk", "Show in Finder", "Delete"]),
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
                    case "appearance": AppearanceSettings()
                    case "reading": ReadingSettings()
                    case "attachments": AttachmentsSettings()
                    case "privacy": PrivacySettings()
                    case "storage": StorageSettings()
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

/// A row title with its coloured symbol tile, as in System Settings.
struct SettingLabel: View {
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

    /// An option of the row above: no tile, its title lines up with the parent's title.
    init(option title: String.LocalizationValue) {
        (self.title, self.symbol, self.color) = (String(localized: title), "", .clear)
    }

    var body: some View {
        Label {
            Text(title)
            if let detail { Text(detail) }
        } icon: {
            if symbol.isEmpty { Color.clear.frame(width: 20, height: 20) } else {   // grid: ok System Settings tile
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
