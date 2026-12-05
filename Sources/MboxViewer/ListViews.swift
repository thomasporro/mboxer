import MboxCore
import QuickLook
import SwiftUI

struct MessageTable: View {
    @Environment(AppModel.self) var model

    var body: some View {
        @Bindable var model = model
        Table(model.filtered, selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn("From", value: \.sender) { m in
                HStack(spacing: Space.sm) {
                    UnreadDot(on: m.isUnread)
                    Text(m.sender).fontWeight(m.isUnread ? .semibold : .regular).lineLimit(1).help(m.from)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(m.accessibilitySummary)
            }
                .width(min: 100, ideal: 190)
            TableColumn("Subject", value: \.subject) { m in
                HStack {
                    Text(m.subject.isEmpty ? "(no subject)" : m.subject).fontWeight(m.isUnread ? .semibold : .regular).lineLimit(1)
                    ThreadBadge(n: model.groupThreads ? model.threadCount(m) : 1)
                    Spacer(minLength: 0)
                    RowMarks(m: m)
                }
            }
            .width(min: 150, ideal: 480)
            TableColumn("Labels") { m in LabelChips(labels: m.labels) }
                .width(min: 60, ideal: 150)
            TableColumn("Date", value: \.sortDate) { m in
                Text(Fmt.smart(m.date)).foregroundStyle(.secondary)
                    .help(m.date.map { Fmt.full.string(from: $0) } ?? "")
            }
            .width(min: 70, ideal: 90, max: 140)
        }
        .messageContextMenu(model)
    }
}

/// Mail-style two-line rows (option in Settings).
struct MessageList: View {
    @Environment(AppModel.self) var model

    var body: some View {
        @Bindable var model = model
        List(model.filtered, selection: $model.selection) { m in
            MessageRow(m: m, threadCount: model.groupThreads ? model.threadCount(m) : 1, snippets: model.snippets)
        }
        .listStyle(.inset)
        .messageContextMenu(model)
    }
}

struct MessageRow: View {
    let m: MessageMeta
    let threadCount: Int
    let snippets: SnippetStore
    @State private var snippet: String?

    var body: some View {
        HStack(alignment: .top, spacing: Space.md) {
            Avatar(name: m.sender, key: m.from)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    UnreadDot(on: m.isUnread)
                    Text(m.sender).fontWeight(m.isUnread ? .bold : .semibold).lineLimit(1).help(m.from)
                    ThreadBadge(n: threadCount)
                    Spacer()
                    RowMarks(m: m)
                    Text(Fmt.smart(m.date)).font(.caption).foregroundStyle(.secondary)
                        .help(m.date.map { Fmt.full.string(from: $0) } ?? "")
                }
                Text(m.subject.isEmpty ? "(no subject)" : m.subject).lineLimit(1)
                Text(snippet ?? snippets.cached(m.id) ?? " ").font(.callout).foregroundStyle(.secondary).lineLimit(2)
                LabelChips(labels: m.labels)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(m.accessibilitySummary)
        .task(id: m.id) { snippet = await snippets.load(m) }
    }
}

/// Blue dot before an unread message (its text is also bold, so color is not the only cue).
struct UnreadDot: View {
    let on: Bool
    var body: some View {
        Circle().fill(Color.accentColor).frame(width: Space.sm, height: Space.sm)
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
    var isUnread: Bool { labels.contains { $0 == "Unread" || $0 == "Non letti" } }
    var isStarred: Bool { labels.contains { $0 == "Starred" || $0 == "Speciali" } }
    /// What VoiceOver reads for a row: "Unread, starred, has attachment, from …, subject".
    var accessibilitySummary: String {
        var parts: [String] = []
        if isUnread { parts.append("Unread") }
        if isStarred { parts.append("starred") }
        if !attachments.isEmpty { parts.append("has attachment") }
        parts.append("from \(sender)")
        parts.append(subject.isEmpty ? "no subject" : subject)
        return parts.joined(separator: ", ")
    }
}

/// Sort for two-line rows (the table sorts by its column headers); the button names the current order.
struct SortMenu: View {
    @Environment(AppModel.self) var model

    static let options: [(name: String, order: KeyPathComparator<MessageMeta>)] = [
        ("Newest First", KeyPathComparator(\MessageMeta.sortDate, order: .reverse)),
        ("Oldest First", KeyPathComparator(\MessageMeta.sortDate)),
        ("Sender", KeyPathComparator(\MessageMeta.sender)),
        ("Subject", KeyPathComparator(\MessageMeta.subject)),
    ]

    var current: String {
        Self.options.first { $0.order == model.sortOrder.first }?.name ?? "Sort"
    }

    var body: some View {
        Menu {
            ForEach(Self.options, id: \.name) { o in
                Toggle(o.name, isOn: Binding(get: { model.sortOrder.first == o.order }, set: { _ in model.sortOrder = [o.order] }))
            }
        } label: {
            Label(current, systemImage: "arrow.up.arrow.down").labelStyle(.titleAndIcon)
        }
        .help("Sort messages")
        .accessibilityLabel("Sort: \(current)")
    }
}

struct StatusBar: View {
    @Environment(AppModel.self) var model

    var body: some View {
        // Narrow list: show only the count instead of truncating every item.
        ViewThatFits(in: .horizontal) {
            full
            Text(model.groupThreads ? "\(model.filtered.count) conversations" : "\(model.filtered.count) of \(model.messages.count)")
                .font(.caption).lineLimit(1)
                .padding(.horizontal, Space.md).padding(.vertical, Space.xs)
                .glassCapsule()
                .padding(8)
        }
    }

    var full: some View {
        HStack(spacing: 12) {
            Text(model.groupThreads ? "\(model.filtered.count) conversations" : "\(model.filtered.count) of \(model.messages.count) messages")
                .contentTransition(.numericText())
            if model.failedCount > 0 {
                Button { model.selectedLabel = ""; model.searchText = "is:unreadable" } label: {
                    Label("\(model.failedCount) unreadable", systemImage: "exclamationmark.triangle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.orange)
                .help("Show the \(model.failedCount) messages whose headers couldn't be read")
            }
            if let p = model.bodyIndexProgress {
                ProgressView(value: p).frame(width: 80).animation(Motion.progress, value: p)
                Text("Preparing body search \(Int(p * 100))%").contentTransition(.numericText())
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
            Text(model.info).foregroundStyle(.secondary).contentTransition(.opacity)
        }
        .transition(.opacity)
        .animation(Motion.numberRoll, value: model.filtered.count)
        .animation(Motion.ui, value: model.bodyIndexProgress == nil)
        .animation(Motion.ui, value: model.bodySearching)
        .animation(Motion.ui, value: model.exportProgress == nil)
        .animation(Motion.ui, value: model.info)
        .font(.caption)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.xs)
        .glassCapsule()
        .padding(8)
    }
}
