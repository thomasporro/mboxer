import Testing
@testable import MboxCore

@Test func openTagsCloseAtTheEnd() {
    #expect(HTMLBalance.balance("<div><table><tr><td>x") == "<div><table><tr><td>x</table></div>")
    #expect(HTMLBalance.balance("<b>bold <font color=red>red") == "<b>bold <font color=red>red</font></b>")
    #expect(HTMLBalance.balance("<p>one<p>two<ul><li>a<li>b") == "<p>one<p>two<ul><li>a<li>b</ul>")   // no </p>, </li> added
}

@Test func strayClosersAreDropped() {
    #expect(HTMLBalance.balance("a</div></td>b") == "ab")
    #expect(HTMLBalance.balance("<div><span>x</div>y</span>") == "<div><span>x</div>y")
}

@Test func wellFormedHTMLIsUnchanged() {
    let html = """
    <!doctype html><html><head><meta charset="utf-8"><style>p > b { color: red } </div></style>
    <script>if (a < b && c > d) document.write("</table>")</script></head>
    <body><!-- </div> --><table width="100%"><tr><td title="a > b">x<br>y<img src="cid:1"/></td></tr></table>
    <p>1 < 2 and 3 > 2</p><a href="x?a=1&b=2">link</a></body></html>
    """
    #expect(HTMLBalance.balance(html) == html)
}

@Test func unclosedStyleIsClosed() {
    #expect(HTMLBalance.balance("<style>p { color: red }") == "<style>p { color: red }</style>")
    #expect(HTMLBalance.balance("<DIV>x</Div>") == "<DIV>x</Div>")
}
