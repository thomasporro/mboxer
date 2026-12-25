import AppKit
import MboxCore
import SwiftUI

struct ConversationItem: Identifiable {
    let meta: MessageMeta
    let msg: ParsedMessage
    var id: Int { meta.id }
}

/// One email or a whole conversation as one page: a glass card per email (oldest first, newest open),
/// each with its quoted history folded. Cards and folds are plain HTML (<details>, checkbox): no JavaScript.
enum ConversationHTML {
    struct Options {
        var preferPlain = false   // show the plain-text version when an email has both
        func plain(_ msg: ParsedMessage) -> Bool { preferPlain && msg.plainText != nil }
        var opaque = false        // Reduce Transparency
        var remoteLoaded = false  // remote images allowed: no "Remote images blocked" note (S-084)
        var theme = Theme.system  // the cards' fill and the accent (Settings › Theme)
    }
    // Dark bodies and sender pictures are applied by HTMLView with a script, so changing them never reloads the page.

    static func esc(_ s: String) -> String { MIME.escapeHTML(s) }

    static func build(_ items: [ConversationItem], topInset: Int, options: Options) -> String {
        var hues: [Double] = []
        for it in items.reversed() {
            let h = stableHue(emailAddress(it.meta.from))
            if !hues.contains(h) { hues.append(h) }
        }
        var out = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src data:; style-src 'unsafe-inline'; font-src data:\">"
            + css(topInset: topInset, hues: hues, opaque: options.opaque, theme: options.theme) + partsCSS + Quote.css
        out += "<div class=\"mbv-page\">"
        for k in items.indices.reversed() {   // newest on top, opened; k stays the index into items (attachment links)
            out += card(items[k], index: k, open: k == items.count - 1, exportButton: items.count > 1, options: options)
        }
        return out + "</div>"
    }

    /// `exportButton`: a per-email Export button, in conversations only (a single email has the header's).
    static func card(_ it: ConversationItem, index k: Int, open: Bool, exportButton: Bool, options: Options) -> String {
        let m = it.meta
        let (body, simple) = bodyHTML(it.msg, id: "\(m.id)", forward: Quote.isForward(m.subject), options: options)
        let fromRaw = it.msg.root.header("From") ?? m.from
        let addr = emailAddress(MIME.decodeWords(fromRaw))
        let initials = initialsOf(m.sender)
        let rcpts = [("To", String(localized: "To")), ("Cc", String(localized: "Cc")), ("Bcc", String(localized: "Bcc"))]
            .map { recipients($1, it.msg.root.header($0)) }.joined()
        let atts = attachmentChips(it.msg, card: k, offset: 0, options: options)
        let forwards = forwardedHTML(it.msg, card: k, options: options)
        let trust = trust(it.msg, card: k)
        let c = AvatarColor.rgb(hue: stableHue(addr))
        let bg = "rgb(\(Int(c.r * 255)),\(Int(c.g * 255)),\(Int(c.b * 255)))"
        return """
        <details class="mbv-card\(open ? " mbv-start" : "")"\(open ? " open" : "")>
        <summary class="mbv-head">
        <span class="mbv-av" data-addr="\(esc(addr.lowercased()))" aria-hidden="true" style="background:\(bg)">\(esc(initials))</span>
        <span class="mbv-who"><b>\(esc(m.sender))</b>\(trust.badge) <span class="mbv-addr">\(esc(addr == m.sender ? "" : addr))</span>\(signedTag(it.msg))</span>
        <span class="mbv-date">\(esc(m.date.map { Fmt.medium.string(from: $0) } ?? ""))</span>
        \(exportButton ? "<a class=\"mbv-exp\" href=\"mboxer-export:\(k)\" title=\"\(String(localized: "Export this message as a PDF or email file"))\" aria-label=\"Export message from \(esc(m.sender))\">\(exportIcon)</a>" : "")
        <span class="mbv-snip">\(esc(snippet(it.msg)))</span>
        </summary>
        \(rcpts.isEmpty ? "" : "<div class=\"mbv-rcpts\">\(rcpts)</div>")
        \(trust.panel)
        \(remoteNote(it.msg, options))
        \(eventHTML(it.msg.event))
        <div class="mbv-body\(simple ? " mbv-simple" : "")">\(body)</div>
        \(forwards)
        \(atts.isEmpty ? "" : "<div class=\"mbv-atts\" role=\"group\" aria-label=\"\(String(localized: "Attachments"))\">\(atts)</div>")
        </details>
        """
    }

