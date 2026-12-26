import Foundation
import Testing
@testable import MboxCore

@Test func displayNamesFromAddressList() {
    #expect(MIME.displayNames("Mario Rossi <m@x.it>, \"Bianchi, Anna\" <a@x.it>, solo@x.it, =?UTF-8?Q?J=C3=B6?= <j@x>")
        == ["Mario Rossi", "Bianchi, Anna", "solo@x.it", "Jö"])
    #expect(MIME.displayNames("<only@x.it>") == ["only@x.it"])
}

@Test func bodyIndexBuildLoadMatch() throws {
    let mbox = "From 1@xxx Tue Sep 01 14:59:05 +0000 2026\nSubject: a\n\nLa Fattura   è pronta\n\nFrom 2@xxx Tue Sep 01 14:59:05 +0000 2026\nSubject: b\nContent-Type: text/html\n\n<p>Niente <b>qui</b></p>\n"
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("b-\(UUID()).mbox")
    try Data(mbox.utf8).write(to: url)
    let f = try MboxFile(url: url)
    let bodyURL = try BodyIndex.url(for: f, .body)
    defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: bodyURL) }
    let metas = MboxScanner.scan(f.data)
    let built = try #require(try BodyIndex.build(f, metas))
    #expect(built.matches(MboxSearch.normalize("fattura e")) == [0])
    #expect(built.matches(MboxSearch.normalize("NIENTE qui")) == [1])
    #expect(built.matches(MboxSearch.normalize("assente")).isEmpty)
    let loaded = try #require(BodyIndex.load(for: f, expectedCount: 2))
    #expect(loaded.matches("pronta") == [0])
    #expect(BodyIndex.load(for: f, expectedCount: 3) == nil)
}

@Test func saveAttachmentsNeverOverwrites() throws {
    let msg = ParsedMessage(data: Data("Content-Type: multipart/mixed; boundary=b\n\n--b\nContent-Type: text/plain\n\nhi\n--b\nContent-Type: application/pdf; name=\"x.pdf\"\nContent-Transfer-Encoding: base64\n\naGVsbG8=\n--b--\n".utf8))
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("att-\(UUID())")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Exporter.saveAttachments(msg.attachments, to: dir)
    let b = try Exporter.saveAttachments(msg.attachments, to: dir)
    #expect(a.map(\.lastPathComponent) == ["x.pdf"])
    #expect(b.map(\.lastPathComponent) == ["x (2).pdf"])
    #expect(try Data(contentsOf: b[0]) == Data("hello".utf8))
}


@Test func imageAttachmentsShowInline() {
    let gif = Data("GIF89a".utf8).base64EncodedString()
    let raw = """
    From: a@b.c\r
    Subject: pic\r
    Content-Type: multipart/mixed; boundary="B"\r
    \r
    --B\r
    Content-Type: text/plain\r
    \r
    see <this>\r
    --B\r
    Content-Type: image/gif; name="x.gif"\r
    Content-Disposition: attachment; filename="x.gif"\r
    Content-Transfer-Encoding: base64\r
    \r
    \(gif)\r
    --B--\r
    """
    let html = ParsedMessage(data: Data(raw.utf8)).displayHTML ?? ""
    #expect(html.contains("data:image/gif;base64,\(gif)"))
    #expect(html.contains("see &lt;this&gt;"))
    #expect(html.hasPrefix("<meta http-equiv=\"Content-Security-Policy\""))
}

@Test func picturesTheHTMLRefersToHaveATotalLimit() {
    func part(_ cid: String, megabytes: Int) -> MimePart {
        MIME.parse(Data("Content-Type: image/png\r\nContent-ID: <\(cid)>\r\n\r\n".utf8) + Data(count: megabytes * 1_000_000))
    }
    let html = "<img src=\"cid:logo\"><img src=\"cid:big\"><img src=\"cid:big\"><img src=\"cid:last\">"
    let shown = MIME.safeHTML(html, inline: [part("logo", megabytes: 1), part("big", megabytes: 20), part("last", megabytes: 5)])
    #expect(shown.inlined == [0, 2])   // big is used twice: 40 MB, and 39 are left
    #expect(shown.html.contains("cid:big") && !shown.html.contains("cid:logo") && !shown.html.contains("cid:last"))
    #expect(MIME.safeHTML(html, inline: [part("logo", megabytes: 41), part("logo", megabytes: 1)]).inlined == [1])   // same ID twice
}

