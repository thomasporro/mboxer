import MboxCore
import SwiftUI

/// Sidebar section listing every open mailbox (S-087); the shown one is bold. Selecting a row switches to it;
/// right-click closes it or deletes its index. ⌘1…⌘9 pick them in order (View menu).
struct OpenMailboxes: View {
    @Environment(Workspace.self) var workspace

    var body: some View {
        if workspace.models.contains(where: { $0.openedURL != nil }) {
            Section("Open Mailboxes") {
                // The List selects rows by their ForEach id, so the id is the row's tag.
                ForEach(workspace.models.indices.map { Sidebar.openPrefix + String($0) }, id: \.self) { tag in
                    let m = workspace.models[Int(tag.dropFirst(Sidebar.openPrefix.count))!]
                    let shown = m === workspace.current
                    Label(m.displayName, systemImage: m.source?.symbol ?? "tray")
                        .fontWeight(shown ? .semibold : nil)
                        .lineLimit(1)
                        .help(m.openedURL?.path ?? "")
                        .badge(m.indexing ? Text("…") : Text(m.messages.count, format: .number))
                        .tag(Optional(tag))
                        .contextMenu { MailboxMenu(model: m) }
                        .accessibilityAddTraits(shown ? .isSelected : [])
                }
            }
        }
    }
}

/// Close Mailbox, Delete Index… and Show in Finder for one open mailbox (S-088, S-089).
struct MailboxMenu: View {
    let model: AppModel

    var body: some View {
        Button("Close Mailbox") { Workspace.shared.close(model) }
        Button("Delete Index…") { Workspace.shared.deleteIndex(of: model) }
            .disabled(model.openedURL == nil)
        Divider()
        Button("Show in Finder") { model.openedURL.map { NSWorkspace.shared.activateFileViewerSelecting([$0]) } }
            .disabled(model.openedURL == nil)
    }
}

extension AppModel {
    var displayName: String { indexing ? indexingName : mailboxName.isEmpty ? String(localized: "Mailbox") : mailboxName }
}

extension MailboxSource {
    var symbol: String {
        switch self {
        case .gmail: "envelope"
        case .appleMail: "envelope.fill"
        case .thunderbird: "bird"
        case .maildir: "folder"
        case .other: "tray.full"
        }
    }
}
