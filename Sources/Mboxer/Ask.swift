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
        askTask = Task { await runAsk(question, nil, \.ask) }
    }

    /// Ask about one conversation (S-122): answers from its emails only, with no search, in its header.
    func askConversation(_ question: String, ids: [Int]) {
        guard #available(macOS 26, *) else { return }
        threadAskTask?.cancel()
        threadAsk = Ask(question: question, busy: true)
        threadAskTask = Task { await runAsk(question, ids, \.threadAsk) }
    }

    func openThreadAsk(_ key: Int) {
        if threadAskKey != key { closeThreadAsk() }
        threadAskKey = key
    }

    /// Closing it, or showing another conversation, stops an answer still being written.
    func closeThreadAsk() {
        threadAskTask?.cancel()
        threadAsk = Ask()
        threadAskKey = nil
    }

    /// `scope`: answer from these emails only, with no search. `out`: where the answer streams.
    @available(macOS 26, *)
    private func runAsk(_ question: String, _ scope: [Int]?, _ out: ReferenceWritableKeyPath<AppModel, Ask>) async {
        do {
            var query = "", sources: [AskSource]
            if let scope {
                sources = await self.sources(of: scope)
            } else {
                let f = try await Self.plan(question)
                var filter = AskFilter(people: f.people, words: f.words, after: f.after, before: f.before, hasAttachment: f.hasAttachment)
                sources = filter.isUseful ? await search(forAsk: filter.query) : []
                while sources.isEmpty, let r = filter.relaxed {
                    filter = r
                    sources = await search(forAsk: r.query)
                }
                query = filter.query
            }
            guard !Task.isCancelled, self[keyPath: out].question == question else { return }
            self[keyPath: out].query = query
            self[keyPath: out].sources = sources
            guard !sources.isEmpty else {
                self[keyPath: out].answer = String(localized: "No emails match. Try other words, or search by hand.")
                self[keyPath: out].busy = false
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
                guard self[keyPath: out].question == question else { return }
                self[keyPath: out].answer = snap.content
            }
            self[keyPath: out].busy = false
        } catch is CancellationError {
        } catch {
            guard self[keyPath: out].question == question else { return }
            self[keyPath: out].error = Summariser.message(for: error, refused: String(localized: "This question can't be answered."))
            self[keyPath: out].busy = false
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

}
