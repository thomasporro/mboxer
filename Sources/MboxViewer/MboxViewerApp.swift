import MboxCore
import AppKit
import CoreSpotlight
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    /// Finder "Open With", double-click on a .mbox, dropping on the Dock icon, or a `mboxviewer://` link from `mbox open`.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if url.scheme == "mboxviewer" { model.reveal(url) } else { model.open(urls.filter(\.isFileURL)) }
    }

    /// A Spotlight result (S-062): its identifier is the `mboxviewer://open` link of the email.
    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard userActivity.activityType == CSSearchableItemActionType,
              let id = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String, let url = URL(string: id) else { return false }
        model.reveal(url)
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) { model.reloadSavedSearches() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppAppearance.apply()   // snapshot mode sets its own light and dark later
        if Snapshot.dir == nil {   // once per launch, after the launch open has touched its index
            Task.detached(priority: .background) { try? await Task.sleep(for: .seconds(10)); IndexStore.prune() }
        }
        guard model.file == nil, !model.indexing else { return }  // already opened via Finder
        // `MboxViewer <file.mbox>` (or MBOXVIEWER_FIXTURE, which snapshots use: on macOS 27 a path argument leaves a
        // bundled app with no window) opens that file; otherwise reopen the last mailbox.
        let launchPath = ProcessInfo.processInfo.environment["MBOXVIEWER_FIXTURE"]
            ?? CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-") && FileManager.default.fileExists(atPath: $0) })
        if let launchPath {
            model.open(URL(fileURLWithPath: launchPath))
        } else {
            model.openLast()
        }
        if let dir = Snapshot.dir {
            // The launch path (any fixture: a .mbox file, an Apple Mail folder, a Thunderbird file without extension).
            Task { await Snapshot.run(model, dir: dir, fixture: launchPath.map { URL(fileURLWithPath: $0) }) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) { model.clearPreviews() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct MboxViewerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("MboxViewer", id: "main") {
            ContentView()
                .environment(delegate.model)
                .frame(minWidth: 900, minHeight: 600)
        }
        .defaultSize(width: 1300, height: 900)
        .commands { AppCommands(model: delegate.model) }
        WindowGroup("Original", id: "original", for: OriginalRef.self) { $ref in OriginalView(ref: ref) }
            .defaultSize(width: 820, height: 720)
        Settings { SettingsView() }
    }
}

struct SettingsView: View {
    @State private var tab = ProcessInfo.processInfo.environment["MBOXVIEWER_SETTINGS"] ?? "general"

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            ReadingSettings().tabItem { Label("Reading", systemImage: "envelope.open") }.tag("reading")
            PrivacySettings().tabItem { Label("Privacy", systemImage: "hand.raised") }.tag("privacy")
        }
        .frame(width: 520)
        .scenePadding(.minimum)
    }
}

