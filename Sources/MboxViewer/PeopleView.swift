import Charts
import MboxCore
import SwiftUI

/// People page (S-075): everyone in the mailbox, sortable, in the list pane.
struct PeopleTable: View {
    @Environment(AppModel.self) var model
    @State private var order = [KeyPathComparator(\Person.messages, order: .reverse)]

    var body: some View {
        @Bindable var model = model
        let rows = model.people.all.sorted(using: order)
        Table(rows, selection: $model.selectedPerson, sortOrder: $order) {
            TableColumn("Name", value: \.name) { p in Text(p.name.isEmpty ? p.address : p.name).help(p.name) }
            TableColumn("Address", value: \.address) { p in Text(p.address).help(p.address) }
            TableColumn("Messages", value: \.messages) { p in Text(p.messages, format: .number).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing) }
                .width(min: 60, ideal: 80)
            TableColumn("From Them", value: \.sent) { p in Text(p.sent, format: .number).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing) }
                .width(min: 60, ideal: 80)
            TableColumn("To Them", value: \.received) { p in Text(p.received, format: .number).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing) }
                .width(min: 60, ideal: 80)
            TableColumn("Last Message", value: \.lastSort) { p in Text(p.last.map { Fmt.medium.string(from: $0) } ?? "—") }
        }
        .contextMenu(forSelectionType: Person.ID.self) { ids in
            if let id = ids.first, ids.count == 1 { Button("Show Messages") { model.showMessages(of: id) } }
        } primaryAction: { ids in
            if let id = ids.first { model.showMessages(of: id) }   // double-click or Return
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Text("People").scaledFont(.headline)
                Spacer()
                Text("\(model.people.all.count.formatted()) people").scaledFont(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)
            .background(.background)
        }
        .paneCard()
    }
}

/// The selected person in the reader pane: counts, a bar per year, and Show Messages.
struct PersonDetail: View {
    @Environment(AppModel.self) var model

    var body: some View {
        if let id = model.selectedPerson, let p = model.people.all.first(where: { $0.id == id }) {
            let years = p.perYear.keys.sorted()
            VStack(alignment: .leading, spacing: Space.lg) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(p.name.isEmpty ? p.address : p.name).scaledFont(.title2, weight: .bold).textSelection(.enabled)
                    Text(p.address).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Text("\(p.messages.formatted()) messages · \(p.sent.formatted()) from them · \(p.received.formatted()) to them")
                Chart(years, id: \.self) { y in
                    BarMark(x: .value("Year", String(y)), y: .value("Messages", p.perYear[y] ?? 0))
                        .accessibilityLabel(String(y))
                        .accessibilityValue("\(p.perYear[y] ?? 0) messages")
                }
                .chartYAxis { AxisMarks(position: .leading) }
                .frame(maxWidth: 560, minHeight: 160, maxHeight: 220)
                Button("Show Messages") { model.showMessages(of: p.id) }
                    .keyboardShortcut(.defaultAction)
                    .help("Search all mail for messages from or to \(p.address)")
                Spacer(minLength: 0)
            }
            .padding(Space.margin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ContentUnavailableView("No Person Selected", systemImage: "person.2")
        }
    }
}

extension Person {
    /// Sort key for Last Message: undated people last.
    var lastSort: Date { last ?? .distantPast }
}
