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

    static func write(_ items: [ConversationItem], to url: URL) async throws {
        guard !items.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        let e = PDFExport()
        running.append(e)
        defer { running.removeAll { $0 === e } }
        try await e.render(items, to: url)
    }

    private func render(_ items: [ConversationItem], to url: URL) async throws {
        let html = await Task.detached(priority: .userInitiated) {
            ConversationHTML.build(items, topInset: 0, options: .init(opaque: true, print: true))
        }.value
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
            document.querySelectorAll('details').forEach(function(d){d.open=true});
            document.querySelectorAll('input.mbv-t').forEach(function(i){i.checked=true});
            var pg=document.querySelector('.mbv-page'),out=[Math.ceil(pg.getBoundingClientRect().bottom+scrollY)];
            var w=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT),n,r=document.createRange();
            while((n=w.nextNode())){if(!n.data.trim())continue;r.selectNodeContents(n);
              var rs=r.getClientRects();for(var i=0;i<rs.length;i++){out.push(rs[i].top+scrollY,rs[i].bottom+scrollY)}}
            document.querySelectorAll('img,svg,table tr').forEach(function(e){var b=e.getBoundingClientRect();
              if(b.height<300)out.push(b.top+scrollY,b.bottom+scrollY)});
            out
            """) as? [Double] ?? []
        guard let height = spans.first else { throw CocoaError(.fileWriteUnknown) }
        let pdfConfig = WKPDFConfiguration()
        pdfConfig.rect = CGRect(x: 0, y: 0, width: width, height: height)
        let tall = try await web.pdf(configuration: pdfConfig)
        var blocked: [(Double, Double)] = []
        var i = 1
        while i + 1 < spans.count { blocked.append((spans[i], spans[i + 1])); i += 2 }
        try Self.paginate(tall, height: height, blocked: blocked, to: url)
    }

    static let paper = CGSize(width: 595, height: 842)   // grid: ok A4 paper in points
    static let margin: CGFloat = 36                       // grid: ok half-inch print margin

    /// Cuts one tall PDF page into A4 pages, each cut in a gap between lines and images when there is one.
    static func paginate(_ data: Data, height: Double, blocked: [(Double, Double)], to url: URL) throws {
        guard let page = PDFDocument(data: data)?.page(at: 0) else { throw CocoaError(.fileWriteUnknown) }
        let box = page.bounds(for: .mediaBox)
        let scale = box.height / height   // PDF points per CSS pixel (1 at page zoom 1)
        let usable = Double(paper.height - 2 * margin) / scale
        var cuts: [Double] = [0]
        while let last = cuts.last, last + usable < height {
            var y = last + usable
            // Move the cut up out of any line or image it would split, but never more than a third of a page.
            var moved = true
            while moved {
                moved = false
                for (a, b) in blocked where a < y && y < b && a > last + usable * 0.66 { y = a; moved = true }
            }
            cuts.append(y)
        }
        cuts.append(height)
        var media = CGRect(origin: .zero, size: paper)
        guard let ctx = CGContext(url as CFURL, mediaBox: &media, nil) else { throw CocoaError(.fileWriteUnknown) }
        for k in 0 ..< cuts.count - 1 {
            let y0 = cuts[k], y1 = cuts[k + 1]
            ctx.beginPDFPage(nil)
            ctx.saveGState()
            let top = paper.height - margin
            ctx.clip(to: CGRect(x: margin, y: top - CGFloat(y1 - y0) * scale, width: paper.width - 2 * margin,
                                height: CGFloat(y1 - y0) * scale))
            ctx.translateBy(x: margin, y: top - box.height + CGFloat(y0) * scale)
            page.draw(with: .mediaBox, to: ctx)
            ctx.restoreGState()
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

/// Export menu for the reader and the toolbar: PDF to read or print anywhere, or the original email file (.eml) for Mail.
/// With a conversation open, it asks which: the newest message or the whole conversation.
struct ExportMenu: View {
    @Environment(AppModel.self) var model

    var body: some View {
        let n = model.selection.count
        let thread = n == 1 ? model.shownItems.count : 0
        Menu {
            if n > 1 {
                Button("Email Files (.eml)…") { model.exportSelected() }
            } else if thread > 1 {
                Section("Newest Message") {
                    Button("PDF…") { model.exportShown(conversation: false, pdf: true) }
                    Button("Email File (.eml)…") { model.exportShown(conversation: false, pdf: false) }
                }
                Section("Whole Conversation (\(thread) Messages)") {
                    Button("PDF…") { model.exportShown(conversation: true, pdf: true) }
                    Button("Email Files (.eml)…") { model.exportShown(conversation: true, pdf: false) }
                }
            } else {
                Button("PDF…") { model.exportShown(conversation: false, pdf: true) }
                Button("Email File (.eml)…") { model.exportShown(conversation: false, pdf: false) }
            }
        } label: {
            Label("Export", systemImage: "arrow.down.doc")
        }
        .disabled(n == 0 || (n == 1 && thread == 0) || model.exportProgress != nil)
        .help(n > 1 ? "Save the selected \(model.groupThreads ? "conversations" : "messages") as .eml files"
              : thread > 1 ? "Save the newest message or the whole conversation as a PDF or .eml files"
              : "Save this message as a PDF, or as an .eml file that Mail can open")
    }
}
