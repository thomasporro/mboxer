import Foundation
import Testing
@testable import MboxCore

// S-105, S-106: sender checks and route, from the email's own headers (shaped like Gmail's, made-up values).

private func headers(_ raw: String) -> [Header] {
    ParsedMessage(data: Data((raw + "\n\nbody\n").utf8), forDisplay: false).root.headers
}

private let paypal = """
    Received: by 2002:a05:6400:1:b0:1 with SMTP id x;
            Mon, 30 Nov 2026 09:12:03 -0800 (PST)
    ARC-Authentication-Results: i=1; mx.google.com;
           dkim=pass header.i=@old.example header.s=s1;
           spf=pass smtp.mailfrom=old.example
    Authentication-Results: mx.google.com;
           dkim=pass header.i=@paypal.com header.s=pp-dkim1 header.b=Ab12;
           spf=pass (google.com: domain of service@paypal.com designates 1.2.3.4 as permitted sender) smtp.mailfrom=service@paypal.com;
           dmarc=pass (p=REJECT sp=REJECT dis=NONE) header.from=paypal.com
    Received: from mx1.paypal.com (mx1.paypal.com. [1.2.3.4])
            by mx.google.com with ESMTPS id y
            for <me@gmail.com>
            (version=TLS1_3 cipher=TLS_AES_256_GCM_SHA384 bits=256/256);
            Mon, 30 Nov 2026 09:12:01 -0800 (PST)
    Received: from app7.internal.paypal.com (app7 [10.0.0.7]) by mx1.paypal.com with SMTP id z;
            Mon, 30 Nov 2026 07:00:00 -0800
    From: PayPal <service@paypal.com>
    Subject: Receipt
    """

@Test func passingChecksSayWhoSigned() {
    #expect(Trust.verdict(headers(paypal)) == .verified(signer: "paypal.com"))
}

@Test func failingChecksSayWhichFailed() {
    let spoof = """
        Authentication-Results: mx.google.com;
               dkim=fail (body hash did not verify) header.i=@paypa1.biz;
               spf=softfail (google.com: domain of transitioning x@paypal.com does not designate 5.6.7.8) smtp.mailfrom=x@paypal.com;
               dmarc=fail (p=REJECT) header.from=paypal.com
        From: PayPal <service@paypal.com>
        """
    #expect(Trust.verdict(headers(spoof)) == .notVerified(failed: ["DMARC", "DKIM", "SPF"]))
}

@Test func noResultsOrNothingConclusiveShowsNothing() {
    #expect(Trust.verdict(headers("From: a@b.com\nSubject: x")) == nil)
    #expect(Trust.verdict(headers("Authentication-Results: mx.google.com; spf=neutral smtp.mailfrom=a@b.com")) == nil)
    // No Authentication-Results: the newest ARC copy counts.
    let arc = """
        ARC-Authentication-Results: i=1; mx.google.com; dkim=fail header.d=a.com
        ARC-Authentication-Results: i=2; mx.google.com; dkim=pass header.d=lists.example.org
        From: a@a.com
        """
    #expect(Trust.verdict(headers(arc)) == .verified(signer: "lists.example.org"))
}

@Test func routeOldestFirstWithDelaysAndTLS() throws {
    let hops = Trust.route(headers(paypal))
    #expect(hops.count == 3)
    #expect(hops[0].from == "app7.internal.paypal.com" && hops[0].by == "mx1.paypal.com" && !hops[0].tls)
    #expect(hops[1].from == "mx1.paypal.com" && hops[1].by == "mx.google.com" && hops[1].tls)
    #expect(hops[0].delay == nil)
    #expect(hops[1].delay == 2 * 3600 + 12 * 60 + 1 && hops[1].isOdd)   // over two hours inside PayPal: marked
    #expect(hops[2].delay == 2 && !hops[2].isOdd)
    #expect(hops[2].from == nil && hops[2].by == "2002:a05:6400:1:b0:1")
    let odd = Trust.route(headers("Received: garbled line without a date\nFrom: a@b.com"))
    #expect(odd.count == 1 && odd[0].date == nil && odd[0].raw == "garbled line without a date")
    let backwards = Trust.route(headers("""
        Received: from b by c; Mon, 30 Nov 2026 09:00:00 +0000
        Received: from a by b; Mon, 30 Nov 2026 10:00:00 +0000
        """))
    #expect(backwards[1].delay == -3600 && backwards[1].isOdd)
}

// Parsed per message shown in the reader, never during indexing: still, a whole conversation must cost nothing.
@Test func trustParsingIsCheap() {
    let h = headers(paypal)
    let t = Date()
    for _ in 0 ..< 1_000 { _ = Trust.verdict(h); _ = Trust.route(h) }
    #expect(Date().timeIntervalSince(t) < (_isDebugAssertConfiguration() ? 2 : 0.5))   // under 2 ms per email in debug
}

@Test func checksListEachMethodOnceInOrder() {
    let h = headers("Authentication-Results: mx.google.com; dmarc=fail header.from=b.com; dkim=fail header.d=x.com; dkim=pass header.d=b.com; spf=softfail smtp.mailfrom=a@b.com\nFrom: a@b.com")
    #expect(Trust.checks(h).map { "\($0.name) \($0.result)" } == ["SPF softfail", "DKIM pass", "DMARC fail"])
    #expect(Trust.checks(headers("From: a@b.com")).isEmpty)
}
