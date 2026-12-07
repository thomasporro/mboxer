import Testing
@testable import MboxCore

// S-082: row previews and search never show HTML leftovers.
@Test func teamsNotificationReadsAsWords() {
    let html = """
    <html><head><title>Teams</title><style>.x > p { color: red }</style></head><body>
    <!--[if mso]><table><tr><td style="a > b">--><!--<![endif]-->
    <span style="display:none">Ciao ragazzi ma siete in ferie?&#160;&#847;&#160;&#847;&#xA0;&zwnj;</span>
    <p>Edoardo&nbsp;Zanon &amp; co &#x2019;s &rsquo;</p>
    <!-- a comment with a > inside -->
    </body></html>
    """
    let text = MIME.stripTags(html).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    #expect(text == "Ciao ragazzi ma siete in ferie? Edoardo Zanon & co ’s ’")
}

// Teams writes "&#160;" + U+200C again and again; the joiner makes ";" part of a bigger Character.
@Test func entityFollowedByAJoinerDecodes() {
    let html = "<p>Scusa son stato tirato dentro ad altro&#160;\u{200C}&#160;\u{200C}&nbsp;\u{200C}ok</p>"
    #expect(MIME.stripTags(html).split(whereSeparator: \.isWhitespace).joined(separator: " ") == "Scusa son stato tirato dentro ad altro ok")
}

@Test func unknownEntitiesAndLoneAmpersandsStay() {
    #expect(MIME.decodeEntities("A & B &bogus; &#65;&#x42;") == "A & B &bogus; AB")
    #expect(MIME.decodeEntities("no entities") == "no entities")
}

// S-083: the sender's Dark Mode CSS never runs on the reader's white paper.
@Test func sendersDarkModeRulesAreSwitchedOff() {
    let html = """
    <meta name="color-scheme" content="light dark"><style>:root{color-scheme: light dark}
    @media (prefers-color-scheme: dark) { .v { color: #e8eaed } } [data-ogsc] .v { color: #fff }</style><p class="v">x</p>
    """
    let out = DarkMode.lightOnly(html)
    #expect(!out.contains("prefers-color-scheme: dark") && out.contains("prefers-color-scheme:mbv-off"))
    #expect(!out.contains("<meta name=\"color-scheme\""))
    #expect(out.contains("color-scheme:light}"))
    #expect(!out.contains("[data-ogsc]"))
    #expect(DarkMode.lightOnly("<p>plain</p>") == "<p>plain</p>")
}
