import CryptoKit
import Foundation
import Security

/// Checks an email's DKIM signatures again (RFC 6376, ed25519 from RFC 8463), given the key the signer publishes in DNS
/// (S-124). No network here: the app looks the key up and passes the TXT record in.
public enum DKIM {
    public struct Signature: Sendable {
        public let domain, selector, algorithm: String
        let headerRelaxed, bodyRelaxed: Bool
        let signedHeaders: [String]
        let bodyHash, signature: Data
        let bodyLength: Int?
        let field: String   // the DKIM-Signature field as in the email, for the header hash
        /// Where the signer publishes its key.
        public var keyName: String { "\(selector)._domainkey.\(domain)" }
    }

    public enum Result: Equatable, Sendable {
        case valid
        case bodyChanged          // the body hash doesn't match
        case signatureMismatch    // the headers or the key don't match the signature
        case keyRetired           // no key at the selector any more, or an empty p=
        case unsupported(String)  // algorithm or key type this check can't verify
    }

    /// The email's signatures, in header order. Bare LF line ends (mbox files) count as CRLF.
    public static func signatures(_ raw: Data) -> [Signature] {
        let (fields, _) = split(raw)
        return fields.compactMap { f in
            guard f.name.caseInsensitiveCompare("DKIM-Signature") == .orderedSame else { return nil }
            return parse(f.text)
        }
    }

