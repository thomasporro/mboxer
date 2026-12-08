import MboxCore
import QuickLook
import SwiftUI

// Cells of the one-line table (NativeTable.swift).
struct FromCell: View {
    let m: MessageMeta
    var body: some View {
        HStack(spacing: Space.sm) {
            UnreadDot(on: m.isUnread)
            Text(m.sender).fontWeight(m.isUnread ? .semibold : .regular).lineLimit(1).help(m.from)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(m.accessibilitySummary)
    }
}

struct SubjectCell: View {
    let m: MessageMeta
    let threadCount: Int
    var body: some View {
        HStack {
            Text(m.subject.isEmpty ? String(localized: "(no subject)") : m.subject).fontWeight(m.isUnread ? .semibold : .regular).lineLimit(1)
            ThreadBadge(n: threadCount)
            Spacer(minLength: 0)
            RowMarks(m: m)
        }
    }
}

struct DateCell: View {
    let date: Date?
    var body: some View {
        Text(Fmt.smart(date)).foregroundStyle(.secondary)
            .help(date.map { Fmt.full.string(from: $0) } ?? "")
    }
}

/// Mail-style two-line rows (option in Settings).
struct MessageList: View {
    @Environment(AppModel.self) var model

    var body: some View {
        @Bindable var model = model
        let terms = SearchQuery(model.searchText).highlightTerms
        ScrollViewReader { proxy in
            List(model.filtered, selection: $model.selection) { m in
                MessageRow(m: m, threadCount: model.groupThreads ? model.threadCount(m) : 1, snippets: model.snippets, terms: terms)
            }
            .listStyle(.inset)
            .scrollContentBackground(Palette.paneNS == nil ? .automatic : .hidden)   // a theme's pane shows through
            .messageContextMenu(model)
            // nil anchor scrolls the least: a row clicked in view stays put, one picked in Quick Find comes into view.
            .onChange(of: model.selection) { _, sel in
                if sel.count == 1, let id = sel.first { proxy.scrollTo(id) }
            }
            // Opened from Quick Find: center the row, clear of the header. Rows far off screen have estimated heights,
            // so the first scroll can land short; scroll again once they are laid out (S-134).
            .task(id: model.listReveal) {
                guard let id = model.listReveal else { return }
                proxy.scrollTo(id, anchor: .center)
                try? await Task.sleep(for: .milliseconds(100))   // after the rows around it lay out
                proxy.scrollTo(id, anchor: .center)
                model.listReveal = nil
            }
        }
    }
}

struct MessageRow: View {
    let m: MessageMeta
    let threadCount: Int
    let snippets: SnippetStore
    var terms: [String] = []   // the search's words: a hit only inside an attachment shows there (S-147)
    @State private var snippet: AttributedString?

    var body: some View {
        HStack(alignment: .top, spacing: Space.md) {
            Avatar(name: m.sender, key: m.from)
                // In the row's leading gutter, as in Mail: sender, subject and preview keep one leading edge.
                .overlay(alignment: .topLeading) {
                    ZStack { Text(" ").hidden(); UnreadDot(on: m.isUnread) }
                        .offset(x: -(Space.sm + Space.xs))   // grid: ok two grid steps
                }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(m.sender).scaledFont(.body, weight: m.isUnread ? .bold : .semibold).lineLimit(1).help(m.from)
                    ThreadBadge(n: threadCount)
                    Spacer()
                    RowMarks(m: m)
                    Text(Fmt.smart(m.date)).scaledFont(.caption).foregroundStyle(.secondary)
                        .help(m.date.map { Fmt.full.string(from: $0) } ?? "")
                }
                // Each text sets its size: macOS List rows don't pass the window's font down.
                Text(m.subject.isEmpty ? String(localized: "(no subject)") : m.subject).scaledFont(.body).lineLimit(1)
                Text(snippet ?? snippets.cached(m.id, terms: terms) ?? " ").scaledFont(.callout).foregroundStyle(.secondary).lineLimit(2)
                LabelChips(labels: m.labels)
            }
        }
        .padding(.vertical, 4)
        .padding(.leading, Space.md)   // the unread dot's gutter, inside the row's selection highlight
        .accessibilityElement(children: .combine)
        .accessibilityLabel(m.accessibilitySummary)
        .task(id: [String(m.id)] + terms) { snippet = await snippets.load(m, terms: terms) }
    }
}

