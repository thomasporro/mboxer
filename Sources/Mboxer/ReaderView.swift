import AppKit
import SwiftUI
import WebKit

/// HTML body view: no JavaScript, no persistent storage, and every remote load blocked twice over
/// (CSP from MIME.safeHTML plus a WebKit content rule). Clicked links open in the default browser.
struct HTMLView: NSViewRepresentable {
    let html: String
    var remoteImages = false
    /// Called for clicked mboxer-… links (attachments in the conversation view).
    var onLink: ((URL) -> Void)? = nil
    /// After loading, scroll to the open card (the newest email of a conversation).
    var scrollToOpenCard = false
    /// No white page behind the content, so the window (and glass) shows through.
    var transparent = false
    /// Top padding of the page (room for a floating header), applied without reloading.
    var topInset: CGFloat? = nil
    /// Page zoom: the app's text size (S-080).
    var zoom: CGFloat = 1
    /// Sender pictures (lowercased address -> data URI) swapped in for the initials, without reloading.
    var avatars: [String: String] = [:]
    /// Recolour simple email bodies for Dark Mode, without reloading.
    var darkBodies = false
    /// Normalized search words/phrases to highlight inside `.mbv-body`, without reloading (S-051).
    var highlights: [String] = []
    /// Attachment chips whose text matches the search ("card/index" -> the matched words), marked without reloading (S-074).
    var attachmentHits: [String: String] = [:]
    /// The URL of the link under the pointer, nil when it leaves (shown so people see where a link really goes).
    var onHoverLink: ((String?) -> Void)? = nil
    /// Called once WebKit has laid out a loaded page (the reader hides its loading skeleton).
    var onLoaded: (() -> Void)? = nil
    /// Opens and scrolls to one card (an Ask source, S-122) each time `nonce` changes, without reloading.
    var reveal = CardReveal()
    /// Card index -> HTML for its sender panel's last line (Check senders online, S-124), without reloading.
    var online: [Int: String] = [:]
    struct CardReveal: Equatable { var card = -1; var nonce = 0 }

