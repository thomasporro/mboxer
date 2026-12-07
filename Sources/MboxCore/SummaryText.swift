import Foundation

/// What goes to the on-device model for a conversation summary (S-108): pure text work, unit-tested here.
public enum SummaryText {
    /// One email's own words: quoted history and signature dropped, whitespace collapsed, at most `maxChars`.
    public static func email(from: String, date: Date?, body: String, maxChars: Int = 6_000) -> String {
        var t = Quote.textStart(body).map { String(body[..<$0]) } ?? body
        for sig in ["\n-- \n", "\n--\n"] where t.contains(sig) { t = String(t[..<t.range(of: sig)!.lowerBound]) }
        let words = t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let day = date.map { $0.formatted(date: .abbreviated, time: .omitted) + ", " } ?? ""
        return "\(day)\(from): \(words.prefix(maxChars))"
    }

    /// Consecutive emails grouped into chunks of at most `budget` tokens, oldest first. An email over the budget is a
    /// chunk of its own (the caller trims it).
    public static func chunks(tokens: [Int], budget: Int) -> [Range<Int>] {
        var out: [Range<Int>] = [], start = 0, sum = 0
        for (i, n) in tokens.enumerated() {
            if i > start, sum + n > budget {
                out.append(start ..< i)
                (start, sum) = (i, 0)
            }
            sum += n
        }
        if start < tokens.count { out.append(start ..< tokens.count) }
        return out
    }
}