@Test func picturesGoWhereTheirOwnIDIs() {
    func part(_ cid: String) -> MimePart { MIME.parse(Data("Content-Type: image/png\r\nContent-ID: <\(cid)>\r\n\r\n\(cid)".utf8)) }
    func src(_ cid: String) -> String { "<img src=\"data:image/png;base64,\(Data(cid.utf8).base64EncodedString())\">" }
    let shown = MIME.safeHTML("<img src=\"cid:img10\"><img src=\"cid:img1\"><img src=\"cid:none\">", inline: [part("img1"), part("img10")])
    #expect(shown.html.hasSuffix(src("img10") + src("img1") + "<img src=\"cid:none\">") && shown.inlined == [0, 1])
}

@Test func plainTextNamingAPictureKeepsItsWords() {
    let raw = "Content-Type: multipart/mixed; boundary=B\r\n\r\n--B\r\nContent-Type: text/plain\r\n\r\nsee [cid:a.png]\r\n--B\r\n"
        + "Content-Type: image/png; name=a.png\r\nContent-ID: <a.png>\r\n\r\nPNG\r\n--B--\r\n"
    let m = ParsedMessage(data: Data(raw.utf8))
    #expect(m.displayHTML?.contains("[cid&#58;a.png]") == true && m.displayHTML?.contains("<img") == true)
    #expect(m.inlined.isEmpty)   // so it is still listed as an attachment
}


@Test func threadKeys() {
    let mbox = """
    From a@x Mon Jan  1 00:00:00 2024\r
    X-GM-THRID: 123\r
    Message-ID: <a@x>\r
    Subject: gmail\r
    \r
    body\r
    From b@x Mon Jan  1 00:00:00 2024\r
    Message-ID: <Root@x>\r
    Subject: root\r
    \r
    body\r
    From c@x Mon Jan  1 00:00:00 2024\r
    Message-ID: <reply@x>\r
    In-Reply-To: <mid@x>\r
    References: <root@x> <mid@x>\r
    Subject: Re: root\r
    \r
    body\r
    From d@x Mon Jan  1 00:00:00 2024\r
    Subject: no ids\r
    \r
    body\r
    """
    let t = MboxScanner.scan(Data(mbox.utf8)).map(\.thread)
    #expect(t == ["gm:123", "<root@x>", "<root@x>", "#3"])
}


@Test func senderNames() {
    let mbox = "From a@x Mon Jan  1 00:00:00 2024\r\nFrom: \"Rossi, Mario\" <m@x.it>\r\n\r\nb\r\nFrom b@x Mon Jan  1 00:00:00 2024\r\nFrom: plain@x.it\r\n\r\nb\r\n"
    #expect(MboxScanner.scan(Data(mbox.utf8)).map(\.sender) == ["Rossi, Mario", "plain@x.it"])
}


@Test func quoteDetection() {
    let gmail = "<div>Thanks!</div><div class=\"gmail_quote\"><div>On Mon, A wrote:</div><blockquote>old</blockquote></div>"
    #expect(Quote.htmlStart(gmail).map { String(gmail[..<$0]) } == "<div>Thanks!</div>")
    let outlook = "<p>Ok</p><hr style=\"display:inline-block\"><div id=\"divRplyFwdMsg\"><b>Da:</b> x</div><div>old</div>"
    #expect(Quote.htmlStart(outlook).map { String(outlook[..<$0]) } == "<p>Ok</p>")
    #expect(Quote.collapse(outlook, id: "1").contains("<label for=\"mbvq1\""))
    #expect(Quote.htmlStart("<p>no quote here</p>") == nil)

    let text = "Ciao,\nsì va bene.\n\nIl giorno lun 7 set 2026 alle 10:00 Mario <m@x.it> ha scritto:\n> vecchio\n"
    #expect(Quote.textStart(text).map { String(text[..<$0]) } == "Ciao,\nsì va bene.\n\n")
    let outlookText = "Ok\n\nDa: Mario Rossi\nInviato: lunedì\nA: Io\n\nvecchio"
    #expect(Quote.textStart(outlookText).map { String(outlookText[..<$0]) } == "Ok\n\n")
    #expect(Quote.textStart("just text\nno quote") == nil)
    #expect(Quote.isForward("I: documento") && Quote.isForward("Fwd: x") && !Quote.isForward("R: risposta"))
}


