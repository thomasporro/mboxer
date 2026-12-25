import dnssd
import Foundation
import MboxCore

/// Settings › Privacy › Check senders online (S-124): each email shown in the reader has its DKIM signature checked
/// again with the key its signer publishes now, and its domain's DMARC policy read. Only DNS lookups leave the Mac.
enum OnlineCheck {
    static let key = "checkSendersOnline"

    struct Outcome: Sendable { let text: String; let tone: String }   // tone: "ok", "warn" or ""

    /// One per email for the session; DNS answers are cached per name in `DNS`.
    @MainActor private static var done: [MessageKey: Outcome] = [:]

    /// Snapshot page "trust-online": a canned outcome, no network.
    @MainActor static func seed(_ meta: MessageMeta, in file: MboxFile, _ o: Outcome) { done[MessageKey(meta, in: file.url)] = o }

    @MainActor static func check(_ meta: MessageMeta, in file: MboxFile) async -> Outcome {
        let key = MessageKey(meta, in: file.url)
        if let o = done[key] { return o }
        let o = await Task.detached(priority: .userInitiated) { await outcome(file.rawMessage(meta)) }.value
        done[key] = o
        return o
    }

    nonisolated static func outcome(_ raw: Data) async -> Outcome {
        let sigs = DKIM.signatures(raw)
        let fromDomain = ParsedMessage(data: raw, forDisplay: false).root.header("From").map(emailAddress)?
            .split(separator: "@").last.map { $0.lowercased() } ?? ""
        var dmarc = ""
        if !fromDomain.isEmpty {
            // shortcut: falls back to the last two labels, not the public-suffix organisational domain (co.uk); fine for most mail
            let org = fromDomain.split(separator: ".").suffix(2).joined(separator: ".")
            var policy = DKIM.dmarcPolicy(await DNS.txt("_dmarc." + fromDomain)?.first { $0.lowercased().hasPrefix("v=dmarc1") })
            if policy == nil, org != fromDomain {
                policy = DKIM.dmarcPolicy(await DNS.txt("_dmarc." + org)?.first { $0.lowercased().hasPrefix("v=dmarc1") })
            }
            dmarc = policy.map { String(localized: " \(fromDomain)’s DMARC policy: \($0).") } ?? String(localized: " \(fromDomain) publishes no DMARC policy.")
        }
        guard !sigs.isEmpty else { return Outcome(text: String(localized: "Checked online: this email has no DKIM signature to check again.") + dmarc, tone: "") }
        // the signature of the From domain first: it is the one that says who sent it
        let ordered = sigs.sorted { a, _ in a.domain == fromDomain || fromDomain.hasSuffix("." + a.domain) }
        var first: (DKIM.Signature, DKIM.Result?)?
        for sig in ordered {
            guard let records = await DNS.txt(sig.keyName) else {   // no answer in time
                if first == nil { first = (sig, nil) }
                continue
            }
            let r = DKIM.verify(raw, sig, key: records.joined())
            if r == .valid { first = (sig, r); break }
            if first == nil || first?.1 == nil { first = (sig, r) }
        }
        guard let (sig, result) = first else { return Outcome(text: String(localized: "Couldn't check online.") + dmarc, tone: "") }
        switch result {
        case .valid?: return Outcome(text: String(localized: "Checked again online: signature valid (key from \(sig.domain)).") + dmarc, tone: "ok")
        case .keyRetired?: return Outcome(text: String(localized: "Signature no longer checkable: \(sig.domain) retired its key.") + dmarc, tone: "")
        case .bodyChanged?: return Outcome(text: String(localized: "Signature doesn’t match: the text changed after \(sig.domain) signed it.") + dmarc, tone: "warn")
        case .signatureMismatch?: return Outcome(text: String(localized: "Signature doesn’t match \(sig.domain)’s key.") + dmarc, tone: "warn")
        case .unsupported(let a)?: return Outcome(text: String(localized: "Can’t check a \(a) signature.") + dmarc, tone: "")
        case nil: return Outcome(text: String(localized: "Couldn’t check online: no answer from \(sig.domain) in time.") + dmarc, tone: "")
        }
    }
}

/// TXT records over DNS, off the main thread, with a timeout. Cached per name for the session.
enum DNS {
    private final class Cache: @unchecked Sendable {   // guarded by `lock`
        let lock = NSLock()
        var records: [String: [String]] = [:]
    }
    private static let cache = Cache()

    /// The records at `name`: empty when it has none, nil when no answer came in time.
    static func txt(_ name: String, timeout: Double = 3) async -> [String]? {
        if let hit = cache.lock.withLock({ cache.records[name] }) { return hit }
        let r = await Task.detached(priority: .userInitiated) { lookup(name, timeout) }.value
        if let r { cache.lock.withLock { cache.records[name] = r } }
        return r
    }

    private final class Box { var records: [String] = []; var done = false; var missing = false }

    private static func lookup(_ name: String, _ timeout: Double) -> [String]? {
        let box = Box()
        var ref: DNSServiceRef?
        let ctx = Unmanaged.passUnretained(box).toOpaque()
        let err = DNSServiceQueryRecord(&ref, DNSServiceFlags(kDNSServiceFlagsReturnIntermediates), 0, name,
                                        UInt16(kDNSServiceType_TXT), UInt16(kDNSServiceClass_IN), { _, flags, _, code, _, type, _, len, data, _, ctx in
            let box = Unmanaged<Box>.fromOpaque(ctx!).takeUnretainedValue()
            if code == DNSServiceErrorType(kDNSServiceErr_NoSuchRecord) || code == DNSServiceErrorType(kDNSServiceErr_NoSuchName) {
                box.missing = true
            } else if code == DNSServiceErrorType(kDNSServiceErr_NoError), type != UInt16(kDNSServiceType_TXT) {
                return   // a CNAME on the way: the TXT answer follows
            } else if code == DNSServiceErrorType(kDNSServiceErr_NoError), let data {
                // character-strings: a length byte, then that many bytes; one record is their concatenation
                let b = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: Int(len))
                var i = 0, s = [UInt8]()
                while i < b.count { let n = Int(b[i]); s += b[min(i + 1, b.count) ..< min(i + 1 + n, b.count)]; i += 1 + n }
                box.records.append(String(decoding: s, as: UTF8.self))
            }
            if flags & DNSServiceFlags(kDNSServiceFlagsMoreComing) == 0 { box.done = true }
        }, ctx)
        guard err == DNSServiceErrorType(kDNSServiceErr_NoError), let ref else { return nil }
        defer { DNSServiceRefDeallocate(ref) }
        let fd = DNSServiceRefSockFD(ref), deadline = Date().addingTimeInterval(timeout)
        while !box.done {
            let left = Int32(deadline.timeIntervalSinceNow * 1000)
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard left > 0, poll(&p, 1, left) > 0, DNSServiceProcessResult(ref) == DNSServiceErrorType(kDNSServiceErr_NoError) else { return nil }
        }
        return box.missing && box.records.isEmpty ? [] : box.records
    }
}