    /// Runs in WebKit's isolated client world, so it works while the page's own JavaScript stays disabled. Escape closes
    /// an open sender-check panel (S-116).
    private static let hoverScript = """
    document.addEventListener('mouseover',function(e){var a=e.target.closest&&e.target.closest('a[href]');
    var h=a&&!/^mboxer-/.test(a.href)?a.href:'';window.webkit.messageHandlers.hoverLink.postMessage(h)},true);
    document.documentElement.addEventListener('mouseleave',function(){window.webkit.messageHandlers.hoverLink.postMessage('')});
    document.addEventListener('keydown',function(e){if(e.key==='Escape'){document.querySelectorAll('.mbv-tt:checked').forEach(function(c){c.checked=false})}});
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
            forIdentifier: remoteImages ? "MboxerBlockRemoteButImages" : "MboxerBlockRemote",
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
        view.pageZoom = zoom
        view.navigationDelegate = context.coordinator
        ReaderWeb.view = view
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.onLink = onLink
        context.coordinator.onHoverLink = onHoverLink
        context.coordinator.onLoaded = onLoaded
        context.coordinator.scrollToOpenCard = scrollToOpenCard
        if view.pageZoom != zoom { view.pageZoom = zoom }
        // The inset is in points; CSS pixels grow with page zoom, so divide by it.
        if let topInset, context.coordinator.topInset != topInset / zoom || context.coordinator.zoom != zoom {
            context.coordinator.topInset = topInset / zoom
            context.coordinator.zoom = zoom
            context.coordinator.applyInset(view)
        }
        view.setValue(!transparent, forKey: "drawsBackground")
        let c = context.coordinator
        if c.avatars != avatars || c.darkBodies != darkBodies {
            c.avatars = avatars
            c.darkBodies = darkBodies
            c.applyExtras(view)
        }
        if c.highlights != highlights {
            c.highlights = highlights
            c.applyHighlights(view)
        }
        if c.online != online {
            c.online = online
            c.applyOnline(view)
        }
        if c.revealed != reveal.nonce {
            c.revealed = reveal.nonce
            c.reveal(view, card: reveal.card)
        }
        if c.attachmentHits != attachmentHits {
            c.attachmentHits = attachmentHits
            c.applyAttachmentHits(view)
        }
        guard !html.isEmpty else { return }   // page still being built: keep showing the previous one
        // Compared before the page is rewritten below: with its pictures inside it can be tens of MB, and this runs often.
        guard c.loaded != html || c.loadedRemote != remoteImages else { return }
        c.loaded = html
        c.loadedRemote = remoteImages
        // The CSP from MIME.safeHTML allows only data: images; widen it to https images on request. Many senders
        // still link http images (SendGrid logos): upgrade-insecure-requests fetches those over https instead.
        let html = remoteImages
            ? html.replacingOccurrences(of: "img-src data:", with: "upgrade-insecure-requests; img-src data: https:") : html
        let remote = remoteImages
        Task { @MainActor in
            guard let rules = await HTMLView.ruleList(remoteImages: remote) else { return }  // never render without the block rule
            view.configuration.userContentController.removeAllContentRuleLists()
            view.configuration.userContentController.add(rules)
            view.loadHTMLString(html, baseURL: nil)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var loaded: String?   // the page as built, before remote images are allowed
        var loadedRemote = false
        var onLink: ((URL) -> Void)?
        var onHoverLink: ((String?) -> Void)?
        var onLoaded: (() -> Void)?

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            let s = message.body as? String ?? ""
            onHoverLink?(s.isEmpty ? nil : s)
        }
        var scrollToOpenCard = false
        var topInset: CGFloat?
        var zoom: CGFloat = 1
        var avatars: [String: String] = [:]
        var darkBodies = false
        var highlights: [String] = []
        var attachmentHits: [String: String] = [:]

        /// Marks chips of attachments whose text matches the search, with a tooltip and a VoiceOver note.
        func applyAttachmentHits(_ webView: WKWebView) {
            let json = (try? JSONSerialization.data(withJSONObject: attachmentHits)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            webView.evaluateJavaScript("""
                (function(h){document.querySelectorAll('.mbv-att').forEach(function(s){var a=s.querySelector('a.mbv-open');if(!a)return;
                if(a.dataset.title===undefined){a.dataset.title=a.title;a.dataset.aria=a.getAttribute('aria-label')||'';}
                var w=h[a.getAttribute('href').replace('mboxer-open:','')];s.classList.toggle('mbv-att-hit',!!w);
                a.title=w?'Contains “'+w+'”':a.dataset.title;a.setAttribute('aria-label',w?a.dataset.aria+', matches search':a.dataset.aria);});})(\(json))
                """)
        }

        /// Highlights active search terms in `.mbv-body` text nodes (case- and accent-insensitive), without reloading.
        func applyHighlights(_ webView: WKWebView) {
            let json = (try? JSONSerialization.data(withJSONObject: highlights)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            webView.evaluateJavaScript("""
                (function(terms){
                document.querySelectorAll('mark.mbv-hit').forEach(function(m){var p=m.parentNode;if(!p)return;
                while(m.firstChild)p.insertBefore(m.firstChild,m);p.removeChild(m);p.normalize();});
                if(!terms||!terms.length)return;
                function fold(s){var f='',st=[],en=[],sp=false;
                for(var i=0;i<s.length;i++){var ch=s[i];
                if(/\\s/.test(ch)){if(!sp){f+=' ';st.push(i);en.push(i+1);sp=true;}else if(en.length){en[en.length-1]=i+1;}continue;}
                sp=false;var b=ch.normalize('NFD').replace(/[\\u0300-\\u036f]/g,'').toLowerCase();
                if(!b){if(en.length)en[en.length-1]=i+1;continue;}
                for(var j=0;j<b.length;j++){f+=b[j];st.push(i);en.push(i+1);}}
                return {f:f,s:st,e:en};}
                var first=null;
                document.querySelectorAll('.mbv-body').forEach(function(body){
                if(body.querySelector('.mbv-enc'))return;
                var nodes=[],w=document.createTreeWalker(body,NodeFilter.SHOW_TEXT,null),n;
                while((n=w.nextNode())){var p=n.parentElement;if(!p||p.closest('script,style,mark,.mbv-enc'))continue;
                if(n.nodeValue&&n.nodeValue.trim())nodes.push(n);}
                nodes.forEach(function(node){var text=node.nodeValue,m=fold(text),ranges=[],pos=0;
                while(pos<m.f.length){var ba=-1,bl=0;
                for(var ti=0;ti<terms.length;ti++){var t=terms[ti],at=m.f.indexOf(t,pos);
                if(at!==-1&&(ba===-1||at<ba||(at===ba&&t.length>bl))){ba=at;bl=t.length;}}
                if(ba===-1)break;ranges.push([m.s[ba],m.e[ba+bl-1]]);pos=ba+bl;}
                if(!ranges.length)return;
                var frag=document.createDocumentFragment(),cur=0;
                ranges.forEach(function(r){if(r[0]>cur)frag.appendChild(document.createTextNode(text.slice(cur,r[0])));
                var mk=document.createElement('mark');mk.className='mbv-hit';mk.textContent=text.slice(r[0],r[1]);
                if(!first&&node.parentElement&&node.parentElement.closest('.mbv-card[open]'))first=mk;
                frag.appendChild(mk);cur=r[1];});
                if(cur<text.length)frag.appendChild(document.createTextNode(text.slice(cur)));
                node.parentNode.replaceChild(frag,node);});});
                if(first)first.scrollIntoView({block:'nearest'});
                })(\(json))
                """)
        }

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
        var revealed = 0
        var online: [Int: String] = [:]

        func applyOnline(_ webView: WKWebView) {
            let json = (try? JSONSerialization.data(withJSONObject: Dictionary(uniqueKeysWithValues: online.map { (String($0), $1) })))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            webView.evaluateJavaScript("(function(m){for(var k in m){var e=document.getElementById('mbv-on'+k);if(e)e.innerHTML=m[k];}})(\(json))")
        }

        func reveal(_ webView: WKWebView, card: Int) {
            let how = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? "auto" : "smooth"
            webView.evaluateJavaScript("""
                (function(k,inset){var c=document.querySelectorAll('.mbv-card')[k];if(!c)return;c.open=true;
                window.scrollTo({top:c.getBoundingClientRect().top+window.scrollY-inset,behavior:'\(how)'});})(\(card),\(Int(topInset ?? 0)))
                """)
        }

        func applyInset(_ webView: WKWebView) {
            guard let topInset else { return }
            webView.evaluateJavaScript("""
                (function(){var p=document.querySelector('.mbv-page');if(p){p.style.setProperty('padding-top','\(Int(topInset))px','important');p.style.opacity='1';}})()
                """)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            applyExtras(webView)   // before the inset reveals the page, so Dark Mode never flashes white
            applyInset(webView)
            applyHighlights(webView)
            applyAttachmentHits(webView)
            applyOnline(webView)
            onLoaded?()
            if scrollToOpenCard {
                webView.evaluateJavaScript("document.querySelector('.mbv-card[open]')?.scrollIntoView()")
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                if url.scheme?.hasPrefix("mboxer-") == true {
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
            if missing { Text("Not Found").scaledFont(.caption).foregroundStyle(.secondary) }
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
