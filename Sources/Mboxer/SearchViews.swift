import MboxCore
import QuickLook
import SwiftUI

/// Gmail's search options panel: fills the query from fields (and the fields from the current query).
struct SearchOptions: View {
    @Environment(AppModel.self) var model
    @State private var form = SearchForm()
    @State private var label = ""

    static let within: [(String, Int)] = [(String(localized: "Any time"), 0), (String(localized: "1 day"), 1), (String(localized: "3 days"), 3), (String(localized: "1 week"), 7), (String(localized: "2 weeks"), 14),
                                          (String(localized: "1 month"), 30), (String(localized: "2 months"), 61), (String(localized: "6 months"), 183), (String(localized: "1 year"), 365)]

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("From", text: $form.from, prompt: Text("Name or address"))
                TextField("To", text: $form.to, prompt: Text("Name or address (also Cc, Bcc)"))
                TextField("Subject", text: $form.subject)
                TextField("Has the words", text: $form.words)
                TextField("Doesn't have", text: $form.without)
                TextField("In attachments", text: $form.inAttachments, prompt: Text("Words inside PDF, Word and text files"))
                LabeledContent("Size") {
                    HStack(spacing: Space.sm) {
                        Picker("Size", selection: $form.sizeLarger) {
                            Text("greater than").tag(true)
                            Text("less than").tag(false)
                        }
                        .labelsHidden().fixedSize()
                        TextField("Size", value: $form.size, format: .number, prompt: Text("any"))
                            .labelsHidden().frame(width: 60).multilineTextAlignment(.trailing)
                        Picker("Unit", selection: $form.sizeUnit) {
                            Text("MB").tag("M")
                            Text("KB").tag("K")
                            Text("bytes").tag("")
                        }
                        .labelsHidden().fixedSize()
                    }
                }
                LabeledContent("Date within") {
                    HStack(spacing: Space.sm) {
                        Picker("Date within", selection: $form.withinDays) {
                            ForEach(Self.within, id: \.1) { Text($0.0).tag($0.1) }
                        }
                        .labelsHidden().fixedSize()
                        if form.withinDays > 0 {
                            Text("of").foregroundStyle(.secondary)
                            DatePicker("Date", selection: $form.date, displayedComponents: .date)
                                .labelsHidden().datePickerStyle(.field)
                        }
                    }
                }
                Picker("Search in", selection: $label) {
                    Text("All Mail").tag("")
                    Divider()
                    ForEach(model.labelCounts) { l in
                        Text(GmailLabels.isCategory(l.name) ? GmailLabels.categoryName(l.name) : l.name).tag(l.name)
                    }
                }
                Toggle("Has attachment", isOn: $form.attachment)
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)   // the popover's Liquid Glass shows through, not a grey slab
            HStack {
                Button("Clear") { form = SearchForm(); label = "" }
                    .glassButton()
                Spacer()
                Button("Cancel") { model.showSearchOptions = false }
                    .keyboardShortcut(.cancelAction)
                    .glassButton()
                Button("Search") {
                    model.selectedLabel = label
                    model.searchText = form.query()
                    model.showSearchOptions = false
                }
                .keyboardShortcut(.defaultAction)
                .glassButton(prominent: true)
            }
            .controlSize(.large)
            .padding([.horizontal, .bottom], Space.lg)
        }
        .frame(width: 460)
        .onAppear {
            form = SearchForm(model.searchText)
            label = model.selectedLabel
        }
    }
}

/// Gmail-style quick filters under the list title; each edits the search query, so they combine with typed operators.
struct FilterChips: View {
    @Environment(AppModel.self) var model

    static let timeOps: Set<String> = ["after", "before", "older", "newer", "older_than", "newer_than"]
    static let times: [(String, String)] = [(String(localized: "Last 7 days"), "newer_than:7d"), (String(localized: "Last 30 days"), "newer_than:30d"),
                                            (String(localized: "Last year"), "newer_than:1y"), (String(localized: "Older than a week"), "older_than:7d"),
                                            (String(localized: "Older than a month"), "older_than:1m"), (String(localized: "Older than 6 months"), "older_than:6m"),
                                            (String(localized: "Older than a year"), "older_than:1y")]

    var tokens: [String] { SearchQuery.tokens(model.searchText) }
    func value(_ op: String) -> String? {
        tokens.lazy.map(SearchQuery.split).first { !$0.negated && $0.op == op }?.value
    }

