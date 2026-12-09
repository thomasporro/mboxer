import MboxCore
import SwiftUI

/// Statistics page (S-154): where the listed emails come from and who is in them, ranked. It takes the whole content
/// area (no reader: there is no email to show). Clicking a person, domain or mailing list searches for it.
struct StatisticsView: View {
    @Environment(AppModel.self) var model
    @State private var stats: MailStats?

    private struct Key: Equatable { let count: Int, first: Int?, last: Int?, me: String? }

    var body: some View {
        ScrollView {
            if let stats {
                VStack(alignment: .leading, spacing: Space.sm) {
                    summary(stats)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: Space.sm, alignment: .top)], spacing: Space.sm) {
                        section("Top Senders", "person.crop.circle", stats.senders, total: stats.total,
                                empty: "No senders in these emails.",
                                help: { String(localized: "Show emails from \($0)") }, search: { "from:\($0)" })
                        section("You Write To", "paperplane", stats.recipients, total: stats.total,
                                empty: "No emails you sent in these emails.",
                                help: { String(localized: "Show emails to \($0)") }, search: { "to:\($0)" })
                        section("Domains", "globe", stats.domains, total: stats.total, empty: "No sender addresses in these emails.",
                                help: { String(localized: "Show emails from \($0)") }, search: { "from:\($0)" })
                        section("Mailing Lists", "list.bullet.rectangle", stats.lists, total: stats.total,
                                empty: "No mailing lists in these emails.",
                                help: { _ in String(localized: "Show emails from this mailing list") }, search: { "list:\($0)" })
                        // no search word for a mail app, so its rows only count
                        section("Mail Apps", "app.badge", stats.apps, total: stats.total, empty: "No mail app named in these emails.",
                                help: nil, search: nil)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .task(id: Key(count: model.filtered.count, first: model.filtered.first?.id, last: model.filtered.last?.id, me: model.people.me)) {
            let ms = model.filtered
            let me = Set(model.people.persons.first { $0.id == model.people.me }
                .map { [$0.address] + $0.addresses.map(\.address) }?.map { $0.lowercased() } ?? [])
            stats = await Task.detached(priority: .userInitiated) { MailStats(ms, me: me) }.value   // addresses of 200k emails: off the main thread
        }
    }

    /// The page title and four totals, in one card across the top.
    private func summary(_ s: MailStats) -> some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text("Statistics").scaledFont(.title2, weight: .bold)
            HStack(alignment: .top, spacing: Space.xxl) {
                figure(s.total, "Emails")
                figure(s.peopleCount, "People")
                figure(s.domainCount, "Domains")
                figure(s.listCount, "Mailing Lists")
                Spacer(minLength: 0)
            }
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paneCard()
    }

    private func figure(_ n: Int, _ label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(n.formatted()).scaledFont(.title, weight: .semibold, monospacedDigits: true)
                .contentTransition(.numericText()).animation(Motion.numberRoll, value: n)
            Text(label).scaledFont(.callout).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    /// One ranked list in its own card; with `search`, clicking a row runs that search in the message list.
    private func section(_ title: LocalizedStringKey, _ symbol: String, _ rows: [MailStats.Row], total: Int, empty: LocalizedStringKey,
                         help: ((String) -> String)?, search: ((String) -> String)?) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Label(title, systemImage: symbol).scaledFont(.headline)
                .padding(.horizontal, Space.sm).padding(.bottom, Space.xs)
                .accessibilityAddTraits(.isHeader)
            if rows.isEmpty {
                Text(empty).scaledFont(.callout).foregroundStyle(.secondary).padding(.horizontal, Space.sm)
            }
            let top = max(rows.first?.count ?? 1, 1)
            ForEach(rows, id: \.name) { row in
                StatRow(row: row, total: total, top: top, help: help?(row.name), run: search.map { s in { run(s(row.name)) } })
            }
        }
        .padding(Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paneCard()
    }

    private func run(_ query: String) {
        model.searchText = query
        model.page = .mail
    }
}

/// A ranked row: who or what, how many emails, and a bar as long as its share of the top row's count.
private struct StatRow: View {
    let row: MailStats.Row
    let total: Int, top: Int
    let help: String?
    let run: (() -> Void)?
    @State private var hover = false

    var body: some View {
        let share = total == 0 ? 0 : Double(row.count) / Double(total)
        let percent = share < 0.01 ? "<1%" : share.formatted(.percent.precision(.fractionLength(0)))
        let content = VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                Text(row.title.isEmpty ? row.name : row.title).lineLimit(1).truncationMode(.middle)
                if !row.title.isEmpty {
                    Text(row.name).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).layoutPriority(-1)
                }
                Spacer(minLength: Space.sm)
                Text(row.count.formatted()).monospacedDigit()
                Text(percent).monospacedDigit().foregroundStyle(.secondary)
            }
            .scaledFont(.body)
            // the bar repeats the count for the eye; the number says it for everyone
            Capsule().fill(.quaternary).frame(height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { g in Capsule().fill(.tint).frame(width: max(4, g.size.width * Double(row.count) / Double(top))) }
                }
        }
        .padding(.horizontal, Space.sm).padding(.vertical, Space.xs)
        .background(RoundedRectangle(cornerRadius: Space.sm, style: .continuous).fill(.quaternary.opacity(hover && run != nil ? 1 : 0)))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.title.isEmpty ? row.name : "\(row.title), \(row.name)"), \(row.count.formatted()) emails, \(percent)")

        if let run {
            Button(action: run) { content }.buttonStyle(.plain).help(help ?? row.name)
        } else {
            content.help(row.title.isEmpty ? row.name : "\(row.title) <\(row.name)>")
        }
    }
}
