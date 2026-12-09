import Foundation
import Testing
@testable import MboxCLI
import MboxCore

// S-054: show, thread, attachments, events, and HTML turned into short text.

@Test func showCutsQuotesAndThreadsReadOldestFirst() {
    let reply = mbox("show", "1").out
    #expect(reply.contains("Grazie Anna, lo guardo stasera."))
    #expect(reply.contains("[quoted history cut: --quotes]"))
    #expect(!reply.contains("ti mando il preventivo"))
    #expect(mbox("show", "1", "--quotes").out.contains("ti mando il preventivo"))
    let thread = mbox("thread", "2").out
    #expect(thread.hasPrefix("# 3 messages: Preventivo cucina"))
    #expect(thread.range(of: "## 0 ")!.lowerBound < thread.range(of: "## 2 ")!.lowerBound)
    #expect(mbox("thread", "2", "--limit", "1").out.contains("showing last 1, all: --limit 0"))
}

@Test func showClipsLongTextAndContinues() {
    let first = mbox("show", "0", "--max", "20").out
    #expect(first.contains("more: --from"))
    let rest = mbox("show", "0", "--from", "17").out
    #expect(rest.contains("from char 17"))
}

@Test func insideMailEventsAttachmentsSecurity() {
    let fwd = mbox("show", "0", box: "inside.mbox").out
    #expect(fwd.contains("---- forwarded") && fwd.contains("new worktop"))
    #expect(fwd.contains("Att: 1 message.eml"))
    // The invite is 09:00-10:00 in Rome; mbox shows it in this machine's time zone.
    let rome = { (hour: Int) in Calendar(identifier: .gregorian).date(from: DateComponents(timeZone: TimeZone(identifier: "Europe/Rome"), year: 2026, month: 12, day: 9, hour: hour))! }
    let start = Fmt.minute(rome(9)), end = Fmt.formatter("HH:mm").string(from: rome(10))
    #expect(mbox("show", "1", box: "inside.mbox").out.contains("Event: invitation, \"Kitchen measurements\", \(start)-\(end)"))
    #expect(mbox("events", box: "inside.mbox").out.contains("1\t\(start)\tinvite\tKitchen measurements"))
    #expect(mbox("show", "5", box: "inside.mbox").out.contains("Encrypted"))
    #expect(mbox("atts", "2", box: "inside.mbox").out.contains("2\tFloor plan notes.txt\ttext/plain"))
    #expect(mbox("att", "2", "2", box: "inside.mbox").code == 0)
    #expect(mbox("att", "0", "1", box: "inside.mbox").out.contains("Hi Anna,"))
    #expect(mbox("att", "0", "9", box: "inside.mbox").code == 3)
}

@Test func htmlBecomesShortText() {
    var r = Readable(text: "")
    let html = """
    <html><head><style>p{}</style></head><body><p>Hello&nbsp;&amp; welcome</p><ul><li>One</li><li>Two</li></ul>
    <a href="https://example.com/track?id=0123456789abcdef0123456789abcdef">Read more</a>
    <a href="https://ex.co/a"><img src="x.png"></a>&#8203;&zwnj;Bye https://very.long.example.org/path/to/some/thing?utm_source=x</body></html>
    """
    let t = TextRender.text(fromHTML: html, TextOptions(), &r)
    #expect(t == "Hello & welcome\n- One\n- Two\nRead more[1]\nBye [2 very.long.example.org]")
    #expect(r.links.count == 2 && r.shortened == 2)
    var full = Readable(text: "")
    #expect(TextRender.text(fromHTML: html, TextOptions(fullLinks: true), &full).contains("Read more (https://example.com/track"))
}