    /// "Remote images blocked · Load Once" on an email whose pictures come from the internet (S-084). The first link opens
    /// Settings › Privacy with Load remote images highlighted.
    static func remoteNote(_ msg: ParsedMessage, _ options: Options) -> String {
        guard msg.hasRemoteImages, !options.remoteLoaded, !options.plain(msg) else { return "" }
        return """
        <div class="mbv-remote" role="note"><a href="mboxer-privacy:" title="\(String(localized: "Choose whether emails load remote images"))">\(shieldIcon)\(String(localized: "Remote images blocked"))</a>\
        <a class="mbv-remote-load" href="mboxer-loadremote:" title="\(String(localized: "Fetches the images from the internet for this email; the sender can see that you opened it"))">\(String(localized: "Load Once"))</a></div>
        """
    }

    static let shieldIcon = "<svg viewBox=\"0 0 16 16\" aria-hidden=\"true\"><path d=\"M8 1.5l5 2v4c0 3.2-2.2 5.8-5 7-2.8-1.2-5-3.8-5-7v-4z\"/><path d=\"M5.5 8l1.8 1.8L10.8 6\"/></svg>"

    /// A document with a down arrow: the same idea as the toolbar's Export symbol (arrow.down.doc).
    static let exportIcon = "<svg viewBox=\"0 0 16 16\" aria-hidden=\"true\"><path d=\"M4 1.5h5.5L13 5v9.5H4z\"/><path d=\"M9.5 1.5V5H13\"/><path d=\"M8.5 7.5v5M6.5 10.5l2 2 2-2\"/></svg>"

