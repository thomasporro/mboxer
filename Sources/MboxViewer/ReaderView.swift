import AppKit
import SwiftUI
import WebKit

/// HTML body view: no JavaScript, no persistent storage, and every remote load blocked twice over
/// (CSP from MIME.safeHTML plus a WebKit content rule). Clicked links open in the default browser.
struct HTMLView: NSViewRepresentable {
    let html: String
    var remoteImages = false
    /// Called for clicked mboxviewer-… links (attachments in the conversation view).
    var onLink: ((URL) -> Void)? = nil
    /// After loading, scroll to the open card (the newest email of a conversation).
    var scrollToOpenCard = false
    /// No white page behind the content, so the window (and glass) shows through.
    var transparent = false
    /// Top padding of the page (room for a floating header), applied without reloading.
    var topInset: CGFloat? = nil
    /// Sender pictures (lowercased address -> data URI) swapped in for the initials, without reloading.
    var avatars: [String: String] = [:]
    /// Recolour simple email bodies for Dark Mode, without reloading.
    var darkBodies = false
    /// The URL of the link under the pointer, nil when it leaves (shown so people see where a link really goes).
    var onHoverLink: ((String?) -> Void)? = nil
    /// Called once WebKit has laid out a loaded page (the reader hides its loading skeleton).
    var onLoaded: (() -> Void)? = nil

    /// Runs in WebKit's isolated client world, so it works while the page's own JavaScript stays disabled.
    private static let hoverScript = """
    document.addEventListener('mouseover',function(e){var a=e.target.closest&&e.target.closest('a[href]');
    var h=a&&!/^mboxviewer-/.test(a.href)?a.href:'';window.webkit.messageHandlers.hoverLink.postMessage(h)},true);
    document.documentElement.addEventListener('mouseleave',function(){window.webkit.messageHandlers.hoverLink.postMessage('')});
    """

    // WebKit content-rule regexes don't support "|", so one rule per scheme.
    private static let blockRemote = """
    [{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},{"trigger":{"url-filter":"^ftp://"},"action":{"type":"block"}},{"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}]
    """
    // With remote images allowed: block every remote load except images.
    private static let blockRemoteButImages = """
    [{"trigger":{"url-filter":"^https?://","resource-type":["document","style-sheet","script","font","raw","svg-document","media","popup"]},"action":{"type":"block"}},{"trigger":{"url-filter":"^ftp://"},"action":{"type":"block"}},{"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}]
    """
    @MainActor private static var rules: [Bool: WKContentRuleList] = [:]

    @MainActor static func ruleList(remoteImages: Bool) async -> WKContentRuleList? {
        if let r = rules[remoteImages] { return r }
        let r = try? await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: remoteImages ? "MboxViewerBlockRemoteButImages" : "MboxViewerBlockRemote",
            encodedContentRuleList: remoteImages ? blockRemoteButImages : blockRemote)
        rules[remoteImages] = r
        return r
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = false
        cfg.websiteDataStore = .nonPersistent()
        cfg.userContentController.add(context.coordinator, contentWorld: .defaultClient, name: "hoverLink")
        cfg.userContentController.addUserScript(WKUserScript(source: Self.hoverScript, injectionTime: .atDocumentEnd,
                                                             forMainFrameOnly: true, in: .defaultClient))
        let view = WKWebView(frame: .zero, configuration: cfg)
        view.navigationDelegate = context.coordinator
        view.pageZoom = ReaderWeb.zoom
        ReaderWeb.view = view
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.onLink = onLink
        context.coordinator.onHoverLink = onHoverLink
        context.coordinator.onLoaded = onLoaded
        context.coordinator.scrollToOpenCard = scrollToOpenCard
        if let topInset, context.coordinator.topInset != topInset {
            context.coordinator.topInset = topInset
            context.coordinator.applyInset(view)
        }
        view.setValue(!transparent, forKey: "drawsBackground")
        let c = context.coordinator
        if c.avatars != avatars || c.darkBodies != darkBodies {
            c.avatars = avatars
            c.darkBodies = darkBodies
            c.applyExtras(view)
        }
        guard !html.isEmpty else { return }   // page still being built: keep showing the previous one
        // The CSP from MIME.safeHTML allows only data: images; widen it to https images on request.
        let html = remoteImages ? html.replacingOccurrences(of: "img-src data:", with: "img-src data: https:") : html
        guard context.coordinator.loaded != html else { return }
        context.coordinator.loaded = html
        let remote = remoteImages
        Task { @MainActor in
            guard let rules = await HTMLView.ruleList(remoteImages: remote) else { return }  // never render without the block rule
            view.configuration.userContentController.removeAllContentRuleLists()
            view.configuration.userContentController.add(rules)
            view.loadHTMLString(html, baseURL: nil)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var loaded: String?
        var onLink: ((URL) -> Void)?
        var onHoverLink: ((String?) -> Void)?
        var onLoaded: (() -> Void)?

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            let s = message.body as? String ?? ""
            onHoverLink?(s.isEmpty ? nil : s)
        }
        var scrollToOpenCard = false
        var topInset: CGFloat?
        var avatars: [String: String] = [:]
        var darkBodies = false

