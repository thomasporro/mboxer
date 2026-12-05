import MboxCore
import QuickLook
import SwiftUI

/// A search with no rows; says when message text isn't searchable yet.
struct NoResults: View {
    @Environment(AppModel.self) var model

    var body: some View {
        // Not ContentUnavailableView: it drops its icon when the list pane is short.
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 28)).foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("No Results").font(.title3.bold()).foregroundStyle(.secondary)
            Text("No messages match “\(model.searchText)”.").foregroundStyle(.secondary)
            if let p = model.bodyIndexProgress {
                Text("Message text is still being indexed (\(Int(p * 100))%). Matches in message text will appear when it finishes.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Button("Clear Search") { model.searchText = "" }
                Button("Search Options…") { model.showSearchOptions = true }
            }
            .padding(.top, 4)
        }
        .multilineTextAlignment(.center)
        .padding()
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
                .animation(Motion.progress, value: model.progress)
                .accessibilityValue("\(Int(model.progress * 100)) percent")
            Text("\(model.indexingFound.formatted()) messages found").monospacedDigit().foregroundStyle(.secondary)
                .contentTransition(.numericText(value: Double(model.indexingFound)))
                .animation(Motion.numberRoll, value: model.indexingFound)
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

/// Placeholder for an email still loading (parsing, building the page, WebKit layout): the shape of a reader card,
/// so the pane never sits blank or shows the previous email. Static by design: the reader never animates while loading.
struct MessageSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(spacing: Space.md) {
                Circle().frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: Space.sm) {
                    bar(width: 180)
                    bar(width: 120)
                }
                Spacer()
                bar(width: 96)
            }
            VStack(alignment: .leading, spacing: Space.md) {
                bar(width: nil)
                bar(width: nil)
                bar(width: nil)
                bar(width: 240)
            }
            .padding(Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .foregroundStyle(.quaternary)
        .padding(Space.lg)
        .glassPanel()
        .padding(Space.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement()
        .accessibilityLabel("Loading message")
        .accessibilityAddTraits(.updatesFrequently)
    }

    func bar(width: CGFloat?) -> some View {
        Capsule().frame(width: width, height: Space.md).frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}
