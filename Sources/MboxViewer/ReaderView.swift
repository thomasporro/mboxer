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
        let view = WKWebView(frame: .zero, configuration: cfg)
        view.navigationDelegate = context.coordinator
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.onLink = onLink
        context.coordinator.scrollToOpenCard = scrollToOpenCard
        if let topInset, context.coordinator.topInset != topInset {
            context.coordinator.topInset = topInset
            context.coordinator.applyInset(view)
        }
        view.setValue(!transparent, forKey: "drawsBackground")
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

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loaded: String?
        var onLink: ((URL) -> Void)?
        var scrollToOpenCard = false
        var topInset: CGFloat?

        // App-side scripts; the page's own JavaScript stays disabled.
        func applyInset(_ webView: WKWebView) {
            guard let topInset else { return }
            webView.evaluateJavaScript("""
                (function(){var p=document.querySelector('.mbv-page');if(p){p.style.setProperty('padding-top','\(Int(topInset))px','important');p.style.opacity='1';}})()
                """)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            applyInset(webView)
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
