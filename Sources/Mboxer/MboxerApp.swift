import MboxCore
import AppKit
import CoreSpotlight
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let workspace: Workspace = { Rename.migrate(); return .shared }()   // before anything reads settings or indexes
    var model: AppModel { workspace.current }

    /// Finder "Open With", double-click on a .mbox, dropping on the Dock icon, or a `mboxer://` link from `mbox open`.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if url.scheme == "mboxer" { model.reveal(url) } else { workspace.open(urls.filter(\.isFileURL)) }
    }

    /// A Spotlight result (S-062): its identifier is the `mboxer://open` link of the email.
    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard userActivity.activityType == CSSearchableItemActionType,
              let id = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String, let url = URL(string: id) else { return false }
        model.reveal(url)
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.reloadSavedSearches()
        SpotlightIndexer.removeDeleted()   // `mbox indexes rm` may have run meanwhile
    }

    func applicationWillFinishLaunching(_ notification: Notification) { AppIcon.apply() }   // before the Dock tile shows

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { try? await Task.sleep(for: .seconds(2)); Updates.shared.start() }   // after the window is up
        AppAppearance.apply()   // snapshot mode sets its own light and dark later
        if Snapshot.dir == nil {   // once per launch, after the launch open has touched its index
            Task.detached(priority: .background) {
                try? await Task.sleep(for: .seconds(10))
                IndexStore.prune()
                await SpotlightIndexer.removeDeleted()
            }
        }
        guard model.file == nil, !model.indexing else { return }  // already opened via Finder
        // `Mboxer <file.mbox>` (or MBOXER_FIXTURE, which snapshots use: on macOS 27 a path argument leaves a
        // bundled app with no window) opens that file; otherwise reopen the last mailbox.
        let launchPath = ProcessInfo.processInfo.environment["MBOXER_FIXTURE"]
            ?? CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-") && FileManager.default.fileExists(atPath: $0) })
        if let launchPath, PerfProbe.mode != nil {   // after launch settles, so launch work isn't counted as opening
            Task { try? await Task.sleep(for: .seconds(2)); model.open(URL(fileURLWithPath: launchPath)) }
        } else if let launchPath {
            model.open(URL(fileURLWithPath: launchPath))
        } else {
            workspace.restore()
        }
        if let dir = Snapshot.dir {
            // The launch path (any fixture: a .mbox file, an Apple Mail folder, a Thunderbird file without extension).
            Task { await Snapshot.run(model, dir: dir, fixture: launchPath.map { URL(fileURLWithPath: $0) }) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if Snapshot.dir == nil { workspace.save() }   // snapshots never touch the user's open mailboxes
        for m in workspace.models { m.clearPreviews() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct MboxerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() { TestRun.prepare() }

    var body: some Scene {
        Window("Mboxer", id: "main") {
            WorkspaceRoot()
                .frame(minWidth: 900, minHeight: 600)
                .themed()
        }
        .defaultSize(width: 1300, height: 900)
        .commands { AppCommands(workspace: delegate.workspace) }
        Window(WelcomeView.title, id: WelcomeView.id) { WelcomeView().environment(Workspace.shared).themed() }
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentSize)
            .commandsRemoved()
        WindowGroup("Original", id: "original", for: OriginalRef.self) { $ref in OriginalView(ref: ref).themed() }
            .defaultSize(width: 820, height: 720)
        Settings { SettingsView().themed() }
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


/// The window's content for the mailbox shown; the reader and list start fresh for each mailbox (message ids repeat).
private struct WorkspaceRoot: View {
    @State private var workspace = Workspace.shared
    var body: some View {
        ContentView()
            .environment(workspace.current)
            .environment(workspace)
    }
}

struct AppCommands: Commands {
    let workspace: Workspace
    @Environment(\.openWindow) private var openWindow
    var model: AppModel { workspace.current }
    @AppStorage("groupThreads") private var groupThreads = false
    @AppStorage("twoLineRows") private var twoLineRows = false
    @AppStorage("readerOnRight") private var readerOnRight = false
    @AppStorage(Summarise.key) private var useAI = true   // read in body, so turning it off in Settings redraws (S-121)
    @AppStorage("alwaysLoadRemoteImages") private var alwaysLoadRemoteImages = false
    @AppStorage(Shortcuts.key) private var customShortcuts = ""   // read in body: a changed shortcut redraws the menus (S-135)
    @Environment(\.openSettings) private var openSettings

    func key(_ id: String) -> KeyboardShortcut? { Shortcuts.shortcut(id, customShortcuts) }

    var body: some Commands {
        CommandGroup(after: .appInfo) { CheckForUpdatesButton() }
        CommandGroup(replacing: .newItem) {
            Button("Open Mailbox…") { workspace.openPanel() }.keyboardShortcut(key("open"))
            Menu("Open Recent") {
                ForEach(model.recentMailboxes, id: \.self) { url in
                    Button(url.deletingPathExtension().lastPathComponent) { workspace.open([url]) }
                }
            }
            .disabled(model.recentMailboxes.isEmpty)
            Divider()
            Button("Close Mailbox") { workspace.close(workspace.current) }
                .keyboardShortcut(key("close"))
                .disabled(!workspace.hasOpenMailbox)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save Search…") { model.savedSearchSheet = .save }
                .keyboardShortcut(key("saveSearch"))
                .disabled(!model.canSaveSearch)
        }
        CommandGroup(replacing: .importExport) {
            Button(model.shownItems.count > 1 ? "Export Conversation as PDF…" : "Export as PDF…") {
                model.exportShown(conversation: true, pdf: true)
            }
            .keyboardShortcut(key("exportPDF"))
            .disabled(model.shownItems.isEmpty || model.exportProgress != nil)
            Button("Export as Email Files (.eml)…") { model.exportSelected() }
                .keyboardShortcut(key("exportEML"))
                .disabled(model.selection.isEmpty || model.exportProgress != nil)
            Menu("Export List") {
                Button("Mailbox (.mbox)…") { model.exportMailbox(wholeList: true) }
                Button("Spreadsheet (.csv)…") { model.exportSpreadsheet(wholeList: true) }
            }
            .disabled(model.filtered.isEmpty || model.exportProgress != nil)
            Button("Save Attachments…") { model.saveAll(model.shownMessages.flatMap(\.allAttachments)) }
                .keyboardShortcut(key("saveAttachments"))
                .disabled(model.shownMessages.allSatisfy { $0.attachments.isEmpty })
        }
        CommandGroup(replacing: .printItem) {
            Button("Print…") { ReaderWeb.print() }.keyboardShortcut(key("print")).disabled(model.selection.count != 1)
        }
        CommandGroup(after: .textEditing) {
            Button("Search") { model.searchFocusRequest += 1 }
                .keyboardShortcut(key("search"))
                .disabled(model.file == nil)
            Button("Quick Find…") { withAnimation(Motion.ui) { model.quickFind.show() } }   // S-117
                .keyboardShortcut(key("quickFind"))
                .disabled(model.file == nil)
            Button("Clear Filters") { model.clearFilters() }   // S-128
                .keyboardShortcut(key("clearFilters"))
                .disabled(model.searchText.isEmpty && model.selectedYear == nil)
            Button("Find in Message…") { model.showFind = true }
                .keyboardShortcut(key("findInMessage"))
                .disabled(model.selection.count != 1)
            Button("Find Next") { ReaderWeb.find(model.findText) }.keyboardShortcut(key("findNext"))
                .disabled(model.findText.isEmpty || model.selection.count != 1)
            Button("Find Previous") { ReaderWeb.find(model.findText, backwards: true) }.keyboardShortcut(key("findPrevious"))
                .disabled(model.findText.isEmpty || model.selection.count != 1)
        }
        CommandGroup(before: .sidebar) {
            Button("Actual Size") { TextSize.change(by: 0) }.keyboardShortcut(key("actualSize"))
            Button("Bigger") { TextSize.change(by: 1) }.keyboardShortcut(key("bigger"))
            Button("Smaller") { TextSize.change(by: -1) }.keyboardShortcut(key("smaller"))
            Divider()
            Toggle("Show Conversations", isOn: $groupThreads).keyboardShortcut(key("conversations"))
            Toggle("Show Message Preview", isOn: $twoLineRows).keyboardShortcut(key("preview"))
            Button("Show Statistics") { model.page = model.page == .statistics ? .mail : .statistics }
                .keyboardShortcut(key("statistics")).disabled(model.file == nil)
            Picker("Reader", selection: $readerOnRight) {
                Text("Reader Below").tag(false)
                Text("Reader on Right").tag(true)
            }
            Divider()
            // ⌘1…⌘9: the open mailboxes in sidebar order (S-087).
            ForEach(Array(workspace.models.prefix(9).enumerated()), id: \.offset) { i, m in
                Toggle(m.displayName, isOn: Binding(get: { m === workspace.current }, set: { _ in workspace.select(i) }))
                    .keyboardShortcut(KeyEquivalent(Character(String(i + 1))))
            }
            Divider()
        }
        CommandGroup(before: .windowList) {
            Button(WelcomeView.title) { openWindow(id: WelcomeView.id) }.keyboardShortcut(key("welcome"))
            Divider()
        }
        CommandGroup(after: .help) {
            Button("Keyboard Shortcuts") { SettingsRequest.shared.show("shortcuts"); openSettings() }
                .keyboardShortcut(key("cheatSheet"))
        }
        CommandMenu("Message") {
            Button("Next Message") { model.step(1) }.keyboardShortcut(key("next"))
            Button("Previous Message") { model.step(-1) }.keyboardShortcut(key("previous"))
            Divider()
            Button("Quick Look") { model.quickLook() }
                .keyboardShortcut(key("quickLook"))
                .disabled(model.selection.count != 1)
            Button("Show Original") { model.showOriginal() }
                .keyboardShortcut(key("original"))
                .disabled(model.selection.count != 1)
            if useAI, let title = Summarise.title("Summarise") {   // hidden where Apple Intelligence can't run (S-108)
                let off = Summarise.state?.enabled != true
                Button(title) { model.summarise(model.shownItems) }
                    .keyboardShortcut(key("summarise"))
                    .disabled(off || model.selection.count != 1)
                Button(Summarise.title("Ask About Your Mail…") ?? "") { withAnimation(Motion.ui) { model.quickFind.show(ask: true) } }   // S-109, in Quick Find (S-117)
                    .keyboardShortcut(key("ask"))
                    .disabled(off || model.file == nil)
            }
            Button("Load Remote Images") { model.remoteImagesID = model.newestShownID }
                .keyboardShortcut(key("remoteImages"))
                .disabled(!model.canLoadRemoteImages(always: alwaysLoadRemoteImages))
        }
    }
}
