import MboxCore
import SwiftUI

/// Statistics page (S-154): where the listed emails come from, ranked. Clicking a domain or mailing list searches for it.
struct StatisticsView: View {
    @Environment(AppModel.self) var model
    @State private var stats: MailStats?

    private struct Key: Equatable { let count: Int, first: Int?, last: Int? }

    var body: some View {
        ScrollView {
            if let stats {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: Space.lg, alignment: .top)], alignment: .leading,
                          spacing: Space.lg) {
                    section("Domains", stats.domains, total: stats.total, empty: "No sender addresses in these emails.",
                            help: { String(localized: "Show emails from \($0)") }, search: { "from:\($0)" })
                    section("Mailing Lists", stats.lists, total: stats.total, empty: "No mailing lists in these emails.",
                            help: { _ in String(localized: "Show emails from this mailing list") }, search: { "list:\($0)" })
                    // no search word for a mail app, so its rows only count
                    section("Mail Apps", stats.apps, total: stats.total, empty: "No mail app named in these emails.", help: nil, search: nil)
                }
                .padding(Space.md)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Text("Statistics").scaledFont(.headline)
                Spacer()
                Text("\(model.filtered.count.formatted()) emails").scaledFont(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)
            .background(Palette.pane)
        }
        .paneCard()
        .task(id: Key(count: model.filtered.count, first: model.filtered.first?.id, last: model.filtered.last?.id)) {
            let ms = model.filtered
            stats = await Task.detached(priority: .userInitiated) { MailStats(ms) }.value   // addresses of 200k emails: off the main thread
        }
    }

    /// One ranked list; with `search`, clicking a row runs that search in the message list.
    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ rows: [MailStats.Row], total: Int, empty: LocalizedStringKey,
                         help: ((String) -> String)?, search: ((String) -> String)?) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title).scaledFont(.subheadline, weight: .semibold).foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            if rows.isEmpty {
                Text(empty).scaledFont(.callout).foregroundStyle(.secondary)
            }
            ForEach(rows, id: \.name) { row in
                let share = total == 0 ? 0 : Double(row.count) / Double(total)
                let label = HStack(spacing: Space.sm) {
                    Text(row.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: Space.sm)
                    Text(row.count.formatted()).monospacedDigit()
                    Text(share < 0.01 ? "<1%" : share.formatted(.percent.precision(.fractionLength(0))))
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                .scaledFont(.body)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(row.name), \(row.count.formatted()) emails, \(share.formatted(.percent.precision(.fractionLength(0))))")
                if let search {
                    Button { run(search(row.name)) } label: { label }
                        .buttonStyle(.plain)
                        .help(help?(row.name) ?? row.name)
                } else {
                    label.help(row.name)
                }
            }
        }
    }

    private func run(_ query: String) {
        model.searchText = query
        model.page = .mail
    }
}
