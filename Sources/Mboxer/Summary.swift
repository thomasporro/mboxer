import FoundationModels
import MboxCore
import SwiftUI

/// Summarise (S-108): on this Mac only, with Apple's on-device model. Private Cloud Compute and other models are not used.
enum Summarise {
    static let key = "useAppleIntelligence"   // Settings › General (S-121)

    /// Nil hides Summarise and Ask (macOS before 26, a Mac that can't run Apple Intelligence, or turned off in Settings).
    /// Otherwise whether they can run now, and why not, for the menu title.
    @MainActor static var state: (enabled: Bool, why: String?)? {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true ? device : nil
    }

    /// What this Mac can do, whatever the setting: nil hides the setting too.
    @MainActor static var device: (enabled: Bool, why: String?)? {
        guard #available(macOS 26, *) else { return nil }
        switch SystemLanguageModel.default.availability {
        case .available: return (true, nil)
        case .unavailable(.deviceNotEligible): return nil
        case .unavailable(.appleIntelligenceNotEnabled): return (false, String(localized: "turn on Apple Intelligence in System Settings"))
        case .unavailable(.modelNotReady): return (false, String(localized: "Apple Intelligence is still downloading"))
        case .unavailable: return (false, String(localized: "Apple Intelligence isn't available"))
        }
    }

    @MainActor static func title(_ name: String.LocalizationValue) -> String? {
        let name = String(localized: name)
        return state.map { s in s.why.map { "\(name) (\($0))" } ?? name }
    }

    static let refused = String(localized: "This conversation can't be summarised.")
}

@available(macOS 26, *)
enum Summariser {
    static let instructions = """
        You summarise an email conversation for the person who received it. Write two to four short sentences in the \
        language of the emails: who wants what, what was decided, dates and amounts. No preamble, no bullet points.
        """

    /// The summary as it grows. Long conversations are summarised in parts that fit the model, then merged.
    static func stream(_ emails: [String]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task.detached {   // not on the main actor: the first session loads the model synchronously
                do {
                    let model = SystemLanguageModel.default
                    let budget = model.contextSize - 1_200   // instructions and the answer
                    var texts = emails, tokens: [Int] = []
                    for (i, t) in texts.enumerated() {
                        var n = try await count(t, model)
                        if n > budget {   // one very long email: keep its start
                            texts[i] = String(t.prefix(t.count * budget / n))
                            n = budget
                        }
                        tokens.append(n)
                    }
                    let parts = SummaryText.chunks(tokens: tokens, budget: budget)
                    var prompt = texts.joined(separator: "\n\n")
                    if parts.count > 1 {
                        var notes: [String] = []
                        for p in parts {
                            try Task.checkCancellation()
                            let r = try await LanguageModelSession(instructions: instructions).respond(to: texts[p].joined(separator: "\n\n"))
                            notes.append(r.content)
                        }
                        prompt = "These summarise consecutive parts of one conversation, oldest first. Merge them into one summary:\n\n"
                            + notes.joined(separator: "\n\n")
                    }
                    for try await s in LanguageModelSession(instructions: instructions).streamResponse(to: prompt) {
                        continuation.yield(s.content)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func count(_ text: String, _ model: SystemLanguageModel) async throws -> Int {
        if #available(macOS 26.4, *) { return try await model.tokenCount(for: text) }
        return text.utf8.count / 3 + 1   // shortcut: rough count before macOS 26.4, which has no token counter
    }

    static func message(for error: Error, refused: String = Summarise.refused) -> String {
        if case LanguageModelSession.GenerationError.guardrailViolation = error { return refused }
        if case LanguageModelSession.GenerationError.refusal = error { return refused }
        return String(localized: "Couldn't summarise: \(error.localizedDescription)")
    }
}

/// In the conversation's header, under its title (S-118): the summary as it streams in, or why there is none.
struct SummaryPanel: View {
    @Environment(AppModel.self) var model
    let summary: AppModel.Summary

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                Label("Summary", systemImage: "text.append").scaledFont(.subheadline, weight: .semibold).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button { model.closeSummary() } label: { Image(systemName: "xmark").imageScale(.small) }
                    .buttonStyle(.borderless)
                    .help("Close the summary")
                    .accessibilityLabel("Close Summary")
            }
            if let e = summary.error {
                Text(e).foregroundStyle(.secondary)
            } else if summary.text.isEmpty {
                HStack(spacing: Space.sm) { ProgressView().controlSize(.small); Text("Summarising on this Mac…").foregroundStyle(.secondary) }
            } else {
                Text(summary.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .lineLimit(8)
            }
        }
        .scaledFont(.callout)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Summary")
    }
}
