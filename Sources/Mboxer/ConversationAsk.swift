import SwiftUI

/// In the conversation's header, under the summary (S-122): a question about these emails only, its answer as it
/// streams in, and the emails it cites. Clicking a source scrolls the page to that email.
struct ConversationAskPanel: View {
    @Environment(AppModel.self) var model
    let ids: [Int]
    let onSource: (Int) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let ask = model.threadAsk
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.xs) {
                Label("Ask", systemImage: "sparkles").scaledFont(.subheadline, weight: .semibold).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button { model.closeThreadAsk() } label: { Image(systemName: "xmark").imageScale(.small) }
                    .buttonStyle(.borderless)
                    .help("Close the question")
                    .accessibilityLabel("Close Ask")
            }
            TextField("Question", text: $text, prompt: Text(ids.count == 1 ? "Ask about this email" : "Ask about this conversation"))
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit {
                    let q = text.trimmingCharacters(in: .whitespaces)
                    if !q.isEmpty { model.askConversation(q, ids: ids) }
                }
                .onExitCommand { model.closeThreadAsk() }
            if !ask.question.isEmpty {
                if let e = ask.error {
                    Text(e).foregroundStyle(.secondary)
                } else if ask.answer.isEmpty {
                    HStack(spacing: Space.sm) { ProgressView().controlSize(.small); Text("Reading on this Mac…").foregroundStyle(.secondary) }
                } else {
                    Text(ask.answer).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                let cited = Self.cited(ask.answer, count: ask.sources.count)
                if !cited.isEmpty {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(cited, id: \.self) { n in
                            let s = ask.sources[n - 1]
                            Button { onSource(s.id) } label: {
                                Text(verbatim: "[\(n)] ").monospacedDigit().foregroundStyle(.secondary)
                                    + Text(s.from) + Text(" · " + Fmt.smart(s.date)).foregroundStyle(.secondary)
                            }
                            .buttonStyle(.link)
                            .lineLimit(1)
                            .help("Show this email in the conversation")
                        }
                    }
                    .scaledFont(.caption)
                }
            }
        }
        .scaledFont(.callout)
        .onAppear { text = ask.question; focused = ask.question.isEmpty }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Ask about this conversation")
    }

    /// The source numbers the answer cites, like [2], in order, each once.
    static func cited(_ answer: String, count: Int) -> [Int] {
        var seen: [Int] = []
        for m in answer.matches(of: #/\[(\d+)\]/#) {
            if let n = Int(m.1), (1...count).contains(n), !seen.contains(n) { seen.append(n) }
        }
        return seen
    }
}
