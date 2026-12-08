import Foundation
import Testing
@testable import MboxCore

// RFC 8463 Appendix A: one message, an ed25519 and an RSA signature (relaxed/relaxed), with their DNS records.
private let rfc8463 = """
DKIM-Signature: v=1; a=ed25519-sha256; c=relaxed/relaxed;
 d=football.example.com; i=@football.example.com;
 q=dns/txt; s=brisbane; t=1528637909; h=from : to :
 subject : date : message-id : from : subject : date;
 bh=2jUSOH9NhtVGCQWNr9BrIAPreKQjO6Sn7XIkfJVOzv8=;
 b=/gCrinpcQOoIfuHNQIbq4pgh9kyIK3AQUdt9OdqQehSwhEIug4D11Bus
 Fa3bT3FY5OsU7ZbnKELq+eXdp1Q1Dw==
DKIM-Signature: v=1; a=rsa-sha256; c=relaxed/relaxed;
 d=football.example.com; i=@football.example.com;
 q=dns/txt; s=test; t=1528637909; h=from : to : subject :
 date : message-id : from : subject : date;
 bh=2jUSOH9NhtVGCQWNr9BrIAPreKQjO6Sn7XIkfJVOzv8=;
 b=F45dVWDfMbQDGHJFlXUNB2HKfbCeLRyhDXgFpEL8GwpsRe0IeIixNTe3
 DhCVlUrSjV4BwcVcOF6+FF3Zo9Rpo1tFOeS9mPYQTnGdaSGsgeefOsk2Jz
 dA+L10TeYt9BgDfQNZtKdN1WO//KgIqXP7OdEFE4LjFYNcUxZQ4FADY+8=
From: Joe SixPack <joe@football.example.com>
To: Suzie Q <suzie@shopping.example.net>
Subject: Is dinner ready?
Date: Fri, 11 Jul 2003 21:00:37 -0700 (PDT)
Message-ID: <20030712040037.46341.5F8J@football.example.com>

Hi.

We lost the game.  Are you hungry yet?

Joe.

"""
private let edKey = "v=DKIM1; k=ed25519; p=11qYAYKxCrfVS/7TyWQHOg7hcvPapiMlrwIaaPcHURo="
private let rsaKey = "v=DKIM1; k=rsa; p=MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDkHlOQoBTzWRiGs5V6NpP3idY6Wk08a5qhdR6wy5bdOKb2jLQiY/J16JYi0Qvx/byYzCNb3W91y3FutACDfzwQ/BC/e/8uBsCR+yz1Lxj+PL6lHvqMKrM3rG4hstT5QjvHO9PzoxZyVYLzBfO2EeC3Ip3G+2kryOTIKT+l/K4w3QIDAQAB"

@Test func rfc8463SignaturesVerify() throws {
    let raw = Data(rfc8463.utf8)   // LF line ends, as in an mbox file
    let sigs = DKIM.signatures(raw)
    #expect(sigs.map(\.keyName) == ["brisbane._domainkey.football.example.com", "test._domainkey.football.example.com"])
    #expect(DKIM.verify(raw, sigs[0], key: edKey) == .valid)
    #expect(DKIM.verify(raw, sigs[1], key: rsaKey) == .valid)
}

@Test func changesAndRetiredKeysAreTold() throws {
    let raw = Data(rfc8463.utf8)
    let rsa = DKIM.signatures(raw)[1]
    let body = Data(rfc8463.replacingOccurrences(of: "hungry", with: "angry").utf8)
    #expect(DKIM.verify(body, rsa, key: rsaKey) == .bodyChanged)
    let subject = Data(rfc8463.replacingOccurrences(of: "Is dinner ready?", with: "Is lunch ready?").utf8)
    #expect(DKIM.verify(subject, rsa, key: rsaKey) == .signatureMismatch)
    #expect(DKIM.verify(raw, rsa, key: nil) == .keyRetired)
    #expect(DKIM.verify(raw, rsa, key: "v=DKIM1; p=") == .keyRetired)
    #expect(DKIM.verify(raw, rsa, key: edKey) == .unsupported("rsa-sha256 with a ed25519 key"))
}

// Signed with `openssl dgst -sha256 -sign` over hand-built simple/simple data: canonicalisation checked independently.
@Test func simpleCanonicalisationVerifies() throws {
    let raw = Data(("From: Mario Rossi <mario@example.it>\r\nTo: Anna <anna@example.org>\r\nSubject:  Preventivo\r\n"
        + "DKIM-Signature: v=1; a=rsa-sha256; c=simple/simple; d=example.it; s=sel;\r\n h=from:to:subject; "
        + "bh=i8Hyp8dIb70LVG77s9YLoQqMMKevx/jc1wJF35Jpkxc=; b=RCVY3Y7cssPQd8hiE69X+hV0vOPmfgyPsPFhNTQfB0mrOMG0E6V6eAMRcxY0AJc54FCiz2+s7jA6cUYCptGZD3lYvyDiwecPI1E98t6KLUDVbw2XCvWSH3TGBtq0cF7QN+1KQ344rLGFUpNCj/bloMQlFxo3mxjaYww2mKGjgnown35eh6zj1ffrcGQdnORJD/iSESazWm1BBlALuX28TeJKlSxrt5+WoPiH/KKFREkQOGX3Z0D9LWYZTwXQzXXYsKihsaRylEdD7wtwrz5JAHX2ZTXCRp+DFG/r4aV08/aMLpytznsByROJB8p14Tt4x1bH3GaOiKGR13UGbN/sHA==\r\n"
        + "\r\nCiao Anna,\r\n\r\nil preventivo  e' pronto. \r\n\r\n\r\n").utf8)
    let key = "v=DKIM1; k=rsa; p=MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAwMLBlVyhnEd00MWik4O8eEJFYAyaiW7Ui7bAqG7RRACrvkG9UaPf1KRDl8oOgr4spvDcqoNxl+8E5W7uMwALKa3EJYE0PKF05vRFXBY9UORJbSnijzOVfSIbpsMStGmBUQ1ZCXGA+ZyhG4NajtRiWH/rqrcD3VrRJHFbOPq6XCBRL2I490icf4sf7J9I5EUtYDHxI3UDU2IDnSFCcWdIW9l532kz6sxUuPhEbIiZ9ru3kNa40jngNxXI2U0f0RgeQAM7nlJRmIihesDD3iGZLFqqgHx3ouDLdeBro8Nn2LY4rJABw+FlI5eYkLC1a7bXsTS8i0GhFbLmh+2cnGAzDwIDAQAB"
    let sig = try #require(DKIM.signatures(raw).first)
    #expect(DKIM.verify(raw, sig, key: key) == .valid)
    // simple keeps spacing: one space less in Subject breaks it
    let spaced = Data(String(decoding: raw, as: UTF8.self).replacingOccurrences(of: "Subject:  ", with: "Subject: ").utf8)
    #expect(DKIM.verify(spaced, sig, key: key) == .signatureMismatch)
}

@Test func dmarcPolicyIsRead() {
    #expect(DKIM.dmarcPolicy("v=DMARC1; p=reject; rua=mailto:d@example.com") == "reject")
    #expect(DKIM.dmarcPolicy("v=spf1 -all") == nil)
    #expect(DKIM.dmarcPolicy(nil) == nil)
}