/// Blue dot before an unread message (its text is also bold, so color is not the only cue).
struct UnreadDot: View {
    let on: Bool
    @Environment(\.backgroundProminence) private var prominence   // white on a selected (accent) row
    var body: some View {
        Circle().fill(prominence == .increased ? AnyShapeStyle(.white) : AnyShapeStyle(Palette.accent)).frame(width: Space.sm, height: Space.sm)
            .opacity(on ? 1 : 0)   // keeps names aligned whether or not the dot shows
            .help(on ? "Unread" : "")
    }
}

/// Star and paperclip at the end of a row.
struct RowMarks: View {
    let m: MessageMeta
    var body: some View {
        HStack(spacing: 4) {
            if m.isStarred { Image(systemName: "star.fill").foregroundStyle(.yellow).help("Starred") }
            if !m.attachments.isEmpty {
                Image(systemName: "paperclip").foregroundStyle(.secondary).help(m.attachments.joined(separator: ", "))
            }
        }
        .imageScale(.small)
    }
}

extension MessageMeta {
    var isStarred: Bool { labels.contains { $0 == "Starred" || $0 == "Speciali" } }
    /// What VoiceOver reads for a row: "Unread, starred, has attachment, from …, subject".
    var accessibilitySummary: String {
        var parts: [String] = []
        if isUnread { parts.append(String(localized: "Unread")) }
        if isStarred { parts.append(String(localized: "starred")) }
        if !attachments.isEmpty { parts.append(String(localized: "has attachment")) }
        parts.append(String(localized: "from \(sender)"))
        parts.append(subject.isEmpty ? String(localized: "no subject") : subject)
        return parts.joined(separator: ", ")
    }
}

/// Clear, Save Search… and sort above the list, as glass capsules like the filter chips; close together they blend (macOS 26).
struct ListActions: View {
    @Environment(AppModel.self) var model
    let compact: Bool

    var body: some View {
        if compact { buttons.labelStyle(.iconOnly) } else { buttons }
    }

    var buttons: some View {
        HStack(spacing: Space.sm) {
            if !model.searchText.isEmpty || model.selectedYear != nil {   // S-128
                Button { model.clearFilters() } label: { Label("Clear", systemImage: "xmark.circle.fill") }
                    .chip(active: false)
                    .help("Clear Filters: remove the search, every filter and the year (⌥⌘L)")
                    .accessibilityLabel("Clear Filters")
                    .transition(.opacity)
            }
            if model.canSaveSearch {
                Button { model.savedSearchSheet = .save } label: { Label("Save Search…", systemImage: "bookmark") }
                    .chip(active: false)
                    .help("Save this search to the sidebar (⌘S)")
                    .accessibilityLabel("Save Search")
                    .transition(.opacity)
            }
            SortMenu(compact: compact).chip(active: false)
        }
        .glassGroup(spacing: Space.sm)
        .fixedSize()
        .animation(Motion.quick, value: model.searchText.isEmpty && model.selectedYear == nil)
    }
}

/// Sort for two-line rows (the table sorts by its column headers); the button names the current order.
struct SortMenu: View {
    @Environment(AppModel.self) var model
    var compact = false

    static let options: [(name: String, order: KeyPathComparator<MessageMeta>)] = [
        (String(localized: "Newest First"), KeyPathComparator(\MessageMeta.sortDate, order: .reverse)),
        (String(localized: "Oldest First"), KeyPathComparator(\MessageMeta.sortDate)),
        (String(localized: "Sender"), KeyPathComparator(\MessageMeta.sender)),
        (String(localized: "Subject"), KeyPathComparator(\MessageMeta.subject)),
    ]