    /// "To  Anna, Bruno, Carla and 12 others ▸": click to see every name with its address.
    static func recipients(_ label: String, _ raw: String?) -> String {
        guard let raw else { return "" }
        let entries = addressEntries(raw)
        guard !entries.isEmpty else { return "" }
        let names = entries.map(\.name)
        let short = names.count > 4
            ? names.prefix(3).map(esc).joined(separator: ", ") + " <span class=\"mbv-more\">\(String(localized: "and \(names.count - 3) others"))</span>"
            : names.map(esc).joined(separator: ", ")
        let full = entries.map { e in
            "<li>\(esc(e.name))\(e.addr == e.name ? "" : " <span class=\"mbv-mail\">\(esc(e.addr))</span>")</li>"
        }.joined()
        return """
        <details class="mbv-rcpt"><summary><span class="mbv-k">\(label)</span><span class="mbv-names">\(short)</span></summary>\
        <ul class="mbv-full" aria-label="\(label) recipients">\(full)</ul></details>
        """
    }

    /// The new text of a reply, without its quoted history, on one line.
    static func snippet(_ msg: ParsedMessage) -> String {
        if msg.security == .encrypted { return String(localized: "This email is encrypted.") }
        let t = msg.searchText
        let own = Quote.textStart(t).map { String(t[..<$0]) } ?? t
        return String(own.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(160))
    }

    static func css(topInset: Int, hues: [Double], opaque: Bool, theme: Theme = .system) -> String {
        let h = (hues + [0.58, 0.83, 0.12]).prefix(3).map { Int($0 * 360) }
        // Reduce Transparency: solid cards, no blur.
        let themed = theme.css(opaque: opaque)
        let lightCard = themed?.lightCard ?? (opaque ? "#f2f2f5" : "rgba(242,242,247,.78)")   // grey, not white: the white body and chips stand out on it
        let darkCard = themed?.darkCard ?? (opaque ? "#2c2c30" : "rgba(44,44,48,.55)")
        let accent = themed.map { ";--focus:\($0.accent);--accent:\($0.accent)" } ?? ""
        let blur = opaque ? "none" : "blur(28px) saturate(180%)"
        return """
        <style>
        :root{color-scheme:light dark;--card:\(lightCard);--edge:rgba(0,0,0,.1);--text:#1d1d1f;--dim:#5e5e63;
        --chip:rgba(255,255,255,.85);--chip-edge:rgba(0,0,0,.14);--hover:rgba(0,0,0,.05);--focus:#0064d1\(accent)}
        @media (prefers-color-scheme:dark){:root{--card:\(darkCard);--edge:rgba(255,255,255,.16);--text:#f5f5f7;--dim:#b4b4b9;
        --chip:rgba(255,255,255,.12);--chip-edge:rgba(255,255,255,.22);--hover:rgba(255,255,255,.07);--focus:#4da3ff\(accent)}}
        @media (prefers-contrast:more){:root{--edge:#888;--dim:var(--text);--chip-edge:#888}}
        /* An email's <body>/<html> attributes merge onto the page's own (their class still serves the email's CSS);
           its inline layout must not resize or move the page (a body max-width:700px shrank the reader). */
        html,body{margin:0!important;padding:0!important;background:transparent!important;width:auto!important;min-width:0!important;
        max-width:none!important;display:block!important;position:static!important;float:none!important;transform:none!important}
        /* No ::-webkit-scrollbar styles: the page keeps macOS overlay scrollers, which take no width (no strip on the right).
           With scroll bars always shown, the gutter stays reserved on short threads too, so cards line up with the header. */
        html{scrollbar-gutter:stable}
        @keyframes mbv-in{to{opacity:1}}
        .mbv-page{padding:\(topInset)px 12px 12px 12px!important;box-sizing:border-box!important;min-height:100vh;font:13px -apple-system,sans-serif;
        opacity:0;animation:mbv-in 0s linear .8s forwards;   /* shown by the app once placed under the header; fallback after .8 s */
        background:radial-gradient(55% 45% at 0% 0%,hsla(\(h[0]),85%,60%,.28),transparent),
        radial-gradient(50% 45% at 100% 35%,hsla(\(h[1]),85%,60%,.22),transparent),
        radial-gradient(60% 50% at 25% 100%,hsla(\(h[2]),85%,60%,.20),transparent);background-attachment:fixed}
        .mbv-card{display:block!important;width:auto!important;max-width:100%!important;box-sizing:border-box;margin:0 0 12px!important;border-radius:24px;overflow:hidden;color:var(--text);background:var(--card);
        -webkit-backdrop-filter:\(blur);backdrop-filter:\(blur);border:1px solid var(--edge);
        box-shadow:0 10px 30px rgba(0,0,0,.14),inset 0 1px 0 rgba(255,255,255,.25)}
        .mbv-head{list-style:none;cursor:pointer;padding:12px 16px;display:grid;grid-template-columns:32px minmax(min(40%,8em),1fr) minmax(0,auto);column-gap:12px;align-items:center;border-radius:24px}
        .mbv-card:not([open])>.mbv-head:hover{background:var(--hover)}   /* open cards: the To/Cc rows below have their own hover */
        .mbv-head:focus-visible,.mbv-card a:focus-visible,.mbv-l:focus-visible{outline:3px solid var(--focus)!important;outline-offset:2px}
        .mbv-head::-webkit-details-marker{display:none}
        .mbv-av{width:32px;height:32px;border-radius:50%;object-fit:cover;display:block;color:#fff!important;font:600 12px/32px -apple-system,sans-serif;text-align:center;
        box-shadow:inset 0 1px 1px rgba(255,255,255,.4),0 2px 6px rgba(0,0,0,.2)}
        .mbv-who{display:flex;align-items:center;min-width:0;overflow:hidden;white-space:nowrap;color:var(--text)!important;container-type:inline-size}
        @container (max-width:200px){.mbv-bt{display:none}}   /* narrow: the badge keeps its icon */   /* name and address shrink; badges never (S-116) */
        .mbv-who b{color:var(--text)!important;flex:0 0 auto;max-width:60%;overflow:hidden;text-overflow:ellipsis}
        .mbv-who .mbv-addr{flex:1 1 0;min-width:0;overflow:hidden;text-overflow:ellipsis;margin-left:4px}
        .mbv-who .mbv-badge,.mbv-who .mbv-sig{flex:0 0 auto}
        .mbv-addr,.mbv-date,.mbv-snip{color:var(--dim)!important}
        .mbv-date{white-space:nowrap;font-size:12px;overflow:hidden;text-overflow:ellipsis;min-width:0}   /* narrow pane or big text: the name keeps room */
        .mbv-head:has(.mbv-exp){grid-template-columns:32px minmax(min(40%,8em),1fr) minmax(0,auto) auto}   /* conversations: a column for Export */
        .mbv-exp{display:inline-flex;width:24px;height:24px;margin:-4px -8px -4px -4px;border-radius:50%;align-items:center;justify-content:center;color:var(--dim)!important}
        .mbv-exp:hover{background:var(--hover);color:var(--text)!important}
        .mbv-exp:focus-visible{outline:3px solid var(--focus)!important}
        .mbv-exp svg{width:16px;height:16px;fill:none;stroke:currentColor;stroke-width:1.5;stroke-linecap:round;stroke-linejoin:round}   /* grid: ok icon stroke width */
        .mbv-snip{grid-column:2/-1;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-size:12px}
        .mbv-card[open] .mbv-snip{display:none}
        .mbv-remote{margin:0 16px 8px 48px;font-size:12px;line-height:22px}
        .mbv-remote a{display:inline-flex;align-items:center;gap:4px;white-space:nowrap;vertical-align:middle;color:var(--dim)!important;
        text-decoration:none!important;border-radius:999px;padding:0 8px;margin-right:4px;background:var(--chip);border:1px solid var(--chip-edge)}
        .mbv-remote a:hover{color:var(--text)!important}
        .mbv-remote a.mbv-remote-load{color:var(--focus)!important;background:none;border-color:transparent}
        .mbv-remote a:focus-visible{outline:3px solid var(--focus)!important}
        .mbv-remote svg{width:13px;height:13px;fill:none;stroke:currentColor;stroke-width:1.4;stroke-linejoin:round;stroke-linecap:round}   /* grid: ok icon stroke width */
        .mbv-body{margin:0 8px 8px;padding:12px 16px;background:#fff;color:#222;border-radius:16px;overflow-x:auto}
        .mbv-body pre{white-space:pre-wrap;font:inherit;margin:0}
        details.mbv-q>summary{list-style:none}
        details.mbv-q>summary::-webkit-details-marker{display:none}
        .mbv-atts{padding:4px 12px 12px;display:flex;flex-wrap:wrap;gap:8px}
        .mbv-att{display:inline-flex;align-items:center;gap:2px;padding:2px 2px 2px 4px;border-radius:999px;
        background:var(--chip);border:1px solid var(--chip-edge);box-shadow:0 2px 8px rgba(0,0,0,.08)}
        .mbv-atts a,.mbv-atts a:link,.mbv-atts a:visited,.mbv-atts a:hover{color:var(--text)!important;text-decoration:none!important;
        font:12px/1.2 -apple-system,sans-serif!important;background:none!important}
        .mbv-open{display:inline-flex;align-items:center;gap:4px;padding:4px 8px;border-radius:999px}
        .mbv-open:hover,.mbv-dl:hover{background:var(--hover)!important}
        .mbv-name{max-width:280px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-weight:500}
        .mbv-size{color:var(--dim)!important}
        .mbv-dl{display:inline-flex!important;width:24px;height:24px;border-radius:50%;align-items:center;justify-content:center;font-size:14px!important}
        .mbv-rcpts{margin-top:-8px;padding:0 16px 8px 56px;font-size:12px;line-height:20px;color:var(--dim)}
        .mbv-rcpt>summary{cursor:pointer;color:var(--dim)!important;border-radius:6px;padding:0 4px;list-style:none;
        display:grid;grid-template-columns:28px minmax(0,1fr);width:fit-content;max-width:100%;box-sizing:border-box}
        .mbv-rcpt>summary::-webkit-details-marker{display:none}
        .mbv-rcpt>summary:hover{background:var(--hover)}
        .mbv-rcpt>summary .mbv-names{overflow:hidden;white-space:nowrap;text-overflow:ellipsis}
        .mbv-rcpt>summary .mbv-names::after{content:"";display:inline-block;width:4px;height:4px;margin:0 2px 2px 7px;
        border-right:1.5px solid var(--dim);border-bottom:1.5px solid var(--dim);transform:rotate(-45deg);transition:transform .15s}
        .mbv-rcpt[open]>summary .mbv-names::after{transform:rotate(45deg)}
        @media (prefers-reduced-motion:reduce){.mbv-rcpt>summary .mbv-names::after{transition:none}}
        /* A card the reader opens eases its content in (Motion.ui: 0.25 s); the card that starts open never animates. */
        @keyframes mbv-open{from{opacity:0;transform:translateY(-4px)}}
        .mbv-card:not(.mbv-start)[open]>:not(summary),.mbv-rcpt[open]>.mbv-full{animation:mbv-open .25s ease-out}
        @media (prefers-reduced-motion:reduce){@keyframes mbv-open{from{opacity:0}}}
        .mbv-rcpt>.mbv-full{margin-left:32px}
        .mbv-rcpt>summary:focus-visible{outline:3px solid var(--focus)!important}
        .mbv-k{font-weight:500;color:var(--dim)!important}
        .mbv-names{color:var(--text)!important}
        .mbv-more{text-decoration:underline;text-underline-offset:2px}
        .mbv-full{margin:4px 0 8px 0;padding:8px 12px;list-style:none;border-radius:12px;background:var(--chip);border:1px solid var(--chip-edge);
        columns:2 260px;column-gap:16px;color:var(--text)!important}
        .mbv-full li{break-inside:avoid;padding:1px 0}
        .mbv-mail{color:var(--dim)!important}
        .mbv-empty{color:#6e6e73;font-style:italic;margin:0}
        .mbv-darkmode .mbv-body.mbv-simple{background:#1f1f22;color:#e6e6e6}
        .mbv-darkmode .mbv-body.mbv-simple *{color:inherit!important;background-color:transparent!important;border-color:#555!important}
        .mbv-darkmode .mbv-body.mbv-simple a,.mbv-darkmode .mbv-body.mbv-simple a *{color:#6cb6ff!important}
        mark.mbv-hit{background:rgba(255,212,59,.55)!important;color:inherit!important;border-radius:4px;padding:0 2px}
        .mbv-att.mbv-att-hit{background:rgba(255,212,59,.55)!important;border-color:rgba(200,150,0,.6)!important}
        @media (prefers-color-scheme:dark){.mbv-att.mbv-att-hit{background:rgba(255,200,40,.3)!important}}
        .mbv-darkmode .mbv-body.mbv-simple mark.mbv-hit{background:rgba(255,200,40,.35)!important;color:inherit!important}
        </style>
        """
    }
}

