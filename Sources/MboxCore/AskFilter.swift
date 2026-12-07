import Foundation

/// The search a question is turned into (S-109), as an ordinary query the user can read and run.
public struct AskFilter: Equatable, Sendable {
    public var people: [String]
    public var words: [String]
    public var after: String     // YYYY-MM-DD, or empty
    public var before: String
    public var hasAttachment: Bool

    public init(people: [String] = [], words: [String] = [], after: String = "", before: String = "", hasAttachment: Bool = false) {
        (self.people, self.words, self.after, self.before, self.hasAttachment) = (people, words, after, before, hasAttachment)
    }

    /// `person:"Mario Rossi" (fattura OR preventivo) after:2024/01/01 has:attachment`. Any of the words may match;
    /// a date that isn't YYYY-MM-DD is left out.
    public var query: String {
        func quoted(_ s: String) -> String {
            let t = s.replacingOccurrences(of: "\"", with: "").trimmingCharacters(in: .whitespaces)
            return t.contains(" ") ? "\"\(t)\"" : t
        }
        var parts = people.map(quoted).filter { !$0.isEmpty }.map { "person:" + $0 }
        let w = words.map(quoted).filter { !$0.isEmpty && !$0.contains(":") }
        if !w.isEmpty { parts.append(w.joined(separator: " OR ")) }
        for (op, d) in [("after", after), ("before", before)] {
            let digits = d.split(separator: "-")
            if digits.count == 3, digits.allSatisfy({ $0.allSatisfy(\.isNumber) }) { parts.append("\(op):" + digits.joined(separator: "/")) }
        }
        if hasAttachment { parts.append("has:attachment") }
        return parts.joined(separator: " ")
    }

    /// Fewer conditions, for when the full filter finds nothing: drop the dates, then "has attachment", then the words.
    public var relaxed: AskFilter? {
        var r = self
        if !after.isEmpty || !before.isEmpty { (r.after, r.before) = ("", "") }
        else if hasAttachment, !words.isEmpty || !people.isEmpty { r.hasAttachment = false }
        else if !words.isEmpty, !people.isEmpty { r.words = [] }
        else { return nil }
        return r.isUseful ? r : nil
    }

    /// Only dates or "has attachment" would list mail at random: a search needs people or words.
    public var isUseful: Bool { !people.isEmpty || !words.isEmpty }
}
