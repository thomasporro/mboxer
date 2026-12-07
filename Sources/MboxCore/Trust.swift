import Foundation

/// What the receiving server recorded about an email's sender (S-105) and the servers it passed (S-106), read from the
/// email's own headers. Nothing is checked over the network: these are the results stamped when the mail arrived.
public enum Trust {
    public enum Verdict: Equatable, Sendable {
        /// DMARC or DKIM passed; `signer` is the domain that signed (or the From domain DMARC checked).
        case verified(signer: String)
        /// A check failed: the names of the failed checks, e.g. ["DKIM", "SPF"].
        case notVerified(failed: [String])
    }

    /// One `method=result` of an Authentication-Results header, with its properties (`header.d`, `smtp.mailfrom`, …).
    struct Check: Equatable {
        let method, result: String
        let props: [String: String]
    }

    /// The verdict from the results nearest the archive: the topmost `Authentication-Results`, else the newest
    /// `ARC-Authentication-Results` (highest `i=`). Nil when none was recorded or nothing conclusive passed or failed.
    public static func verdict(_ headers: [Header]) -> Verdict? {
        guard let checks = results(headers) else { return nil }
        func first(_ m: String) -> Check? { checks.first { $0.method == m } }
        let dkimPass = checks.first { $0.method == "dkim" && $0.result == "pass" }
        if let d = first("dmarc"), d.result == "pass" {
            return .verified(signer: dkimPass.flatMap(domain) ?? d.props["header.from"] ?? "")
        }
        if let k = dkimPass { return .verified(signer: domain(k) ?? "") }
        let bad: Set<String> = ["fail", "softfail", "permerror"]
        let failed = [("dmarc", "DMARC"), ("dkim", "DKIM"), ("spf", "SPF")].compactMap { m, name in
            checks.contains { $0.method == m && bad.contains($0.result) } ? name : nil
        }
        return failed.isEmpty ? nil : .notVerified(failed: failed)
    }

    /// SPF, DKIM and DMARC, in that order, each with the result the receiving server recorded ("pass", "fail", "none", …);
    /// a method that ran twice counts as passed when either passed. Empty when no results were recorded (S-116).
    public static func checks(_ headers: [Header]) -> [(name: String, result: String)] {
        guard let all = results(headers) else { return [] }
        return [("spf", "SPF"), ("dkim", "DKIM"), ("dmarc", "DMARC")].compactMap { m, name in
            let runs = all.filter { $0.method == m }
            guard let first = runs.first else { return nil }
            return (name, runs.contains { $0.result == "pass" } ? "pass" : first.result)
        }
    }

    static func domain(_ c: Check) -> String? {
        if let d = c.props["header.d"] { return d.lowercased() }
        if let i = c.props["header.i"], let at = i.lastIndex(of: "@") { return String(i[i.index(after: at)...]).lowercased() }
        return nil
    }

    static func results(_ headers: [Header]) -> [Check]? {
        if let top = headers.first(where: { $0.name.caseInsensitiveCompare("Authentication-Results") == .orderedSame }) {
            return parse(top.value)
        }
        let arc = headers.filter { $0.name.caseInsensitiveCompare("ARC-Authentication-Results") == .orderedSame }
            .max { instance($0.value) < instance($1.value) }
        return arc.map { parse(dropInstance($0.value)) }
    }

    static func instance(_ v: String) -> Int {
        let t = v.trimmingCharacters(in: .whitespaces)
        guard t.lowercased().hasPrefix("i=") else { return 0 }
        return Int(t.dropFirst(2).prefix { $0.isNumber }) ?? 0
    }

    static func dropInstance(_ v: String) -> String {
        instance(v) > 0 ? String(v.drop { $0 != ";" }.dropFirst()) : v
    }

    /// `mx.google.com; dkim=pass header.i=@paypal.com header.s=pp; spf=pass (comment) smtp.mailfrom=x@paypal.com; …`
    static func parse(_ value: String) -> [Check] {
        let clean = stripComments(value)
        return clean.split(separator: ";").dropFirst().compactMap { stmt in   // the first part names the server
            let words = stmt.split(whereSeparator: \.isWhitespace)
            guard let head = words.first, let eq = head.firstIndex(of: "=") else { return nil }
            var props: [String: String] = [:]
            for w in words.dropFirst() {
                guard let e = w.firstIndex(of: "=") else { continue }
                props[w[..<e].lowercased()] = String(w[w.index(after: e)...]).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            }
            return Check(method: head[..<eq].lowercased(), result: head[head.index(after: eq)...].lowercased(), props: props)
        }
    }

    /// Removes `(comments)`, nested ones too.
    static func stripComments(_ s: String) -> String {
        var out = "", depth = 0
        for ch in s {
            if ch == "(" { depth += 1 } else if ch == ")" { depth = max(0, depth - 1) } else if depth == 0 { out.append(ch) }
        }
        return out
    }

    // MARK: route (S-106)

    public struct Hop: Equatable, Sendable {
        public let from, by: String?
        public let date: Date?
        public let tls: Bool
        public let raw: String
        /// Time since the previous hop; negative when the clock runs backwards.
        public var delay: TimeInterval?
        public var isOdd: Bool { (delay ?? 0) > 3600 || (delay ?? 0) < -60 }
    }

    /// `Received:` headers oldest first. A line that can't be read keeps only `raw`.
    public static func route(_ headers: [Header]) -> [Hop] {
        var hops = headers.filter { $0.name.caseInsensitiveCompare("Received") == .orderedSame }.reversed().map { hop($0.value) }
        for i in hops.indices.dropFirst() {
            if let a = hops[i - 1].date, let b = hops[i].date { hops[i].delay = b.timeIntervalSince(a) }
        }
        return hops
    }

    static func hop(_ value: String) -> Hop {
        let raw = value.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
        let semi = raw.lastIndex(of: ";")
        let date = semi.flatMap { MIME.parseDate(String(raw[raw.index(after: $0)...]).trimmingCharacters(in: .whitespaces)) }
        let body = stripComments(semi.map { String(raw[..<$0]) } ?? raw)
        let words = body.split(whereSeparator: \.isWhitespace).map(String.init)
        func after(_ key: String) -> String? {
            words.firstIndex { $0.lowercased() == key }.flatMap { $0 + 1 < words.count ? words[$0 + 1] : nil }
        }
        let with = after("with")?.uppercased() ?? ""
        let tls = with.hasSuffix("S") && with.contains("SMTP") || raw.contains("TLS")   // ESMTPS, SMTPS, (version=TLS1_3 …)
        return Hop(from: after("from"), by: after("by"), date: date, tls: tls, raw: raw)
    }
}