@Test func gmailSearch() throws {
    let mbox = "From 1@xxx Tue Sep 01 14:59:05 +0000 2026\nFrom: Anna Rossi <anna@acme.it>\nTo: Bob <bob@x.it>\nCc: carla@y.it\nSubject: Fattura marzo\nDate: Tue, 01 Sep 2026 10:00:00 +0000\nX-Gmail-Labels: Posta in arrivo,Aperto,Categoria: Promozioni,Progetti/Casa\nContent-Type: multipart/mixed; boundary=b\n\n--b\nContent-Disposition: attachment; filename=\"Fattura 03.pdf\"\n\nx\n--b\nContent-Disposition: attachment; filename*=utf-8''r%C3%A9sum%C3%A9.docx\n\ny\n--b--\n\nFrom 2@xxx Tue Sep 01 14:59:05 +0000 2026\nFrom: bob@x.it\nTo: anna@acme.it\nSubject: Re: pranzo\nDate: Mon, 01 Jan 2024 10:00:00 +0000\nX-Gmail-Labels: Posta inviata\n\nciao\n"
    let metas = MboxScanner.scan(Data(mbox.utf8))
    #expect(metas[0].attachments == ["Fattura 03.pdf", "résumé.docx"])
    #expect(metas[0].to == "Bob <bob@x.it>, carla@y.it")
    #expect(metas[1].attachments.isEmpty)
    let fields = metas.map(SearchFields.init)
    let now = try #require(SearchQuery.date("2026/12/01"))
    func ids(_ q: String, body: Set<String> = []) -> [Int] {
        let query = SearchQuery(q, now: now)
        return metas.indices.filter { i in query.matches(fields[i]) { body.contains($0) && i == 1 } }
    }
    #expect(ids("from:anna") == [0])
    #expect(ids("to:carla") == [0])
    #expect(ids("anna") == [0, 1])                      // sender or recipient
    #expect(ids("-from:anna") == [1])
    #expect(ids("has:attachment") == [0])
    #expect(ids("filename:pdf") == [0])
    #expect(ids("filename:resume") == [0])              // accents folded
    #expect(ids("type:pdf") == [0])                     // S-150: a PDF attached
    #expect(ids("type:document") == [0])                // résumé.docx
    #expect(ids("type:spreadsheet") == [])
    #expect(ids("-type:pdf") == [1])
    #expect(ids("type:spreadsheet OR type:pdf") == [0])
    #expect(ids("type:foo") == [0, 1])                  // unknown type: ignored
    let pdfs = SearchQuery("from:anna type:pdf")       // the Attachments page: the PDF, not the .docx beside it
    #expect(pdfs.matchesDocument(.pdf) && !pdfs.matchesDocument(.text) && !pdfs.matchesDocument(nil))
    #expect(SearchQuery("from:anna").matchesDocument(nil) && SearchQuery("-type:pdf").matchesDocument(.text))
    #expect(ids("subject:\"fattura marzo\"") == [0])
    #expect(ids("in:inbox") == [0])
    #expect(ids("in:sent") == [1])
    #expect(ids("is:read") == [0, 1])                   // Opened, and sent mail is never unread
    #expect(ids("is:unread") == [])
    #expect(ids("category:promotions") == [0])
    #expect(ids("label:progetti-casa") == [0])
    #expect(ids("after:2025/01/01") == [0])
    #expect(ids("before:2025-01-01") == [1])
    #expect(ids("older_than:1y") == [1])
    #expect(ids("newer_than:6m") == [0])
    #expect(ids("larger:1M") == [])
    #expect(ids("smaller:10K") == [0, 1])
    #expect(ids("fattura OR pranzo") == [0, 1])
    #expect(ids("ciao", body: ["ciao"]) == [1])         // body hit
    #expect(ids("from:anna ciao", body: ["ciao"]) == [])
    #expect(SearchQuery("a \"b c\" from:\"Anna R\"").textTerms.sorted() == ["a", "b c"])
    #expect(SearchQuery.toggling("has:attachment", in: "x has:attachment") == "x")
    #expect(SearchQuery.toggling("has:attachment", in: "x") == "x has:attachment")
    #expect(SearchQuery.replacing(["older_than", "newer_than"], in: "x older_than:1y", with: "newer_than:7d") == "x newer_than:7d")
}