    var current: String {
        Self.options.first { $0.order == model.sortOrder.first }?.name ?? String(localized: "Sort")
    }

    var body: some View {
        Menu {
            ForEach(Self.options, id: \.name) { o in
                Toggle(o.name, isOn: Binding(get: { model.sortOrder.first == o.order }, set: { _ in model.sortOrder = [o.order] }))
            }
        } label: {
            MenuLabel(title: compact ? "" : current, icon: "arrow.up.arrow.down")
        }
        .help("Sort messages")
        .accessibilityLabel("Sort: \(current)")
    }
}

/// Under the list title: how many rows the list shows, unreadable messages, and a short note after loading or exporting.
struct ListCount: View {
    @Environment(AppModel.self) var model

    var body: some View {
        HStack(spacing: Space.sm) {
            Text(countText)
                .contentTransition(.numericText())
                .fixedSize()   // the note truncates first
            if model.failedCount > 0 {
                Button { model.selectedLabel = ""; model.searchText = "is:unreadable" } label: {
                    Label("\(model.failedCount) unreadable", systemImage: "exclamationmark.triangle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.orange)
                .help("Show the \(model.failedCount) messages whose headers couldn't be read")
            }
            if !model.info.isEmpty { Text(model.info).transition(.opacity) }
        }
        .scaledFont(.subheadline)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .animation(Motion.numberRoll, value: model.filtered.count)
        .animation(Motion.ui, value: model.info)
    }

    var countText: String {
        if model.groupThreads { return String(inflecting: "^[\(model.filtered.count) conversation](inflect: true)") }
        return model.filtered.count == model.messages.count ? String(inflecting: "^[\(model.filtered.count) message](inflect: true)")
            : String(localized: "\(model.filtered.count) of \(model.messages.count) messages")
    }
}

/// Floating glass pill over the bottom of the list, only while work runs (search preparation, export).
struct StatusBar: View {
    @Environment(AppModel.self) var model

    var busy: Bool {
        model.bodyIndexProgress != nil || model.attachmentIndexProgress != nil || model.imageTextProgress != nil || model.bodySearching || model.exportProgress != nil
    }

    var body: some View {
        Group { if busy { pill } }.animation(Motion.ui, value: busy)
    }

    var pill: some View {
            HStack(spacing: Space.md) {
                if let p = model.bodyIndexProgress {
                    ProgressView(value: p).frame(width: 80).animation(Motion.progress, value: p)
                    Text("Preparing body search \(Int(p * 100))%").contentTransition(.numericText())
                }
                if let p = model.attachmentIndexProgress {
                    ProgressView(value: p).frame(width: 80).animation(Motion.progress, value: p)
                    Text("Preparing search in attachments \(Int(p * 100))%").contentTransition(.numericText())
                }
                if let p = model.imageTextProgress {
                    ProgressView(value: p).frame(width: 80).animation(Motion.progress, value: p)
                    Text("Reading text in images \(Int(p * 100))%").contentTransition(.numericText())
                }
                if model.bodySearching && model.bodyIndexProgress == nil {
                    ProgressView().controlSize(.small)
                    Text("Searching bodies…")
                }
                if let e = model.exportProgress {
                    ProgressView(value: Double(e.done), total: Double(max(e.total, 1))).frame(width: 80).animation(Motion.progress, value: e.done)
                    Text("Exporting \(e.done) of \(e.total)").contentTransition(.numericText())
                    Button("Cancel") { model.cancelExport() }.controlSize(.small)
                }
            }
            .scaledFont(.caption)
            .lineLimit(1)
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.xs)
            .glassCapsule()
            .padding(Space.sm)
            .transition(Motion.pop)
    }
}