        /// Dark bodies and sender pictures, applied to the loaded page (and again after each load).
        func applyExtras(_ webView: WKWebView) {
            let map = (try? JSONSerialization.data(withJSONObject: avatars)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            webView.evaluateJavaScript("""
                (function(m,d){var p=document.querySelector('.mbv-page');if(p)p.classList.toggle('mbv-darkmode',d);
                document.querySelectorAll('span.mbv-av[data-addr]').forEach(function(e){var u=m[e.dataset.addr];if(!u)return;
                var i=document.createElement('img');i.className='mbv-av';i.alt='';i.setAttribute('aria-hidden','true');i.src=u;e.replaceWith(i);});})(\(map),\(darkBodies))
                """)
        }

        // App-side scripts; the page's own JavaScript stays disabled.
        func applyInset(_ webView: WKWebView) {
            guard let topInset else { return }
            webView.evaluateJavaScript("""
                (function(){var p=document.querySelector('.mbv-page');if(p){p.style.setProperty('padding-top','\(Int(topInset))px','important');p.style.opacity='1';}})()
                """)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            applyExtras(webView)   // before the inset reveals the page, so Dark Mode never flashes white
            applyInset(webView)
            onLoaded?()
            if scrollToOpenCard {
                webView.evaluateJavaScript("document.querySelector('.mbv-card[open]')?.scrollIntoView()")
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                if url.scheme?.hasPrefix("mboxviewer-") == true {
                    onLink?(url)
                    decisionHandler(.cancel)
                    return
                }
                if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}

/// The reader's web view, for menu commands: Find, zoom and Print (S-023). There is one reader per window.
@MainActor
enum ReaderWeb {
    static weak var view: WKWebView?
    /// Page zoom; kept for the session, applied to every message.
    static var zoom = 1.0 { didSet { view?.pageZoom = zoom } }

    static func zoom(by step: Double) { zoom = step == 0 ? 1 : min(max(zoom + step, 0.5), 3) }

    /// Selects and scrolls to the next match; calls back whether there was one.
    static func find(_ text: String, backwards: Bool = false, found: ((Bool) -> Void)? = nil) {
        guard let view, !text.isEmpty else { return }
        let c = WKFindConfiguration()
        c.backwards = backwards
        c.wraps = true
        view.find(text, configuration: c) { found?($0.matchFound) }
    }

    static func print() {
        guard let view, let window = view.window else { return }
        let op = view.printOperation(with: .shared)
        op.view?.frame = view.bounds   // WKWebView prints a blank page without a frame
        op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }
}

/// Find in Message: a small bar over the reader (⌥⌘F); Return finds the next match, Escape closes it.
struct FindBar: View {
    @Environment(AppModel.self) var model
    @FocusState private var focused: Bool
    @State private var missing = false

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Find in Message", text: $model.findText)
                .textFieldStyle(.plain)
                .frame(width: 200)
                .focused($focused)
                .onSubmit { go(false) }
            if missing { Text("Not Found").font(.caption).foregroundStyle(.secondary) }
            Button { go(true) } label: { Label("Previous Match", systemImage: "chevron.left") }
                .help("Find the previous match (⇧⌘G)")
            Button { go(false) } label: { Label("Next Match", systemImage: "chevron.right") }
                .help("Find the next match (⌘G)")
            Button("Done") { model.showFind = false }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, Space.lg).padding(.vertical, Space.sm)
        .glassCapsule()
        .onAppear { focused = true }
        .onExitCommand { model.showFind = false }
        .onChange(of: model.findText) { go(false) }
    }

    func go(_ back: Bool) {
        if model.findText.isEmpty { missing = false; return }
        ReaderWeb.find(model.findText, backwards: back) { missing = !$0 }
    }
}