    var body: some View {
        @Bindable var model = model
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.sm) {
                senderChip
                timeChip
                toggle("Has attachment", "paperclip", "has:attachment")   // no filled form: the tint alone shows on
                // Only states this mailbox records: a plain mbox has no read state, stars or Important (S-044).
                if model.recorded.unread { toggle("Unread", "envelope.badge", "is:unread") }
                if model.recorded.starred { toggle("Starred", "star", "is:starred") }
                if model.recorded.important { toggle("Important", "flag", "is:important") }
                Button { model.showSearchOptions = true } label: { Label("Search Options", systemImage: "slider.horizontal.3") }
                    .chip(active: false)
                    .help("Gmail's search options: from, to, subject, words, size, dates, label")
                    .popover(isPresented: $model.showSearchOptions, arrowEdge: .bottom) { SearchOptions() }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .glassGroup(spacing: Space.sm)
        }
        .padding(.bottom, 4)
    }

    var senderChip: some View {
        // person: (from or to, S-104) shows here too: Quick Find turns names into it (S-123)
        let current = value("from").map { String(localized: "From: \($0)") } ?? value("person").map { String(localized: "Person: \($0)") }
        return Menu {
            if current != nil {
                Button("Any Sender") { set(["from", "person"], nil) }
                Divider()
            }
            Section("Frequent in This List") {
                ForEach(model.topSenders, id: \.addr) { s in
                    Button("\(s.name) (\(s.count))") { set(["from", "person"], "from:" + s.addr) }
                }
            }
        } label: {
            MenuLabel(title: current ?? String(localized: "From"))
        }
        .chip(active: current != nil)
    }

    var timeChip: some View {
        let current = tokens.first { SearchQuery.split($0).op.map(Self.timeOps.contains) ?? false }
        let name = current.map { c in Self.times.first { $0.1 == c }?.0 ?? String(localized: "Custom dates") }
        return Menu {
            Button("Any Time") { set(Self.timeOps, nil) }
            Divider()
            ForEach(Self.times, id: \.1) { t in
                Toggle(t.0, isOn: Binding(get: { current == t.1 }, set: { _ in set(Self.timeOps, t.1) }))
            }
            Divider()
            Button("Custom Range…") { model.showSearchOptions = true }
        } label: {
            MenuLabel(title: name ?? String(localized: "Any Time"))
        }
        .chip(active: current != nil)
    }

    func toggle(_ title: String.LocalizationValue, _ icon: String, _ token: String) -> some View {
        let title = String(localized: title)
        let on = SearchQuery.contains(token, in: model.searchText)
        return Button { model.searchText = SearchQuery.toggling(token, in: model.searchText) } label: {
            // On fills the same symbol: no symbol swap to animate, so the chip changes in the click's own frame.
            Label(title, systemImage: icon)
                .symbolVariant(on ? .fill : .none)
        }
        .chip(active: on)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    func set(_ ops: Set<String>, _ token: String?) {
        model.searchText = SearchQuery.replacing(ops, in: model.searchText, with: token)
    }
}

private struct Chip: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        content
            .scaledFont(.callout)
            .menuStyle(.button)   // drawn by SwiftUI, so its text follows the app's text size (AppKit pop-ups don't)
            .buttonStyle(ChipStyle(active: active))
            .menuIndicator(.hidden)
            .fixedSize()
    }
}

/// The chip's padding and capsule are part of the button, so a click anywhere on the capsule counts; as padding
/// around a plain button, clicks near the edge fell through. Text stays primary: accent text on the accent tint
/// was hard to read, and the tint plus the checkmark already say "on".
private struct ChipStyle: ButtonStyle {
    let active: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.xs)
            .foregroundStyle(Color.primary)
            .contentShape(Capsule())
            .glassChip(active: active)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

extension View {
    func chip(active: Bool) -> some View { modifier(Chip(active: active)) }
}

/// A menu's title with its chevron, for menus drawn as plain SwiftUI buttons.
struct MenuLabel: View {
    let title: String
    var icon: String?
    var body: some View {
        HStack(spacing: Space.xs) {
            if let icon { Image(systemName: icon) }
            if !title.isEmpty { Text(title) }
            Image(systemName: "chevron.down").imageScale(.small).fontWeight(.semibold).accessibilityHidden(true)
        }
    }
}

/// People under the Search field while typing `from:`, `to:`, `cc:`, `bcc:`, `person:` or `@`; picking one fills in the word.
struct PeopleSuggestions: View {
    @Environment(AppModel.self) var model

    var body: some View {
        if let c = PeopleCompletion(model.searchText) {
            ForEach(model.people.suggest(c.typed, role: c.role, byName: c.byName, grouped: c.grouped)) { p in
                let n = c.role == .sender ? p.sent : c.role == .recipient ? p.received : p.sent + p.received
                let detail = String(inflecting: "^[\(n) message](inflect: true)") + (p.addresses.isEmpty ? "" : " · " + String(inflecting: "^[\(p.addresses.count) address](inflect: true)"))
                VStack(alignment: .leading, spacing: 0) {
                    Text(p.name.isEmpty ? p.address : p.name).lineLimit(1)
                    Text(p.name.isEmpty ? detail : "\(p.address) · \(detail)").scaledFont(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .searchCompletion(c.completed(with: p))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(p.name.isEmpty ? "\(p.address), \(detail)" : "\(p.name), \(p.address), \(detail)")
            }
        }
    }
}

/// Sheet to name a new saved search or rename an existing one (S-052).
struct SaveSearchSheet: View {
    @Environment(AppModel.self) var model
    let mode: AppModel.SavedSearchSheet
    @State private var name = ""
    @FocusState private var focused: Bool

    private var isRename: Bool { if case .rename = mode { true } else { false } }
    private var querySummary: String {
        switch mode {
        case .save:
            let q = SavedSearch.normalizedQuery(model.searchText)
            return model.selectedLabel.isEmpty ? String(localized: "Query: \(q)") : String(localized: "Query: \(q) · in \(model.selectedLabel)")
        case .rename(let s):
            return s.label.isEmpty ? String(localized: "Query: \(s.query)") : String(localized: "Query: \(s.query) · in \(s.label)")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text(isRename ? "Rename Saved Search" : "Save Search").scaledFont(.headline)
            VStack(alignment: .leading, spacing: Space.xs) {
                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onSubmit(commit)
                Text(querySummary).scaledFont(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack {
                Spacer()
                Button("Cancel") { model.savedSearchSheet = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: commit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(Space.xl)
        .frame(width: 360)
        .onAppear {
            switch mode {
            case .save: name = SavedSearch.normalizedQuery(model.searchText)
            case .rename(let s): name = s.name
            }
            focused = true
        }
    }

    private func commit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        switch mode {
        case .save: model.saveCurrentSearch(named: trimmed)
        case .rename(let s): model.renameSavedSearch(s.id, to: trimmed)
        }
        model.savedSearchSheet = nil
    }
}
