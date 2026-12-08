import MboxCore
import SwiftUI

/// The first window when no mailbox is open, as Xcode's: the app and its actions on the left, recent mailboxes on the
/// right (S-086). Opening a mailbox closes it and shows the main window; Window › Welcome to Mboxer (⇧⌘1) reopens it.
struct WelcomeView: View {
    static let id = "welcome"
    static let title = String(localized: "Welcome to Mboxer")
    static let showKey = "showWelcome"
    @AppStorage(Shortcuts.key) private var customShortcuts = ""   // Open Mailbox… may have its own shortcut (S-135)

    @Environment(Workspace.self) private var workspace
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage(WelcomeView.showKey) private var showAtLaunch = true
    @State private var selection: String?

    var body: some View {
        HStack(spacing: 0) {
            intro
            recents
                .frame(width: 300)
        }
        .frame(width: 800, height: 440)   // grid: ok fixed welcome window, as Xcode's (plus the hidden title bar)
        .onChange(of: workspace.hasOpenMailbox) { _, open in if open { showMain() } }
    }

    var intro: some View {
        VStack(spacing: 0) {
            Spacer(minLength: Space.sm)
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 128, height: 128)   // grid: ok app icon size
                .accessibilityHidden(true)
            Text("Mboxer").font(.system(size: 34, weight: .bold))   // grid: ok welcome title, as Xcode's
                .padding(.top, Space.sm)
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")")
                .foregroundStyle(.secondary)
            Spacer(minLength: Space.xl)
            VStack(spacing: Space.sm) {
                WelcomeAction(title: "Open Mailbox…", detail: "An .mbox file, an Apple Mail export or a folder of mailboxes",
                              symbol: "tray.and.arrow.down") { workspace.openPanel() }
                    .keyboardShortcut(Shortcuts.shortcut("open", customShortcuts))
                WelcomeAction(title: "Get Your Gmail Archive…", detail: "Export your mail from Google Takeout, then open it here",
                              symbol: "arrow.down.circle") { NSWorkspace.shared.open(URL(string: "https://takeout.google.com/settings/takeout/custom/gmail")!) }
            }
            .frame(width: 380)   // grid: ok action column, as Xcode's
            Spacer(minLength: Space.lg)
            Toggle("Show this window when Mboxer opens", isOn: $showAtLaunch)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .foregroundStyle(.secondary)
                .padding(.bottom, Space.lg)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }

    var recents: some View {
        let items = Self.recentMailboxes()
        return Group {
            if items.isEmpty {
                Text("No Recent Mailboxes").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(items, id: \.self, selection: $selection) { path in
                    RecentRow(path: path)
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .contextMenu(forSelectionType: String.self) { paths in
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) }) }
                } primaryAction: { paths in
                    let urls = paths.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
                    if let url = urls.first { workspace.open([url]) }
                }
            }
        }
        .background(.regularMaterial)
    }

    func showMain() {
        guard Snapshot.dir == nil else { return }
        openWindow(id: "main")
        dismissWindow(id: Self.id)
    }

    /// Every mailbox opened before, newest first; missing ones stay listed, dimmed.
    static func recentMailboxes() -> [String] {
        Snapshot.dir != nil
            ? ["Tests/Fixtures/sample.mbox", "Tests/Fixtures/plain.mbox", "Tests/Fixtures/inside.mbox", "~/Archive/Old Gmail.mbox"]
                .map { $0.hasPrefix("~") ? $0 : FileManager.default.currentDirectoryPath + "/" + $0 }
            : UserDefaults.standard.stringArray(forKey: "recentMailboxes") ?? []
    }
}

private struct WelcomeAction: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let symbol: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.md) {
                Image(systemName: symbol)
                    .font(.system(size: 22))   // grid: ok action glyph, as Xcode's
                    .foregroundStyle(.tint)
                    .frame(width: 32)   // grid: ok action glyph column
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))   // grid: ok Welcome row radius
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)   // grid: ok Welcome row radius
                .fill(.quaternary.opacity(hover ? 1 : 0.5)))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

private struct RecentRow: View {
    let path: String

    var body: some View {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        let exists = FileManager.default.fileExists(atPath: url.path)
        HStack(spacing: Space.sm) {
            Image(nsImage: exists ? NSWorkspace.shared.icon(forFile: url.path) : NSWorkspace.shared.icon(for: .data))
                .resizable()
                .frame(width: 32, height: 32)   // grid: ok file icon size
                .opacity(exists ? 1 : 0.4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(url.deletingPathExtension().lastPathComponent).font(.headline).lineLimit(1)
                Text((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
        .opacity(exists ? 1 : 0.5)
        .help(exists ? url.path : "\(url.path) — not found")
        .padding(.vertical, 2)
    }
}

extension Workspace {
    /// A mailbox is open or opening.
    var hasOpenMailbox: Bool { models.contains { $0.file != nil || $0.indexing || $0.folder != nil } }
}
