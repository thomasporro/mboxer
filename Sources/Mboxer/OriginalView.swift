import AppKit
import MboxCore
import SwiftUI

/// Which message an Original window shows (S-070). It names the file and byte range, not the list position, so the
/// window keeps showing the same message after another mailbox opens.
struct OriginalRef: Codable, Hashable {
    let path: String
    let meta: MessageMeta
}

/// A message's headers and text exactly as stored (as its .eml export), monospaced and selectable, with the find bar.
struct OriginalView: View {
    let ref: OriginalRef?
    @State private var text: String?
    @State private var showAll = false
    /// Larger messages show their first 2 MB until Show All: the text view lays out the whole string at once.
    nonisolated static let limit = 2_000_000

    var body: some View {
        Group {
            if let text { OriginalText(text: text) } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .safeAreaInset(edge: .bottom) {
            if let ref, ref.meta.length > Self.limit, !showAll {
                Button("Show All (\(ByteCountFormatter.string(fromByteCount: Int64(ref.meta.length), countStyle: .file)))") { showAll = true }
                    .padding(Space.sm)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
            }
        }
        .navigationTitle(ref.map { "Original of “\($0.meta.subject.isEmpty ? "(no subject)" : $0.meta.subject)”" } ?? "Original")
        .frame(minWidth: 480, minHeight: 320)
        .task(id: showAll) { text = await Self.load(ref, all: showAll) }
    }

    static func load(_ ref: OriginalRef?, all: Bool) async -> String {
        guard let ref else { return "" }
        return await Task.detached(priority: .userInitiated) {
            guard let file = try? MboxFile(url: URL(fileURLWithPath: ref.path)) else {
                return String(localized: "This message's mailbox is no longer at “\(ref.path)”.")
            }
            let raw = file.rawMessage(ref.meta)
            guard !all, raw.count > limit else { return MIME.string(raw, charset: nil) }
            let cut = raw.prefix(limit)   // at a line end, so a UTF-8 character is never split
            return MIME.string(cut[..<(cut.lastIndex(of: 10).map { $0 + 1 } ?? cut.endIndex)], charset: nil)
        }.value
    }
}

private struct OriginalText: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let view = scroll.documentView as! NSTextView
        view.isEditable = false
        view.isSelectable = true
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        view.textColor = .textColor
        view.textContainerInset = NSSize(width: Space.md, height: Space.md)
        view.setAccessibilityLabel(String(localized: "Original"))
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let view = scroll.documentView as! NSTextView
        if view.string != text { view.string = text }
    }
}
