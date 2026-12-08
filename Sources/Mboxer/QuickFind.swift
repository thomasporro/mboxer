import MboxCore
import SwiftUI

/// Quick Find (⌘K, S-117): one box over the window to open an email, search, or ask Apple Intelligence. ↑ and ↓ pick a
/// row, Return runs it, Escape closes. Its state lives here, not on AppModel, so typing doesn't redraw the list and reader.
@MainActor @Observable
final class QuickFind {
    /// `person`: a suggestion for the `@`, `from:`, `to:`… word being typed, and the text once it is picked (S-127).
    enum Row: Hashable { case email(Int), search, ask, showAnswerEmails, source(Int), person(Person.ID, String) }

    var shown = false
    var text = ""
    var highlight = 0
    /// Showing Ask's answer for `text` instead of the matches.
    var asking = false
    /// Opened from Ask About Your Mail… (⌃⌘A): Ask comes first.
    var preferAsk = false
    private(set) var emails: [AppModel.AskSource] = []
    private(set) var searching = false
    /// What Search runs for `text`: its words as filters (S-123).
    private(set) var query = ""
    /// The list row an email was opened on, and the words to mark in the reader while it stays selected (S-126).
    var opened: (row: Int, query: String)?

    /// Words to highlight in the reader for this selection, as a query (`highlightTerms` keeps only the plain words).
    func marks(for selection: Set<Int>) -> String {
        guard let opened, selection == [opened.row] else { return "" }
        return opened.query
    }
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Mailbox-wide only: a conversation asks in its own header (S-122).
    func show(ask: Bool = false) {
        preferAsk = ask
        highlight = 0
        shown = true
    }

    func close() {
        task?.cancel()
        shown = false
    }

    /// The newest 8 emails matching the text as filters (what Search will run), 120 ms after the last key. People,
    /// dates and attachment words become filters (S-123); with Apple Intelligence, a whole question goes to the planner.
    func textChanged(_ model: AppModel) {
        asking = false
        highlight = 0
        task?.cancel()
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { emails = []; query = ""; searching = false; return }
        query = SearchIntent.parse(q, people: model.people)
        searching = true
        let plan = Summarise.state?.enabled == true && SearchIntent.isQuestion(q)
        task = Task { [weak self, weak model] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let model, var query = self?.query else { return }
            if plan, #available(macOS 26, *), let f = try? await AppModel.plan(q) {
                let filter = AskFilter(people: f.people, words: f.words, after: f.after, before: f.before, hasAttachment: f.hasAttachment)
                if filter.isUseful { query = filter.query }
            }
            guard !Task.isCancelled, let self, self.text.trimmingCharacters(in: .whitespaces) == q else { return }
            self.query = query
            let found = await model.search(forAsk: query, limit: 8, threads: model.groupThreads)
            guard !Task.isCancelled, self.text.trimmingCharacters(in: .whitespaces) == q else { return }
            self.emails = found
            self.searching = false
        }
    }

    func rows(ask: AppModel.Ask, aiOn: Bool, people: People) -> [Row] {
        if asking { return ask.sources.map { .source($0.id) } + (ask.query.isEmpty ? [] : [.showAnswerEmails]) }
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        // people first while a person is being typed, as under the Search field (PeopleSuggestions)
        let names: [Row] = PeopleCompletion(text).map { c in
            people.suggest(c.typed, role: c.role, byName: c.byName, grouped: c.grouped, limit: 5).map { .person($0.id, c.completed(with: $0)) }
        } ?? []
        let actions: [Row] = aiOn ? (emails.isEmpty || preferAsk ? [.ask, .search] : [.search, .ask]) : [.search]
        return names + (preferAsk ? actions + emails.map { .email($0.id) } : emails.map { .email($0.id) } + actions)
    }
}

extension AppModel {
    /// Opens one email in the reader. The list keeps its search unless the email isn't in it; then it shows All Messages.
    /// `mark`: the words searched, highlighted in the reader while this email stays selected (S-126).
    func openEmail(_ id: Int, mark: String = "") {
        quickFind.close()
        quickFind.opened = nil
        page = .mail
        if !(selectedLabel.isEmpty && searchText.isEmpty && selectedYear == nil), !filtered.contains(where: { $0.id == id || groupThreads && $0.thread == meta(id)?.thread }) {
            selectedLabel = ""
            selectedYear = nil
            searchText = ""
            Task {
                await filtersSettled()
                selection = [listRow(for: id)]
                listReveal = selection.first
                if !mark.isEmpty { quickFind.opened = (selection.first!, mark) }
            }
        } else {
            selection = [listRow(for: id)]
            listReveal = selection.first
            if !mark.isEmpty { quickFind.opened = (selection.first!, mark) }
        }
    }