    /// Verifies one signature against the TXT record at `sig.keyName` (nil or empty: none published).
    public static func verify(_ raw: Data, _ sig: Signature, key record: String?) -> Result {
        let (fields, body) = split(raw)
        // body hash first: a change in the body says more than a failed signature
        var canon = canonicalBody(body, relaxed: sig.bodyRelaxed)
        if let l = sig.bodyLength, l < canon.count { canon = Array(canon.prefix(l)) }
        guard Data(SHA256.hash(data: canon)) == sig.bodyHash || sig.algorithm == "rsa-sha1" && Data(Insecure.SHA1.hash(data: canon)) == sig.bodyHash
        else { return .bodyChanged }
        guard let record, !record.isEmpty else { return .keyRetired }
        let tags = tagList(record)
        guard let p = tags["p"], !p.isEmpty else { return .keyRetired }
        guard let keyData = Data(base64Encoded: p.filter { !$0.isWhitespace }) else { return .signatureMismatch }
        let signed = headerData(fields, sig)
        switch (sig.algorithm, tags["k"] ?? "rsa") {
        case ("rsa-sha256", "rsa"), ("rsa-sha1", "rsa"):
            guard let der = pkcs1(keyData),
                  let key = SecKeyCreateWithData(der as CFData, [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil)
            else { return .signatureMismatch }
            let alg: SecKeyAlgorithm = sig.algorithm == "rsa-sha1" ? .rsaSignatureMessagePKCS1v15SHA1 : .rsaSignatureMessagePKCS1v15SHA256
            return SecKeyVerifySignature(key, alg, signed as CFData, sig.signature as CFData, nil) ? .valid : .signatureMismatch
        case ("ed25519-sha256", "ed25519"):
            guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else { return .signatureMismatch }
            return key.isValidSignature(sig.signature, for: Data(SHA256.hash(data: signed))) ? .valid : .signatureMismatch
        case (let a, let k):
            return .unsupported(a.hasPrefix(k) ? a : "\(a) with a \(k) key")
        }
    }

    /// The domain's DMARC policy ("none", "quarantine", "reject") from its `_dmarc` TXT record.
    public static func dmarcPolicy(_ record: String?) -> String? {
        guard let record, record.lowercased().hasPrefix("v=dmarc1") else { return nil }
        return tagList(record)["p"]?.lowercased()
    }

    // MARK: parsing

    struct Field { let name: String; let text: String; let bytes: [UInt8] }   // bytes: the whole field with its CRLF

    /// Header fields and the body, with every line ending as CRLF.
    static func split(_ raw: Data) -> ([Field], [UInt8]) {
        var b: [UInt8] = []
        b.reserveCapacity(raw.count + raw.count / 40)
        var prev: UInt8 = 0
        for c in raw {
            if c == 10, prev != 13 { b.append(13) }
            b.append(c)
            prev = c
        }
        var fields: [Field] = [], i = 0, start = 0
        func close(_ end: Int) {
            guard end > start else { return }
            let bytes = Array(b[start ..< end])
            let text = String(decoding: bytes, as: UTF8.self)
            let name = text.prefix { $0 != ":" }.trimmingCharacters(in: .whitespaces)
            fields.append(Field(name: name, text: text, bytes: bytes))
        }
        while i + 1 < b.count {
            guard b[i] == 13, b[i + 1] == 10 else { i += 1; continue }
            let next = i + 2
            if next >= b.count || b[next] == 13 {   // blank line: the body starts after it
                close(next)
                return (fields, next + 2 <= b.count ? Array(b[(next + 2)...]) : [])
            }
            if b[next] != 32 && b[next] != 9 { close(next); start = next }   // not a continuation line
            i = next
        }
        close(b.count)
        return (fields, [])
    }

    static func tagList(_ s: String) -> [String: String] {
        var out: [String: String] = [:]
        for part in s.split(separator: ";") {
            guard let eq = part.firstIndex(of: "=") else { continue }
            let k = part[..<eq].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            out[k] = part[part.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return out
    }

    static func parse(_ field: String) -> Signature? {
        guard let colon = field.firstIndex(of: ":") else { return nil }
        let t = tagList(String(field[field.index(after: colon)...]))
        func b64(_ s: String?) -> Data? { s.flatMap { Data(base64Encoded: $0.filter { !$0.isWhitespace }) } }
        guard let d = t["d"], let s = t["s"], let a = t["a"]?.lowercased(), let h = t["h"],
              let bh = b64(t["bh"]), let sig = b64(t["b"]) else { return nil }
        let c = (t["c"] ?? "simple/simple").lowercased().split(separator: "/")
        return Signature(domain: d.lowercased(), selector: s, algorithm: a,
                         headerRelaxed: c.first == "relaxed", bodyRelaxed: c.count > 1 && c[1] == "relaxed",
                         signedHeaders: h.split(separator: ":").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() },
                         bodyHash: bh, signature: sig, bodyLength: t["l"].flatMap { Int($0) }, field: field)
    }

    // MARK: canonicalisation

    static func isWSP(_ c: UInt8) -> Bool { c == 32 || c == 9 }

    static func canonicalBody(_ body: [UInt8], relaxed: Bool) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(body.count)
        if relaxed {
            var i = 0, line: [UInt8] = []
            func flush() {   // a line without trailing space, runs of space as one
                while let l = line.last, isWSP(l) { line.removeLast() }
                out += line
                out += [13, 10]
                line.removeAll(keepingCapacity: true)
            }
            while i < body.count {
                if body[i] == 13, i + 1 < body.count, body[i + 1] == 10 { flush(); i += 2; continue }
                if isWSP(body[i]) {
                    if line.last != 32 { line.append(32) }
                } else { line.append(body[i]) }
                i += 1
            }
            if !line.isEmpty { flush() }
        } else {
            out = body
            if !(out.count >= 2 && out[out.count - 2] == 13 && out[out.count - 1] == 10) { out += [13, 10] }
        }
        while out.count >= 4, out[(out.count - 4)...].elementsEqual([13, 10, 13, 10]) { out.removeLast(2) }   // trailing empty lines
        if relaxed, out == [13, 10] { return [] }
        return out
    }

    static func relaxedHeader(_ text: String) -> String {
        let colon = text.firstIndex(of: ":")!
        let name = text[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
        var value = "", space = false
        for ch in text[text.index(after: colon)...] where ch != "\r" && ch != "\n" && ch != "\r\n" {
            if ch == " " || ch == "\t" { space = true; continue }
            if space, !value.isEmpty { value.append(" ") }
            space = false
            value.append(ch)
        }
        return name + ":" + value + "\r\n"
    }

    /// The signed header fields, bottom-up per name, then this signature's own field with an empty b= and no CRLF.
    static func headerData(_ fields: [Field], _ sig: Signature) -> Data {
        var used = Set<Int>(), out = Data()
        for name in sig.signedHeaders {
            guard let i = fields.indices.reversed().first(where: { !used.contains($0) && fields[$0].name.lowercased() == name }) else { continue }
            used.insert(i)
            out += sig.headerRelaxed ? Data(relaxedHeader(fields[i].text).utf8) : Data(fields[i].bytes)
        }
        // b= emptied in place (not bh=); the rest of the field byte for byte
        let own = sig.field.replacingOccurrences(of: #"(^|;)(\s*b\s*=)[^;]*"#, with: "$1$2",
                                                 options: .regularExpression, range: sig.field.range(of: ":").map { $0.upperBound ..< sig.field.endIndex })
        var canon = sig.headerRelaxed ? relaxedHeader(own) : own
        while canon.hasSuffix("\r\n") { canon.removeLast() }   // "\r\n" is one Character
        out += Data(canon.utf8)
        return out
    }

    // MARK: keys

    /// An RSA public key as PKCS#1, from the SubjectPublicKeyInfo DKIM records publish (or PKCS#1 as is).
    static func pkcs1(_ der: Data) -> Data? {
        let b = [UInt8](der)
        func element(_ at: Int) -> (tag: UInt8, body: Range<Int>)? {
            guard at + 1 < b.count else { return nil }
            var len = Int(b[at + 1]), i = at + 2
            if len & 0x80 != 0 {
                let n = len & 0x7f
                guard n <= 4, i + n <= b.count else { return nil }
                len = b[i ..< i + n].reduce(0) { $0 << 8 | Int($1) }
                i += n
            }
            guard i + len <= b.count else { return nil }
            return (b[at], i ..< i + len)
        }
        guard let top = element(0), top.tag == 0x30, let first = element(top.body.lowerBound) else { return nil }
        if first.tag == 0x02 { return der }   // already PKCS#1: SEQUENCE { INTEGER n, INTEGER e }
        guard first.tag == 0x30, let bits = element(first.body.upperBound), bits.tag == 0x03, bits.body.count > 1 else { return nil }
        return Data(b[(bits.body.lowerBound + 1) ..< bits.body.upperBound])   // past the unused-bits byte
    }
}