@Test func searchFormRoundTrip() {
    var f = SearchForm()
    f.from = "Anna Rossi"; f.subject = "fattura"; f.words = "marzo"; f.without = "spam promo"
    f.size = 2; f.attachment = true
    let q = f.query()
    #expect(q == "from:\"Anna Rossi\" subject:fattura marzo -spam -promo larger:2M has:attachment")
    #expect(SearchForm(q).query() == q)
    #expect(SearchForm(q).from == "Anna Rossi" && SearchForm(q).attachment)
}

@Test func scanStopsWhenCancelled() {
    let data = Data("From a@x Mon Jan  1 00:00:00 2024\nSubject: a\n\nx\nFrom b@x Mon Jan  1 00:00:00 2024\nSubject: b\n\ny\n".utf8)
    #expect(MboxScanner.scan(data).count == 2)
    #expect(MboxScanner.scan(data, isCancelled: { true }).isEmpty)
}

@Test func messageFilterRows() throws {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/sample.mbox")
    let metas = MboxScanner.scan(try Data(contentsOf: url)).sorted { $0.sortDate > $1.sortDate }
    let fields = metas.sorted { $0.id < $1.id }.map(SearchFields.init)
    func rows(_ q: String, label: String = "", threads: Bool = false) -> [String] {
        MessageFilter.rows(metas, query: SearchQuery(q), label: label, hits: [:], fields: fields, oneRowPerThread: threads).map(\.subject)
    }
    #expect(rows("").count == 10)
    #expect(rows("", label: "Lavoro") == ["[mbox-viewer] Build passed", "Fattura novembre"])
    #expect(rows("from:anna") == ["Re: Preventivo cucina", "Preventivo cucina"])
    #expect(rows("zzqx-no-match").isEmpty)
    // The three "Preventivo cucina" emails become one row: the newest.
    #expect(rows("cucina", threads: true) == ["Re: Preventivo cucina"])
    #expect(rows("", threads: true).count == 8)
}

@Test func scanOfNonMboxFindsNothing() {
    #expect(MboxScanner.scan(Data("%PDF-1.4\nnot a mailbox\n".utf8)).isEmpty)
}

@Test func avatarColorsMeetContrastForEveryHue() {
    for h in 0 ..< 360 {
        let c = AvatarColor.rgb(hue: Double(h) / 360)
        #expect(AvatarColor.contrastWithWhite(c) >= 4.5, "hue \(h)")
    }
}

@Test func inReplyToOnlyJoinsTheParentsConversation() {
    // Order in the file is reply-first, to show linking doesn't depend on it.
    let mbox = """
    From e@x Mon Jan  1 00:00:00 2024
    Message-ID: <r2@x>
    In-Reply-To: <r1@x>
    Subject: Re: Re: plan

    b
    From d@x Mon Jan  1 00:00:00 2024
    Message-ID: <r1@x>
    In-Reply-To: <root@x>
    Subject: Re: plan

    b
    From c@x Mon Jan  1 00:00:00 2024
    Message-ID: <root@x>
    Subject: plan

    b
    From f@x Mon Jan  1 00:00:00 2024
    Message-ID: <r3@x>
    References: <root@x> <r1@x>
    Subject: Re: plan

    b
    From g@x Mon Jan  1 00:00:00 2024
    Message-ID: <lost@x>
    In-Reply-To: <missing@x>
    Subject: Re: something

    b
    From h@x Mon Jan  1 00:00:00 2024
    Subject: alone

    b
    From i@x Mon Jan  1 00:00:00 2024
    Message-ID: <loop1@x>
    In-Reply-To: <loop1@x>
    Subject: answers itself

    b
    """
    let ms = MboxScanner.scan(Data(mbox.utf8))
    #expect(ms.count == 7)
    #expect(Set(ms[0 ... 3].map(\.thread)) == ["<root@x>"])
    #expect(ms[4].thread == "<missing@x>")
    #expect(ms[5].thread == "#5")
    #expect(ms[6].thread == "<loop1@x>")
}

