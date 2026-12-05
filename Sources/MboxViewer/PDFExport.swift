import AppKit
import MboxCore
import PDFKit
import SwiftUI
import WebKit

/// Saves emails as a paged PDF that looks like the reader: every card open, quoted history shown, light colours.
/// Rendered by an offscreen web view with the same protections as the reader (no page JavaScript, remote loads blocked).
@MainActor
final class PDFExport: NSObject, WKNavigationDelegate {
    private var loaded: CheckedContinuation<Void, Never>?
    private static var running: [PDFExport] = []   // keeps each export alive until it finishes

    static func write(_ items: [ConversationItem], mailbox: String, to url: URL) async throws {
        guard !items.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        let e = PDFExport()
        running.append(e)
        defer { running.removeAll { $0 === e } }
        try await e.render(items, mailbox: mailbox, to: url)
    }

    private func render(_ items: [ConversationItem], mailbox: String, to url: URL) async throws {
        let html = await Task.detached(priority: .userInitiated) { PrintHTML.build(items, mailbox: mailbox) }.value
        let cfg = WKWebViewConfiguration()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = false
        cfg.websiteDataStore = .nonPersistent()
        guard let rules = await HTMLView.ruleList(remoteImages: false) else { throw CocoaError(.fileWriteUnknown) }
        cfg.userContentController.add(rules)
        let width = Self.paper.width - 2 * Self.margin
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: 800), configuration: cfg)
        web.appearance = NSAppearance(named: .aqua)
        web.navigationDelegate = self
        // A web view outside any window never lays out or paints: host it in a window placed far off screen.
        let host = NSWindow(contentRect: web.frame.offsetBy(dx: -20000, dy: -20000), styleMask: .borderless,
                            backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.contentView = web
        host.orderBack(nil)
        defer { host.orderOut(nil) }
        await withCheckedContinuation { c in
            loaded = c
            web.loadHTMLString(html, baseURL: nil)
        }
        // Open every card and folded quote, then report the page height and the vertical spans that must not be cut
        // (text lines, images). App-side script; the page's own JavaScript stays off.
        let spans = try await web.evaluateJavaScript("""
            var out=[Math.ceil(document.body.getBoundingClientRect().bottom+scrollY)];
            var w=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT),n,r=document.createRange();
            while((n=w.nextNode())){if(!n.data.trim())continue;r.selectNodeContents(n);
              var rs=r.getClientRects();for(var i=0;i<rs.length;i++){out.push(rs[i].top+scrollY,rs[i].bottom+scrollY)}}
            document.querySelectorAll('img,svg,table tr').forEach(function(e){var b=e.getBoundingClientRect();
              if(b.height<300)out.push(b.top+scrollY,b.bottom+scrollY)});
            document.querySelectorAll('.p-doc,.p-head').forEach(function(e){var b=e.getBoundingClientRect();
              out.push(b.top+scrollY-24,b.bottom+scrollY+48)});   /* a header block keeps its first lines */
            out
            """) as? [Double] ?? []
        guard let height = spans.first else { throw CocoaError(.fileWriteUnknown) }
        var blocked: [(Double, Double)] = []
        var i = 1
        while i + 1 < spans.count { blocked.append((spans[i], spans[i + 1])); i += 2 }
        // One WebKit PDF per page slice: a single tall page would be cut off at PDF's 14,400 pt page limit.
        let cuts = Self.cuts(height: height, blocked: blocked)
        var slices: [Data] = []
        for k in 0 ..< cuts.count - 1 {
            let c = WKPDFConfiguration()
            c.rect = CGRect(x: 0, y: cuts[k], width: width, height: cuts[k + 1] - cuts[k])
            slices.append(try await web.pdf(configuration: c))
        }
        try Self.compose(slices, footer: PrintHTML.subject(items), to: url)
    }

    static let paper = CGSize(width: 595, height: 842)   // grid: ok A4 paper in points
    static let margin: CGFloat = 36                       // grid: ok half-inch print margin
    static let footerHeight: CGFloat = 24                 // room above the bottom margin for "Page N of M"

    /// "Subject" on the left, "Page N of M" on the right, under a hairline.
    static func drawFooter(_ subject: String, page: Int, of total: Int, in ctx: CGContext) {
        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        let grey = NSColor(white: 0.43, alpha: 1)
        let font = NSFont.systemFont(ofSize: 9)   // grid: ok print type size
        let y = margin
        NSColor(white: 0.78, alpha: 1).setFill()
        NSRect(x: margin, y: y + 16, width: paper.width - 2 * margin, height: 0.5).fill()   // grid: ok hairline
        let right = NSAttributedString(string: "Page \(page) of \(total)", attributes: [.font: font, .foregroundColor: grey])
        let rw = right.size().width
        right.draw(at: NSPoint(x: paper.width - margin - rw, y: y))
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        NSAttributedString(string: subject, attributes: [.font: font, .foregroundColor: grey, .paragraphStyle: para])
            .draw(in: NSRect(x: margin, y: y, width: paper.width - 2 * margin - rw - 16, height: 12))   // grid: ok footer line
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Where the pages break, in CSS pixels (1 px = 1 pt at page zoom 1): each cut in a gap between lines and images,
    /// moved up out of anything it would split, but never by more than a third of a page.
    static func cuts(height: Double, blocked: [(Double, Double)]) -> [Double] {
        let usable = Double(paper.height - 2 * margin - footerHeight)
        var cuts: [Double] = [0]
        while let last = cuts.last, last + usable < height {
            var y = last + usable
            var moved = true
            while moved {
                moved = false
                for (a, b) in blocked where a < y && y < b && a > last + usable * 0.66 { y = a; moved = true }
            }
            cuts.append(y)
        }
        cuts.append(height)
        return cuts
    }

    /// Places each slice at the top of an A4 page, with the footer.
    static func compose(_ slices: [Data], footer: String, to url: URL) throws {
        var media = CGRect(origin: .zero, size: paper)
        guard let ctx = CGContext(url as CFURL, mediaBox: &media, nil) else { throw CocoaError(.fileWriteUnknown) }
        for (k, data) in slices.enumerated() {
            guard let page = PDFDocument(data: data)?.page(at: 0) else { throw CocoaError(.fileWriteUnknown) }
            let box = page.bounds(for: .mediaBox)
            ctx.beginPDFPage(nil)
            ctx.saveGState()
            ctx.translateBy(x: margin, y: paper.height - margin - box.height)
            page.draw(with: .mediaBox, to: ctx)
            ctx.restoreGState()
            drawFooter(footer, page: k + 1, of: slices.count, in: ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded?.resume(); loaded = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loaded?.resume(); loaded = nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                             decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.navigationType == .other ? .allow : .cancel)
    }
}

/// A native menu at the pointer, for buttons inside the reader's web page.
@MainActor
final class ActionMenu: NSObject {
    private var actions: [() -> Void] = []
    private static var current: ActionMenu?   // alive while its menu is open

    static func popUp(_ items: [(String, () -> Void)], enabled: Bool = true) {
        let m = ActionMenu()
        current = m
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (k, (title, action)) in items.enumerated() {
            m.actions.append(action)
            let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
            item.target = m
            item.tag = k
            item.isEnabled = enabled
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)   // returns when the menu closes
        current = nil
    }

    @objc private func run(_ item: NSMenuItem) { actions[item.tag]() }
}

/// Export menu for the reader and the toolbar: PDF to read or print anywhere, or the original email file (.eml) for Mail.
/// With a conversation open: the whole conversation, or one message picked from a list (newest first).
struct ExportMenu: View {
    @Environment(AppModel.self) var model

    var body: some View {
        let n = model.selection.count
        let items = n == 1 ? model.shownItems : []
        Menu {
            if n > 1 {
                Button("Email Files (.eml)…") { model.exportSelected() }
            } else if items.count > 1 {
                Section("Whole Conversation (\(items.count) Messages)") {
                    Button("PDF…") { model.exportShown(conversation: true, pdf: true) }
                    Button("Email Files (.eml)…") { model.exportShown(conversation: true, pdf: false) }
                }
                Section("One Message") {
                    Menu("PDF") { messages(items, pdf: true) }
                    Menu("Email File (.eml)") { messages(items, pdf: false) }
                }
            } else {
                Button("PDF…") { model.exportShown(conversation: false, pdf: true) }
                Button("Email File (.eml)…") { model.exportShown(conversation: false, pdf: false) }
            }
        } label: {
            Label("Export", systemImage: "arrow.down.doc")
        }
        .disabled(n == 0 || (n == 1 && items.isEmpty) || model.exportProgress != nil)
        .help(n > 1 ? "Save the selected \(model.groupThreads ? "conversations" : "messages") as .eml files"
              : items.count > 1 ? "Save the whole conversation or one of its messages as a PDF or .eml files"
              : "Save this message as a PDF, or as an .eml file that Mail can open")
    }

    /// "Anna Rossi · 1 Dec 2026, 08:05 (Newest)", newest first.
    @ViewBuilder func messages(_ items: [ConversationItem], pdf: Bool) -> some View {
        ForEach(items.reversed()) { it in
            let date = it.meta.date.map { Fmt.medium.string(from: $0) } ?? "No date"
            Button("\(it.meta.sender) · \(date)\(it.id == items.last?.id ? " (Newest)" : "")…") {
                model.exportMessage(it.id, pdf: pdf)
            }
        }
    }
}
