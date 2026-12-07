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
            Text("No Results").scaledFont(.title3, weight: .bold).foregroundStyle(.secondary)
            Text("No messages match “\(model.searchText)”.").foregroundStyle(.secondary)
            if let p = model.bodyIndexProgress {
                Text("Message text is still being indexed (\(Int(p * 100))%). Matches in message text will appear when it finishes.")
                    .scaledFont(.callout).foregroundStyle(.secondary)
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
            Text(model.unpacking ? "Unpacking “\(model.indexingName)”" : "Indexing “\(model.indexingName)”").scaledFont(.title3, weight: .semibold)
                .lineLimit(1).truncationMode(.middle)
            ProgressView(value: model.progress)
                .animation(Motion.progress, value: model.progress)
                .accessibilityValue("\(Int(model.progress * 100)) percent")
            Text(model.unpacking ? "\(Int(model.progress * 100))% unpacked" : "\(model.indexingFound.formatted()) messages found").monospacedDigit().foregroundStyle(.secondary)
                .contentTransition(.numericText(value: Double(model.indexingFound)))
                .animation(Motion.numberRoll, value: model.indexingFound)
            Text(model.unpacking ? "MboxViewer keeps an unpacked copy, so this is only needed once. The archive isn't changed."
                                 : "Only needed the first time. Next time this mailbox opens instantly.")
                .scaledFont(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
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
            Text("Open a mailbox from Gmail, Apple Mail or Thunderbird, or drop one here. MboxViewer only reads it and never changes it.")
        } actions: {
            VStack(spacing: 16) {
                Button("Open Mailbox…") { Workspace.shared.openPanel() }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
                let recents = model.recentMailboxes
                if !recents.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Recent Mailboxes").scaledFont(.headline).foregroundStyle(.secondary)
                        ForEach(recents, id: \.self) { url in
                            Button { Workspace.shared.open([url]) } label: {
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
        // Fits any reader size: fewer body lines when short, bars shrink when narrow, clipped as a last resort.
        ViewThatFits(in: .vertical) {
            card(lines: 4)
            card(lines: 2)
            card(lines: 0)
        }
        .foregroundStyle(.quaternary)
        .padding(Space.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .accessibilityElement()
        .accessibilityLabel("Loading message")
        .accessibilityAddTraits(.updatesFrequently)
    }

    func card(lines: Int) -> some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(spacing: Space.md) {
                Circle().frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: Space.sm) {
                    bar(180)
                    bar(120)
                }
                Spacer(minLength: Space.md)
                bar(96)
            }
            if lines > 0 {
                VStack(alignment: .leading, spacing: Space.md) {
                    ForEach(0 ..< lines, id: \.self) { k in bar(k == lines - 1 ? 240 : nil) }
                }
                .padding(Space.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .padding(Space.lg)
        .glassPanel()
    }

    /// A placeholder line up to `width` wide (full width when nil); it shrinks in a narrow pane.
    func bar(_ width: CGFloat?) -> some View {
        Capsule().frame(maxWidth: width ?? .infinity).frame(height: Space.md)
    }
}