@Test func attachmentNamedOnlyByContentType() {
    let mbox = """
    From a@x Mon Jan  1 00:00:00 2024
    Subject: names
    Content-Type: multipart/mixed; boundary=b

    --b
    Content-Type: text/html; charset=utf-8

    <form><input name="q"> <meta name="viewport"></form> ; name=nope
    --b
    Content-Type: application/pdf; name="Offerta 2024.pdf"

    x
    --b
    Content-Type: application/octet-stream;
    \tname*=utf-8''r%C3%A9sum%C3%A9.docx

    y
    --b
    Content-Type: image/png; name="logo.png"
    Content-ID: <logo@x>

    z
    --b
    Content-Type: text/plain; name="=?UTF-8?Q?not=C3=A9s.txt?="
    Content-Disposition: attachment; filename="notés.txt"

    w
    --b--
    """
    let ms = MboxScanner.scan(Data(mbox.utf8))
    #expect(ms[0].attachments.sorted() == ["Offerta 2024.pdf", "notés.txt", "résumé.docx"])
}

/// The ASCII fast path gives the same text as folding everything, whatever scripts, marks and spaces are mixed.
@Test func normalizeFastPathMatchesFullFold() {
    let parts = ["Hello", "PERCHÉ", "e\u{301}", "\u{301}", "\u{200D}", "\u{A0}", "\u{2003}x", "ß", "ＦＵＬＬ", "Привет", "日本語", "👍🏽", "İ",
                 " ", "  ", "\t", "\r\n", "\n", "\u{B}", "\u{0}", "\u{1C}", "a_B-9", "\u{FEFF}", "ﬁ"]
    for a in parts { for b in parts { for c in parts {
        for s in [a + b + c, a + " " + b + " " + c, " " + a + b + " " + c + " "] where MboxSearch.normalize(s) != MboxSearch.normalizeAny(s) {
            Issue.record("\(s.unicodeScalars.map { String($0.value, radix: 16) })")
        }
    } } }
}

/// `inOrder` keeps ties in file order and treats texts the comparator calls equal alike, as `sorted(using:)` does.
@Test func inOrderMatchesStandardSort() {
    let names = ["anna", "Anna", "Ànna", "zoe", "", "file 10", "file 9", "anna"]
    let ms = (0 ..< 200).map { i in
        MessageMeta(id: i, offset: 0, length: 0, date: i % 7 == 0 ? nil : Date(timeIntervalSince1970: Double(i * 37 % 11)), from: "",
                    subject: names[i * 5 % 8], labels: [], failed: false, sender: names[i * 3 % 8])
    }
    for order in [SortOrder.forward, .reverse] {
        for by in [KeyPathComparator(\MessageMeta.sortDate, order: order), KeyPathComparator(\.sender, order: order),
                   KeyPathComparator(\.subject, order: order), KeyPathComparator(\.length, order: order)] {
            #expect(ms.inOrder([by]) == ms.sorted(using: by))
        }
    }
}

/// The byte search finds what `memmem` finds, at both ends and when the rare byte repeats.
@Test func findMatchesMemmem() {
    for (needle, rare) in [("\nFrom ", 5), (">From ", 0), ("--b", 0)] {
        for text in ["", needle, "x" + needle, "---b", ">>From ", " \nFrom", "\n From \nFrom  ", needle.dropLast() + needle, "--" + needle + needle] {
            let t = Array(text.utf8), n = Array(needle.utf8)
            t.withUnsafeBufferPointer { b in
                guard let p = b.baseAddress else { return }
                #expect(find(n, rare: rare, p, 0, t.count) == memmem(p, t.count, n, n.count).map { offset(p, $0) }, "\(needle.debugDescription) in \(text.debugDescription)")
            }
        }
    }
}