private struct GeneralSettings: View {
    @AppStorage("groupThreads") private var groupThreads = false
    @AppStorage("twoLineRows") private var twoLineRows = false
    @AppStorage("readerOnRight") private var readerOnRight = false
    @AppStorage(AppAppearance.key) private var appearance = ""
    @AppStorage(TextSize.key) private var textStep = 0

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $appearance) {
                    Text("System").tag("")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)
                .onChange(of: appearance) { _, v in AppAppearance.apply(v) }
                LabeledContent("Text size") {
                    HStack(spacing: Space.sm) {
                        Image(systemName: "textformat.size.smaller").accessibilityHidden(true)
                        Slider(value: Binding(get: { Double(textStep) }, set: { textStep = Int($0.rounded()) }),
                               in: Double(TextSize.range.lowerBound)...Double(TextSize.range.upperBound), step: 1)
                            .accessibilityValue("\(Int(13 + textStep)) points")
                        Image(systemName: "textformat.size.larger").accessibilityHidden(true)
                    }
                    .frame(maxWidth: 240)
                }
            } footer: {
                Text("System follows the Light or Dark setting of your Mac. Text size applies to the whole window; View › Bigger (⌘+) and Smaller (⌘-) change it too.").settingsFooter()
            }
            Section {
                Picker("Show", selection: $groupThreads) {
                    Text("Messages").tag(false)
                    Text("Conversations").tag(true)
                }
                .pickerStyle(.segmented)
                Picker("Rows", selection: $twoLineRows) {
                    Text("Compact").tag(false)
                    Text("With Preview").tag(true)
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Message List")
            } footer: {
                Text(groupThreads ? "One row per conversation; selecting it shows every email in the thread."
                                  : "One row per email.")
                    .settingsFooter()
            }
            Section {
                Picker("Position", selection: $readerOnRight) {
                    Label("Below", systemImage: "rectangle.split.1x2").tag(false)
                    Label("Right", systemImage: "rectangle.split.2x1").tag(true)
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Reader")
            } footer: {
                Text("Drag the divider between the list and the reader to resize them.").settingsFooter()
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ReadingSettings: View {
    @AppStorage("preferPlainText") private var preferPlainText = false
    @AppStorage("darkSimpleEmails") private var darkSimpleEmails = true

    var body: some View {
        Form {
            Section {
                Picker("Show emails as", selection: $preferPlainText) {
                    Text("Formatted").tag(false)
                    Text("Plain text when available").tag(true)
                }
                .pickerStyle(.radioGroup)
            } footer: {
                Text("Plain text skips the sender's layout, colours and images.").settingsFooter()
            }
            Section {
                Toggle("Dark background for simple emails", isOn: $darkSimpleEmails)
            } footer: {
                Text("In Dark Mode, emails that are mostly text are shown light-on-dark. Designed newsletters keep their own colours.")
                    .settingsFooter()
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct PrivacySettings: View {
    @AppStorage("alwaysLoadRemoteImages") private var alwaysLoadRemoteImages = false
    @AppStorage("loadAvatars") private var loadAvatars = false
    @AppStorage(SpotlightIndexer.enabledKey) private var showInSpotlight = true
    @State private var indexSize: Int64 = 0
    @State private var pictureSize: Int64 = 0

    var body: some View {
        Form {
            Section {
                Toggle("Always load remote images", isOn: $alwaysLoadRemoteImages)
            } header: {
                Text("Internet")
            } footer: {
                Text("Senders can tell when you open their email. When off, use Load Remote Images on a single email instead.")
                    .settingsFooter()
            }
            Section {
                Toggle("Load sender pictures", isOn: $loadAvatars)
            } footer: {
                Text("Looks up senders on Gravatar (it receives a hash of each address) and company logos published via BIMI. Otherwise initials are shown.")
                    .settingsFooter()
            }
            Section {
                Toggle("Show emails in Spotlight", isOn: $showInSpotlight)
                    .onChange(of: showInSpotlight) { _, on in if !on { SpotlightIndexer.removeAll() } }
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
                    Text("Mailbox indexes")
                    Text(size(indexSize) + " · rebuilt automatically when needed")
                }
                LabeledContent {
                    Button("Clear") {
                        AvatarStore.shared.clearCache()
                        refresh()
                    }
                    .disabled(pictureSize == 0)
                } label: {
                    Text("Sender pictures")
                    Text(size(pictureSize))
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear(perform: refresh)
    }

    func size(_ n: Int64) -> String { n == 0 ? "Empty" : ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

    func refresh() {
        indexSize = Self.folderSize(IndexStore.directory)
        pictureSize = Self.folderSize(AvatarStore.shared.dir)
    }

    static func folderSize(_ url: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
        return (files?.allObjects as? [URL] ?? []).reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
}

/// The app's own Light or Dark look (Settings > General). NSApp.appearance, not preferredColorScheme,
/// so every window and the reader's web page (prefers-color-scheme) follow it, and "" goes back to the system.
enum AppAppearance {
    static let key = "appearance"

    static func apply(_ value: String? = UserDefaults.standard.string(forKey: key)) {
        NSApp.appearance = switch value {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil
        }
    }
}

private extension Text {
    func settingsFooter() -> some View {
        font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AppCommands: Commands {
    let model: AppModel
    @AppStorage("groupThreads") private var groupThreads = false
    @AppStorage("twoLineRows") private var twoLineRows = false
    @AppStorage("readerOnRight") private var readerOnRight = false
    @AppStorage("alwaysLoadRemoteImages") private var alwaysLoadRemoteImages = false

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open Mailbox…") { model.openPanel() }.keyboardShortcut("o")
            Menu("Open Recent") {
                ForEach(model.recentMailboxes, id: \.self) { url in
                    Button(url.deletingPathExtension().lastPathComponent) { model.open(url) }
                }
            }
            .disabled(model.recentMailboxes.isEmpty)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save Search…") { model.savedSearchSheet = .save }
                .keyboardShortcut("s")
                .disabled(!model.canSaveSearch)
        }
        CommandGroup(replacing: .importExport) {
            Button(model.shownItems.count > 1 ? "Export Conversation as PDF…" : "Export as PDF…") {
                model.exportShown(conversation: true, pdf: true)
            }
            .keyboardShortcut("e", modifiers: [.command, .option])
            .disabled(model.shownItems.isEmpty || model.exportProgress != nil)
            Button("Export as Email Files (.eml)…") { model.exportSelected() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(model.selection.isEmpty || model.exportProgress != nil)
            Menu("Export List") {
                Button("Mailbox (.mbox)…") { model.exportMailbox(wholeList: true) }
                Button("Spreadsheet (.csv)…") { model.exportSpreadsheet(wholeList: true) }
            }
            .disabled(model.filtered.isEmpty || model.exportProgress != nil)
            Button("Save Attachments…") { model.saveAll(model.shownMessages.flatMap(\.allAttachments)) }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(model.shownMessages.allSatisfy { $0.attachments.isEmpty })
        }
        CommandGroup(replacing: .printItem) {
            Button("Print…") { ReaderWeb.print() }.keyboardShortcut("p").disabled(model.selection.count != 1)
        }
        CommandGroup(after: .textEditing) {
            Button("Search") { model.searchFocusRequest += 1 }
                .keyboardShortcut("f")
                .disabled(model.file == nil)
            Button("Find in Message…") { model.showFind = true }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(model.selection.count != 1)
            Button("Find Next") { ReaderWeb.find(model.findText) }.keyboardShortcut("g")
                .disabled(model.findText.isEmpty || model.selection.count != 1)
            Button("Find Previous") { ReaderWeb.find(model.findText, backwards: true) }.keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(model.findText.isEmpty || model.selection.count != 1)
        }
        CommandGroup(before: .sidebar) {
            Button("Actual Size") { TextSize.change(by: 0) }.keyboardShortcut("0")
            Button("Bigger") { TextSize.change(by: 1) }.keyboardShortcut("+")
            Button("Smaller") { TextSize.change(by: -1) }.keyboardShortcut("-")
            Divider()
            Toggle("Show Conversations", isOn: $groupThreads).keyboardShortcut("t", modifiers: [.command, .option])
            Toggle("Show Message Preview", isOn: $twoLineRows).keyboardShortcut("p", modifiers: [.command, .option])
            Picker("Reader", selection: $readerOnRight) {
                Text("Reader Below").tag(false)
                Text("Reader on Right").tag(true)
            }
            Divider()
        }
        CommandMenu("Message") {
            Button("Next Message") { model.step(1) }.keyboardShortcut(.downArrow, modifiers: [.command, .option])
            Button("Previous Message") { model.step(-1) }.keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Divider()
            Button("Quick Look") { model.quickLook() }
                .keyboardShortcut("y")
                .disabled(model.selection.count != 1)
            Button("Show Original") { model.showOriginal() }
                .keyboardShortcut("u", modifiers: [.command, .option])
                .disabled(model.selection.count != 1)
            Button("Load Remote Images") { model.remoteImagesID = model.newestShownID }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(!model.canLoadRemoteImages(always: alwaysLoadRemoteImages))
        }
    }
}
