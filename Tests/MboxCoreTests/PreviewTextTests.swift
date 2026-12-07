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

@Test func unknownEntitiesAndLoneAmpersandsStay() {
    #expect(MIME.decodeEntities("A & B &bogus; &#65;&#x42;") == "A & B &bogus; AB")
    #expect(MIME.decodeEntities("no entities") == "no entities")
}