    /// With conversations grouped, the list has one row per conversation: select that row, so the list shows it (S-125).
    private func listRow(for id: Int) -> Int {
        guard groupThreads, let t = meta(id)?.thread else { return id }
        return filtered.first { $0.thread == t }?.id ?? id
    }

    func run(_ row: QuickFind.Row) {
        let q = quickFind.text.trimmingCharacters(in: .whitespaces)
        switch row {
        case .person(_, let completed):   // fill in the name and keep typing
            quickFind.text = completed
            quickFind.highlight = 0
        case .email(let id): openEmail(id, mark: quickFind.query.isEmpty ? q : quickFind.query)
        case .source(let id): openEmail(id)
        case .search:
            quickFind.close()
            page = .mail
            searchText = quickFind.query.isEmpty ? q : quickFind.query
        case .ask:
            quickFind.asking = true
            quickFind.highlight = 0
            askQuestion(q)
        case .showAnswerEmails:
            quickFind.close()
            page = .mail
            searchText = ask.query
        }
    }
}

struct QuickFindPanel: View {
    @Environment(AppModel.self) var model
    @AppStorage(Summarise.key) private var useAI = true   // read in body, so turning it off in Settings redraws (S-121)
    @FocusState private var focused: Bool
    @State private var listHeight: CGFloat = 0

