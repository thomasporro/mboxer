import FoundationModels
import MboxCore
import SwiftUI

/// What the model fills in from a question (S-109); `AskFilter` turns it into an ordinary search.
@available(macOS 26, *)
@Generable
struct MailFilter {
    @Guide(description: "Names or email addresses of the people or companies the emails are from or to written in the question itself. Never invent names. Usually empty.")
    var people: [String]
    @Guide(description: "Two to six words the emails themselves would contain, in Italian and in English (e.g. fattura, invoice). Never empty. No names or dates.")
    var words: [String]
    @Guide(description: "Earliest date as YYYY-MM-DD, only when the question names a period (a year, a month, last summer). Otherwise empty.")
    var after: String
    @Guide(description: "Latest date as YYYY-MM-DD, only when the question names a period. Otherwise empty.")
    var before: String
    @Guide(description: "True if the question is about attachments, files, photos or documents")
    var hasAttachment: Bool
}

extension AppModel {
    /// Ask: the question becomes a search (shown, so it can be checked and run), the search runs here, and the model
    /// answers from the 20 newest matches only, citing them. On this Mac only.
    func askQuestion(_ question: String) {
        guard #available(macOS 26, *) else { return }
        askTask?.cancel()
        ask = Ask(question: question, busy: true)
        askTask = Task { await runAsk(question) }
    }

    @available(macOS 26, *)
    private func runAsk(_ question: String) async {
        do {
            let f = try await Self.plan(question)
            var filter = AskFilter(people: f.people, words: f.words, after: f.after, before: f.before, hasAttachment: f.hasAttachment)
            var sources = filter.isUseful ? await search(forAsk: filter.query) : []
            while sources.isEmpty, let r = filter.relaxed {
                filter = r
                sources = await search(forAsk: r.query)
            }
            guard !Task.isCancelled, ask.question == question else { return }
            ask.query = filter.query
            ask.sources = sources
            guard !sources.isEmpty else {
                ask.answer = "No emails match. Try other words, or search by hand."
                ask.busy = false
                return
            }
            let list = sources.enumerated().map { i, s in
                "[\(i + 1)] \(s.date.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? ""), \(s.from): \(s.subject). \(s.snippet)"
            }.joined(separator: "\n")
            let answerer = LanguageModelSession(instructions: """
                Answer a question about the user's emails using only the emails listed. One to three sentences, in the \
                language of the question. Cite the emails you used like [2]. If they don't answer it, say so.
                """)
            for try await snap in answerer.streamResponse(to: "Question: \(question)\n\nEmails, newest first:\n\(list)") {
                guard ask.question == question else { return }
                ask.answer = snap.content
            }
            ask.busy = false
        } catch is CancellationError {
        } catch {
            guard ask.question == question else { return }
            ask.error = Summariser.message(for: error, refused: "This question can't be answered.")
            ask.busy = false
        }
    }

    /// The question as a filter. Nonisolated: the first session loads the model synchronously (a 180 ms stall on main).
    @available(macOS 26, *)
    nonisolated static func plan(_ question: String) async throws -> MailFilter {
        let today = Date().formatted(.iso8601.year().month().day())
        let planner = LanguageModelSession(instructions: """
            Turn a question about the user's own email archive into a search. Today is \(today). "Last", "latest" or \
            "next" are not periods: leave the dates empty for them, and for questions about the most recent email. \
            Words must be ones the emails would contain.
            """)
        return try await planner.respond(to: question, generating: MailFilter.self).content
    }

    /// A cited email: shown in the list with the search that found it.
    func openAskSource(_ id: Int) {
        searchText = ask.query
        showAsk = false
        Task {
            await filtersSettled()
            selection = [id]
        }
    }
}

struct AskSheet: View {
    @Environment(AppModel.self) var model
    @State private var question = ""

    var body: some View {
        let ask = model.ask
        VStack(alignment: .leading, spacing: Space.md) {
            Text("Ask About Your Mail").scaledFont(.headline)
            TextField("Question", text: $question, prompt: Text("When did the plumber send the quote?"))
                .onSubmit(send)
            if !ask.query.isEmpty {
                HStack(spacing: Space.sm) {
                    Text("Searched for").foregroundStyle(.secondary)
                    Text(ask.query).monospaced().textSelection(.enabled).lineLimit(2)
                    Spacer(minLength: 0)
                    Button("Show These Emails") { model.searchText = ask.query; model.showAsk = false }
                        .help("Run this search in the message list")
                }
                .scaledFont(.callout)
            }
            if let e = ask.error {
                Text(e).foregroundStyle(.secondary)
            } else if ask.busy && ask.answer.isEmpty {
                HStack(spacing: Space.sm) { ProgressView().controlSize(.small); Text("Searching and reading on this Mac…").foregroundStyle(.secondary) }
            } else if !ask.answer.isEmpty {
                Text(ask.answer).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if !ask.sources.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(Array(ask.sources.enumerated()), id: \.element.id) { i, s in
                            Button { model.openAskSource(s.id) } label: {
                                HStack(spacing: Space.sm) {
                                    Text("[\(i + 1)]").monospacedDigit().foregroundStyle(.secondary)
                                    Text(s.from).lineLimit(1)
                                    Text(s.subject).foregroundStyle(.secondary).lineLimit(1)
                                    Spacer(minLength: Space.sm)
                                    Text(Fmt.smart(s.date)).foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Open this email")
                        }
                    }
                }
                .frame(maxHeight: 200)
                .scaledFont(.callout)
            }
            HStack {
                Text("Answers come from Apple Intelligence on this Mac and can be wrong.").scaledFont(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { model.askTask?.cancel(); model.showAsk = false }.keyboardShortcut(.cancelAction)
                Button("Ask") { send() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty || ask.busy)
            }
        }
        .padding(Space.lg)
        .frame(width: 600)
        .onAppear { question = model.ask.question }
    }

    private func send() {
        let q = question.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { model.askQuestion(q) }
    }
}