/// Reader for one email or a conversation: a floating glass header over the scrolling glass cards.
struct ConversationView: View {
    @Environment(AppModel.self) var model
    let items: [ConversationItem]
    /// The next email is still being parsed; `items` is the previous one.
    var pending = false
    @AppStorage("alwaysLoadRemoteImages") private var alwaysLoadRemoteImages = false
    @AppStorage("preferPlainText") private var preferPlain = false
    @AppStorage("darkSimpleEmails") private var darkSimpleEmails = true
    @AppStorage("loadAvatars") private var loadAvatars = false
    @AppStorage(TextSize.key) private var textStep = 0
    @AppStorage(Summarise.key) private var useAI = true   // read in body, so turning it off in Settings redraws (S-121)
    @ObservedObject private var avatarStore = AvatarStore.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openSettings) private var openSettings
    @State private var headerHeight: CGFloat = 0
    @State private var page = ""            // built off the main thread once per PageKey
    @State private var hoverLink: String?   // where the link under the pointer goes (S-027)
    @State private var pageKey: PageKey?    // what `page` was built for
    @State private var shownKey: PageKey?   // what WebKit has finished drawing
    @State private var slow = false         // loading for over 150 ms: show the skeleton
    @State private var attachmentHits: [String: String] = [:]   // chips whose attachment text matches the search (S-074)
    @State private var reveal = HTMLView.CardReveal()   // an Ask source clicked (S-122)
    @AppStorage(OnlineCheck.key) private var checkOnline = false
    @State private var online: [Int: OnlineCheck.Outcome] = [:]   // card -> Check senders online (S-124)

    struct PageKey: Hashable { let ids: [Int]; let preferPlain: Bool; let opaque: Bool; let remote: Bool; let theme: Theme }

    var newestID: Int { items.last?.id ?? -1 }
    var single: Bool { items.count == 1 }
    var remoteImages: Bool { alwaysLoadRemoteImages || model.remoteImagesID == newestID }
    /// "card/index" -> the first search term found in that attachment's text.
    nonisolated static func attachmentHits(_ items: [ConversationItem], _ terms: [String]) -> [String: String] {
        var out: [String: String] = [:]
        for (k, it) in items.enumerated() where !it.meta.attachments.isEmpty {
            for (i, part) in it.msg.allAttachments.enumerated() {
                guard let text = part.documentText.map(MboxSearch.normalize) else { continue }
                if let t = terms.first(where: text.contains) { out["\(k)/\(i)"] = t }
            }
        }
        return out
    }

    var ownLabels: [String] { single ? items[0].meta.labels.filter(GmailLabels.isUser) : [] }

    var body: some View {
        let key = PageKey(ids: items.map(\.id), preferPlain: preferPlain, opaque: reduceTransparency, remote: remoteImages, theme: ThemeStore.shared.theme)
        ZStack(alignment: .top) {
            // The page starts below the floating header; its measured height is applied without reloading.
            HTMLView(html: page, remoteImages: remoteImages, onLink: { url in openLink(url) },
                     transparent: true,
                     topInset: headerHeight > 0 ? headerHeight + 12 : nil,
                     zoom: TextSize.scale(textStep),
                     avatars: avatarURIs, darkBodies: darkSimpleEmails && colorScheme == .dark,
                     highlights: SearchQuery(model.searchText + " " + model.quickFind.marks(for: model.selection)).highlightTerms,
                     attachmentHits: attachmentHits,
                     onHoverLink: { hoverLink = $0 },
                     onLoaded: { shownKey = pageKey },
                     reveal: reveal,
                     online: Dictionary(uniqueKeysWithValues: items.indices.map { ($0, ConversationHTML.online(online[$0], on: checkOnline)) }))
                .overlay(alignment: .bottomLeading) {
                    if let hoverLink {
                        Text(hoverLink).scaledFont(.caption).lineLimit(1).truncationMode(.middle)
                            .padding(.horizontal, Space.md).padding(.vertical, Space.xs)
                            .glassCapsule()
                            .padding(Space.md)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)   // VoiceOver already reads the link
                            .transition(.opacity)
                    }
                }
                .animation(Motion.quick, value: hoverLink == nil)
                .task(id: key) {
                    let items = items, options = ConversationHTML.Options(preferPlain: key.preferPlain, opaque: key.opaque, remoteLoaded: key.remote, theme: key.theme)
                    let built = await Task.detached(priority: .userInitiated) {
                        ConversationHTML.build(items, topInset: 120, options: options)
                    }.value
                    if Task.isCancelled { return }
                    page = built
                    if pageKey == key, shownKey != nil { shownKey = key }   // same page again: WebKit won't reload it
                    pageKey = key
                }
                .overlay {
                    if loading(key) && slow || Snapshot.forceLoading {
                        MessageSkeleton().padding(.top, headerHeight).background(Palette.pane)
                    }
                }
                .task(id: [model.searchText] + items.map { String($0.id) }) {
                    let terms = SearchQuery(model.searchText).highlightTerms, items = items
                    attachmentHits = terms.isEmpty ? [:] : await Task.detached(priority: .utility) { Self.attachmentHits(items, terms) }.value
                }
                .task(id: [model.file?.url.path ?? "", "\(checkOnline)"] + items.map { String($0.id) }) {   // one email after another, newest first
                    online = [:]
                    guard checkOnline, let file = model.file else { return }
                    for k in items.indices.reversed() {
                        let o = await OnlineCheck.check(items[k].meta, in: file)
                        if Task.isCancelled { return }
                        online[k] = o
                    }
                }
                .task(id: loading(key)) {
                    slow = false
                    guard loading(key) else { return }
                    try? await Task.sleep(for: .milliseconds(150))   // fast emails never flash a skeleton
                    if !Task.isCancelled { slow = true }
                }
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(alignment: .firstTextBaseline) {
                    Text(items.last?.msg.header("Subject") ?? String(localized: "(no subject)")).scaledFont(.title3, weight: .bold)
                        .lineLimit(2).textSelection(.enabled)
                    Spacer()
                    ExportMenu()
                        .labelStyle(.iconOnly)
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                }
                .gridProbe("subject", area: "reader header")
                if single {
                    if !ownLabels.isEmpty { LabelChips(labels: ownLabels).gridProbe("meta", area: "reader header") }
                } else {
                    Text("\(items.count) messages · " + participants).scaledFont(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).help(participants)
                        .gridProbe("meta", area: "reader header")
                }
                if useAI, Summarise.state != nil { aiRow }   // only where Apple Intelligence can run (S-118)
                if let summary = model.summary, summary.key == items.first?.id {
                    Divider()
                    SummaryPanel(summary: summary)
                }
                if useAI, model.threadAskKey != nil, model.threadAskKey == items.first?.id {
                    Divider()
                    ConversationAskPanel(ids: items.map(\.id)) { id in
                        // cards are newest first: the DOM index counts from the end of items
                        if let k = items.firstIndex(where: { $0.id == id }) { reveal = .init(card: items.count - 1 - k, nonce: reveal.nonce + 1) }
                    }
                }
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .gridArea("reader header", inset: Space.md)
            .glassPanel()
            .padding(.horizontal, Space.md)
            .padding(.top, Space.md)
            .clearsScroller()
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
        }
    }

    /// Summarise and Ask about this conversation (S-118), always on the header.
    private var aiRow: some View {
        let on = Summarise.state?.enabled == true
        return HStack(spacing: Space.sm) {
            Button { model.summarise(items) } label: { Label("Summarise", systemImage: "text.append") }
                .help(on ? "Summarise on this Mac (⌃⌘S)" : Summarise.title("Summarise") ?? "")
            Button { if let k = items.first?.id { withAnimation(Motion.ui) { model.openThreadAsk(k) } } } label: {
                Label("Ask…", systemImage: "sparkles")
            }
            .help(single ? String(localized: "Ask Apple Intelligence a question about this email")
                  : String(localized: "Ask Apple Intelligence a question about these \(items.count) emails"))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .disabled(!on)
    }

    /// From choosing an email until WebKit has drawn it: parsing, building the page, layout.
    func loading(_ key: PageKey) -> Bool { pending || shownKey != key }

    var avatarURIs: [String: String] {
        guard loadAvatars else { return [:] }
        var out: [String: String] = [:]
        for it in items {
            let a = emailAddress(MIME.decodeWords(it.msg.root.header("From") ?? it.meta.from)).lowercased()
            out[a] = avatarStore.dataURI(a)
        }
        return out
    }

    var participants: String {
        var seen = Set<String>(), names: [String] = []
        for it in items where seen.insert(it.meta.sender).inserted { names.append(it.meta.sender) }
        return names.joined(separator: ", ")
    }

    /// mboxer-open:<card>/<attachment> previews, mboxer-save:… saves.
    func openLink(_ url: URL) {
        let parts = url.absoluteString.split(separator: ":").last?.split(separator: "/").compactMap { Int($0) } ?? []
        if url.scheme == "mboxer-privacy" {
            let setting = url.absoluteString.split(separator: ":").last.map(String.init) ?? ""
            SettingsRequest.shared.show("privacy", highlight: setting.isEmpty ? "remoteImages" : setting)
            openSettings()
            return
        }
        if url.scheme == "mboxer-loadremote" { model.remoteImagesID = newestID; return }
        if url.scheme == "mboxer-export", let k = parts.first, items.indices.contains(k) {
            let id = items[k].id
            ActionMenu.popUp([(String(localized: "Export as PDF…"), { model.exportMessage(id, pdf: true) }),
                              (String(localized: "Export as Email File (.eml)…"), { model.exportMessage(id, pdf: false) })],
                             enabled: model.exportProgress == nil)
            return
        }
        // <attachment> indexes allAttachments: the email's own, then those of the emails it forwards.
        guard parts.count == 2, items.indices.contains(parts[0]),
              items[parts[0]].msg.allAttachments.indices.contains(parts[1]) else { return }
        let part = items[parts[0]].msg.allAttachments[parts[1]]
        if url.scheme == "mboxer-save" { model.save(part) } else { model.preview(part) }
    }

}