    var body: some View {
        @Bindable var c = model.quickFind
        let aiOn = useAI && Summarise.state?.enabled == true
        let rows = c.rows(ask: model.ask, aiOn: aiOn, people: model.people)
        VStack(spacing: 0) {
            HStack(spacing: Space.md) {
                Image(systemName: c.asking ? "sparkles" : "magnifyingglass")
                    .font(.title2).foregroundStyle(.secondary).frame(width: Space.xxl)
                TextField("Quick Find", text: $c.text, prompt: Text(placeholder(aiOn)))
                    .textFieldStyle(.plain)
                    .font(.title2)
                    .focused($focused)
                    .onChange(of: c.text) { c.textChanged(model) }
                    .onKeyPress(.downArrow) { c.highlight = min(c.highlight + 1, max(rows.count - 1, 0)); return .handled }
                    .onKeyPress(.upArrow) { c.highlight = max(c.highlight - 1, 0); return .handled }
                    .onKeyPress(.tab) {   // Tab fills in the highlighted person, like the Search field's suggestions
                        guard rows.indices.contains(c.highlight), case .person = rows[c.highlight] else { return .ignored }
                        model.run(rows[c.highlight])
                        return .handled
                    }
                    .onSubmit { if rows.indices.contains(c.highlight) { model.run(rows[c.highlight]) } }
                    .onExitCommand { c.close() }
                if c.searching || (c.asking && model.ask.busy) { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            if c.asking || !rows.isEmpty {
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            if c.asking { answer }
                            ForEach(Array(rows.enumerated()), id: \.element) { i, row in
                                Button { model.run(row) } label: { label(row, index: i, highlighted: i == c.highlight) }
                                    .buttonStyle(.plain)
                                    .id(i)
                            }
                        }
                        .padding(Space.sm)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: min(listHeight, 420))   // as tall as the rows, then scrolls
                    .onChange(of: c.highlight) { _, i in proxy.scrollTo(i) }
                }
            }
            if aiOn && (c.asking || rows.contains(.ask)) {
                Divider()
                Text("Answers come from Apple Intelligence on this Mac and can be wrong.")
                    .scaledFont(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Space.lg).padding(.vertical, Space.sm)
            }
        }
        .frame(width: 640)
        .modifier(PanelGlass())
        .padding(.top, 96)   // grid: ok where Spotlight sits, below the toolbar
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background { Color.black.opacity(0.06).ignoresSafeArea().onTapGesture { c.close() } }
        .onAppear { focused = true }
    }

    private func placeholder(_ aiOn: Bool) -> String {
        return aiOn ? String(localized: "Find an email, or ask about your mail") : String(localized: "Find an email")
    }

    @ViewBuilder private var answer: some View {
        let ask = model.ask
        VStack(alignment: .leading, spacing: Space.sm) {
            if let e = ask.error {
                Text(e).foregroundStyle(.secondary)
            } else if ask.answer.isEmpty {
                Text(ask.busy ? "Searching and reading on this Mac…" : " ").foregroundStyle(.secondary)
            } else {
                Text(ask.answer).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if !ask.query.isEmpty {
                HStack(spacing: Space.xs) {
                    Text("Searched for").foregroundStyle(.secondary)
                    Text(ask.query).monospaced().foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                .scaledFont(.caption)
            }
        }
        .scaledFont(.body)
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
    }

    private func label(_ row: QuickFind.Row, index: Int, highlighted: Bool) -> some View {
        let q = model.quickFind.text.trimmingCharacters(in: .whitespaces)
        let ask = model.ask
        let mail = (model.quickFind.emails + ask.sources)
        return HStack(spacing: Space.md) {
            switch row {
            case .person(let id, _):
                let p = model.people.find(id)
                Image(systemName: "person.crop.circle").frame(width: Space.xxl)
                VStack(alignment: .leading, spacing: 0) {
                    Text(p.map { $0.name.isEmpty ? $0.address : $0.name } ?? "").lineLimit(1)
                    Text(p.map { $0.addresses.isEmpty ? $0.address : "\($0.addresses.count) addresses" } ?? "")
                        .scaledFont(.caption).opacity(0.7).lineLimit(1)
                }
                Spacer(minLength: Space.sm)
                Text(p.map { String(inflecting: "^[\($0.messages) message](inflect: true)") } ?? "").scaledFont(.caption).opacity(0.7)
            case .email(let id), .source(let id):
                let s = mail.first { $0.id == id }
                // grouped list: the row stands for its conversation (S-125)
                let threads = model.groupThreads && { if case .email = row { true } else { false } }() ? model.meta(id).map(model.threadCount) ?? 1 : 1
                if case .source = row, let n = ask.sources.firstIndex(where: { $0.id == id }) {
                    Text("\(n + 1)").monospacedDigit().font(.caption.bold()).frame(width: Space.xxl)
                } else {
                    Image(systemName: threads > 1 ? "bubble.left.and.bubble.right" : "envelope").frame(width: Space.xxl)
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: Space.xs) {
                        Text(s?.subject.isEmpty == false ? s!.subject : String(localized: "(no subject)")).lineLimit(1)
                        ThreadBadge(n: threads)
                    }
                    Text(s?.from ?? "").scaledFont(.caption).opacity(0.7).lineLimit(1)
                }
                Spacer(minLength: Space.sm)
                Text(Fmt.smart(s?.date)).scaledFont(.caption).opacity(0.7)
            case .search:
                Image(systemName: "magnifyingglass").frame(width: Space.xxl)
                let runs = model.quickFind.query
                if runs.isEmpty || runs == q {
                    Text("Search for “\(q)”").lineLimit(1)
                } else {
                    (Text("Search ") + Text(runs).monospaced()).lineLimit(1).truncationMode(.middle).help(runs)
                }
                Spacer(minLength: Space.sm)
                Text("Show matches in the list").scaledFont(.caption).opacity(0.7)
            case .ask:
                Image(systemName: "sparkles").frame(width: Space.xxl)
                Text("Ask “\(q)”").lineLimit(1)
                Spacer(minLength: Space.sm)
                Text("Apple Intelligence").scaledFont(.caption).opacity(0.7)
            case .showAnswerEmails:
                Image(systemName: "line.3.horizontal.decrease").frame(width: Space.xxl)
                Text("Show These Emails").lineLimit(1)
                Spacer(minLength: Space.sm)
                Text("Run the search in the list").scaledFont(.caption).opacity(0.7)
            }
        }
        .scaledFont(.body)
        .foregroundStyle(highlighted ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.sm)
        .background(highlighted ? Palette.accent : .clear, in: RoundedRectangle(cornerRadius: Space.sm, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// Liquid Glass on macOS 26, a material before.
private struct PanelGlass: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Space.xxl, style: .continuous)
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: shape).shadow(color: .black.opacity(0.25), radius: Space.xxl, y: Space.sm)
        } else {
            content.background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.separator))
                .shadow(color: .black.opacity(0.25), radius: Space.xxl, y: Space.sm)
        }
    }
}
