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
        var opaque = false        // Reduce Transparency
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
            + css(topInset: topInset, hues: hues, opaque: options.opaque) + Quote.css
        out += "<div class=\"mbv-page\">"
        for k in items.indices.reversed() {   // newest on top, opened; k stays the index into items (attachment links)
            out += card(items[k], index: k, open: k == items.count - 1, exportButton: items.count > 1, options: options)
        }
        return out + "</div>"
    }

    /// `exportButton`: a per-email Export button, in conversations only (a single email has the header's).
    static func card(_ it: ConversationItem, index k: Int, open: Bool, exportButton: Bool, options: Options) -> String {
        let m = it.meta
        let forward = Quote.isForward(m.subject)
        var body: String
        var simple = true   // can be recoloured for Dark Mode
        if let h = it.msg.displayHTML, !(options.preferPlain && it.msg.plainText != nil) {
            // shortcut: an email with unbalanced tags can nest the next card inside its own; one WKWebView per card would isolate them.
            body = forward ? h : Quote.collapse(h, id: "\(m.id)")
            simple = isSimple(h)
        } else {
            let t = it.msg.plainText ?? ""
            if !forward, let q = Quote.textStart(t) {
                body = "<pre>\(esc(String(t[..<q])))</pre><details class=\"mbv-q\"><summary class=\"mbv-l\" aria-label=\"Show or hide quoted text\">•••</summary><pre>\(esc(String(t[q...])))</pre></details>"
            } else {
                body = "<pre>\(esc(t))</pre>"
            }
        }
        if body.isEmpty { body = "<p class=\"mbv-empty\">(no text)</p>" }
        let fromRaw = it.msg.root.header("From") ?? m.from
        let addr = emailAddress(MIME.decodeWords(fromRaw))
        let initials = initialsOf(m.sender)
        let rcpts = ["To", "Cc", "Bcc"].map { recipients($0, it.msg.root.header($0)) }.joined()
        let atts = it.msg.attachments.enumerated().filter { _, p in
            !(p.contentID.map { !$0.isEmpty && (it.msg.html ?? "").contains("cid:\($0)") } ?? false)
        }.map { j, p in
            let size = ByteCountFormatter.string(fromByteCount: Int64(p.approximateSize), countStyle: .file)
            let name = esc(p.displayName)
            return "<span class=\"mbv-att\"><a class=\"mbv-open\" href=\"mboxviewer-open:\(k)/\(j)\" title=\"Preview \(name)\" aria-label=\"Preview \(name), \(size)\">"
                + "<span aria-hidden=\"true\">📎</span><span class=\"mbv-name\">\(name)</span><span class=\"mbv-size\">\(size)</span></a>"
                + "<a class=\"mbv-dl\" href=\"mboxviewer-save:\(k)/\(j)\" title=\"Save \(name)…\" aria-label=\"Save \(name)\">↓</a></span>"
        }.joined()
        let c = AvatarColor.rgb(hue: stableHue(addr))
        let bg = "rgb(\(Int(c.r * 255)),\(Int(c.g * 255)),\(Int(c.b * 255)))"
        return """
        <details class="mbv-card\(open ? " mbv-start" : "")"\(open ? " open" : "")>
        <summary class="mbv-head">
        <span class="mbv-av" data-addr="\(esc(addr.lowercased()))" aria-hidden="true" style="background:\(bg)">\(esc(initials))</span>
        <span class="mbv-who"><b>\(esc(m.sender))</b> <span class="mbv-addr">\(esc(addr == m.sender ? "" : addr))</span></span>
        <span class="mbv-date">\(esc(m.date.map { Fmt.medium.string(from: $0) } ?? ""))</span>
        \(exportButton ? "<a class=\"mbv-exp\" href=\"mboxviewer-export:\(k)\" title=\"Export this message as a PDF or email file\" aria-label=\"Export message from \(esc(m.sender))\">\(exportIcon)</a>" : "")
        <span class="mbv-snip">\(esc(snippet(it.msg)))</span>
        </summary>
        \(rcpts.isEmpty ? "" : "<div class=\"mbv-rcpts\">\(rcpts)</div>")
        <div class="mbv-body\(simple ? " mbv-simple" : "")">\(body)</div>
        \(atts.isEmpty ? "" : "<div class=\"mbv-atts\" role=\"group\" aria-label=\"Attachments\">\(atts)</div>")
        </details>
        """
    }

    /// A document with a down arrow: the same idea as the toolbar's Export symbol (arrow.down.doc).
    static let exportIcon = "<svg viewBox=\"0 0 16 16\" aria-hidden=\"true\"><path d=\"M4 1.5h5.5L13 5v9.5H4z\"/><path d=\"M9.5 1.5V5H13\"/><path d=\"M8.5 7.5v5M6.5 10.5l2 2 2-2\"/></svg>"

    /// "To  Anna, Bruno, Carla and 12 others ▸": click to see every name with its address.
    static func recipients(_ label: String, _ raw: String?) -> String {
        guard let raw else { return "" }
        let entries = addressEntries(raw)
        guard !entries.isEmpty else { return "" }
        let names = entries.map(\.name)
        let short = names.count > 4
            ? names.prefix(3).map(esc).joined(separator: ", ") + " <span class=\"mbv-more\">and \(names.count - 3) others</span>"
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
        let t = msg.searchText
        let own = Quote.textStart(t).map { String(t[..<$0]) } ?? t
        return String(own.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(160))
    }

    /// An email whose only backgrounds are white-ish can be recoloured for Dark Mode without breaking its design.
    /// shortcut: checks inline bgcolor/background values only; designed newsletters keep their colours.
    static func isSimple(_ html: String) -> Bool {
        let lower = html.lowercased()
        let plainValues: Set<String> = ["white", "#fff", "#ffffff", "transparent", "window", "none", "inherit", "initial", "#fffffe"]
        let pattern = #"(?:background(?:-color)?\s*:\s*|bgcolor\s*=\s*["']?)([^;"'>]+)"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return false }
        let ns = lower as NSString
        for m in re.matches(in: lower, range: NSRange(location: 0, length: ns.length)) {
            let v = ns.substring(with: m.range(at: 1)).replacingOccurrences(of: "!important", with: "")
                .trimmingCharacters(in: .whitespaces)
            if !plainValues.contains(v) && !isLight(v) { return false }
        }
        return true
    }

    /// Near-white colours (#F2F2F2 quote boxes, rgb(248,248,248)…) count as plain.
    static func isLight(_ value: String) -> Bool {
        if value.hasPrefix("rgb") {
            let n = value.split { !$0.isNumber && $0 != "." }.compactMap { Double($0) }
            guard n.count >= 3 else { return false }
            return (0.2126 * n[0] + 0.7152 * n[1] + 0.0722 * n[2]) / 255 > 0.85 || (n.count > 3 && n[3] == 0)
        }
        guard let first = value.split(separator: " ").first, first.hasPrefix("#"), !value.contains("url(") else {
            return value.split(separator: " ").first.map { ["white", "transparent", "none"].contains(String($0)) } ?? false
        }
        var hex = String(first.dropFirst())
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard hex.count == 6, let n = UInt32(hex, radix: 16) else { return false }
        let r = Double(n >> 16 & 255), g = Double(n >> 8 & 255), b = Double(n & 255)
        return (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255 > 0.85
    }

    static func css(topInset: Int, hues: [Double], opaque: Bool) -> String {
        let h = (hues + [0.58, 0.83, 0.12]).prefix(3).map { Int($0 * 360) }
        // Reduce Transparency: solid cards, no blur.
        let lightCard = opaque ? "#f5f5f7" : "rgba(255,255,255,.55)"
        let darkCard = opaque ? "#2c2c30" : "rgba(44,44,48,.55)"
        let blur = opaque ? "none" : "blur(28px) saturate(180%)"
        return """
        <style>
        :root{color-scheme:light dark;--card:\(lightCard);--edge:rgba(255,255,255,.75);--text:#1d1d1f;--dim:#5e5e63;
        --chip:rgba(255,255,255,.7);--chip-edge:rgba(0,0,0,.12);--hover:rgba(255,255,255,.3);--focus:#0064d1}
        @media (prefers-color-scheme:dark){:root{--card:\(darkCard);--edge:rgba(255,255,255,.16);--text:#f5f5f7;--dim:#b4b4b9;
        --chip:rgba(255,255,255,.12);--chip-edge:rgba(255,255,255,.22);--hover:rgba(255,255,255,.07);--focus:#4da3ff}}
        @media (prefers-contrast:more){:root{--edge:#888;--dim:var(--text);--chip-edge:#888}}
        html,body{margin:0!important;padding:0!important;background:transparent!important;width:auto!important;min-width:0!important}
        /* No ::-webkit-scrollbar styles: the page keeps macOS overlay scrollers, which take no width (no strip on the right). */
        @keyframes mbv-in{to{opacity:1}}
        .mbv-page{padding:\(topInset)px 12px 12px 12px!important;box-sizing:border-box!important;min-height:100vh;font:13px -apple-system,sans-serif;
        opacity:0;animation:mbv-in 0s linear .8s forwards;   /* shown by the app once placed under the header; fallback after .8 s */
        background:radial-gradient(55% 45% at 0% 0%,hsla(\(h[0]),85%,60%,.28),transparent),
        radial-gradient(50% 45% at 100% 35%,hsla(\(h[1]),85%,60%,.22),transparent),
        radial-gradient(60% 50% at 25% 100%,hsla(\(h[2]),85%,60%,.20),transparent);background-attachment:fixed}
        .mbv-card{display:block!important;width:auto!important;max-width:100%!important;box-sizing:border-box;margin:0 0 12px!important;border-radius:24px;overflow:hidden;color:var(--text);background:var(--card);
        -webkit-backdrop-filter:\(blur);backdrop-filter:\(blur);border:1px solid var(--edge);
        box-shadow:0 10px 30px rgba(0,0,0,.14),inset 0 1px 0 rgba(255,255,255,.25)}
        .mbv-head{list-style:none;cursor:pointer;padding:12px 16px;display:grid;grid-template-columns:32px minmax(0,1fr) auto;column-gap:12px;align-items:center;border-radius:24px}
        .mbv-card:not([open])>.mbv-head:hover{background:var(--hover)}   /* open cards: the To/Cc rows below have their own hover */
        .mbv-head:focus-visible,.mbv-card a:focus-visible,.mbv-l:focus-visible{outline:3px solid var(--focus)!important;outline-offset:2px}
        .mbv-head::-webkit-details-marker{display:none}
        .mbv-av{width:32px;height:32px;border-radius:50%;object-fit:cover;display:block;color:#fff!important;font:600 12px/32px -apple-system,sans-serif;text-align:center;
        box-shadow:inset 0 1px 1px rgba(255,255,255,.4),0 2px 6px rgba(0,0,0,.2)}
        .mbv-who{overflow:hidden;white-space:nowrap;text-overflow:ellipsis;color:var(--text)!important}
        .mbv-who b{color:var(--text)!important}
        .mbv-addr,.mbv-date,.mbv-snip{color:var(--dim)!important}
        .mbv-date{white-space:nowrap;font-size:12px}
        .mbv-head:has(.mbv-exp){grid-template-columns:32px minmax(0,1fr) auto auto}   /* conversations: a column for Export */
        .mbv-exp{display:inline-flex;width:24px;height:24px;margin:-4px -8px -4px -4px;border-radius:50%;align-items:center;justify-content:center;color:var(--dim)!important}
        .mbv-exp:hover{background:var(--hover);color:var(--text)!important}
        .mbv-exp:focus-visible{outline:3px solid var(--focus)!important}
        .mbv-exp svg{width:16px;height:16px;fill:none;stroke:currentColor;stroke-width:1.5;stroke-linecap:round;stroke-linejoin:round}   /* grid: ok icon stroke width */
        .mbv-snip{grid-column:2/-1;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-size:12px}
        .mbv-card[open] .mbv-snip{display:none}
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
        .mbv-rcpt>summary:hover{background:var(--chip)}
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
        .mbv-empty{color:#888;font-style:italic;margin:0}
        .mbv-darkmode .mbv-body.mbv-simple{background:#1f1f22;color:#e6e6e6}
        .mbv-darkmode .mbv-body.mbv-simple *{color:inherit!important;background-color:transparent!important;border-color:#555!important}
        .mbv-darkmode .mbv-body.mbv-simple a,.mbv-darkmode .mbv-body.mbv-simple a *{color:#6cb6ff!important}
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
    @ObservedObject private var avatarStore = AvatarStore.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @State private var headerHeight: CGFloat = 0
    @State private var page = ""            // built off the main thread once per PageKey
    @State private var hasRemoteImages = false
    @State private var hoverLink: String?   // where the link under the pointer goes (S-027)
    @State private var pageKey: PageKey?    // what `page` was built for
    @State private var shownKey: PageKey?   // what WebKit has finished drawing
    @State private var slow = false         // loading for over 150 ms: show the skeleton

    struct PageKey: Hashable { let ids: [Int]; let preferPlain: Bool; let opaque: Bool }

    var newestID: Int { items.last?.id ?? -1 }
    var single: Bool { items.count == 1 }
    var remoteImages: Bool { alwaysLoadRemoteImages || model.remoteImagesID == newestID }
    var hasBothFormats: Bool { items.contains { $0.msg.displayHTML != nil && $0.msg.plainText != nil } }
    nonisolated static func remoteImages(in items: [ConversationItem]) -> Bool {
        items.contains { $0.msg.hasRemoteImages }
    }
    var ownLabels: [String] { single ? items[0].meta.labels.filter(GmailLabels.isUser) : [] }

    var body: some View {
        let banner = hasRemoteImages && !remoteImages && !(preferPlain && hasBothFormats)
        let key = PageKey(ids: items.map(\.id), preferPlain: preferPlain, opaque: reduceTransparency)
        ZStack(alignment: .top) {
            // The page starts below the floating header; its measured height is applied without reloading.
            HTMLView(html: page, remoteImages: remoteImages, onLink: { url in openLink(url) },
                     transparent: true,
                     topInset: headerHeight > 0 ? headerHeight + 12 : nil,
                     avatars: avatarURIs, darkBodies: darkSimpleEmails && colorScheme == .dark,
                     onHoverLink: { hoverLink = $0 },
                     onLoaded: { shownKey = pageKey })
                .overlay(alignment: .bottomLeading) {
                    if let hoverLink {
                        Text(hoverLink).font(.caption).lineLimit(1).truncationMode(.middle)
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
                    let items = items, options = ConversationHTML.Options(preferPlain: key.preferPlain, opaque: key.opaque)
                    let built = await Task.detached(priority: .userInitiated) {
                        (ConversationHTML.build(items, topInset: 120, options: options), Self.remoteImages(in: items))
                    }.value
                    if Task.isCancelled { return }
                    (page, hasRemoteImages) = built
                    if pageKey == key, shownKey != nil { shownKey = key }   // same page again: WebKit won't reload it
                    pageKey = key
                }
                .overlay {
                    if loading(key) && slow || Snapshot.forceLoading {
                        MessageSkeleton().padding(.top, headerHeight).background(.background)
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
                    Text(items.last?.msg.header("Subject") ?? "(no subject)").font(.title3.bold())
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
                    Text("\(items.count) messages · " + participants).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).help(participants)
                        .gridProbe("meta", area: "reader header")
                }
                if banner {
                    HStack {
                        Text("Remote images are blocked.").foregroundStyle(.secondary).fixedSize()
                        Button("Load Remote Images") { model.remoteImagesID = newestID }
                            .help("Fetches the images from the internet; the sender can see that you opened the message")
                    }
                    .font(.callout)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .gridArea("reader header", inset: Space.md)
            .glassPanel()
            .padding(.horizontal, Space.md)
            .padding(.top, Space.md)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
        }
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

    /// mboxviewer-open:<card>/<attachment> previews, mboxviewer-save:… saves.
    func openLink(_ url: URL) {
        let parts = url.absoluteString.split(separator: ":").last?.split(separator: "/").compactMap { Int($0) } ?? []
        if url.scheme == "mboxviewer-export", let k = parts.first, items.indices.contains(k) {
            let id = items[k].id
            ActionMenu.popUp([("Export as PDF…", { model.exportMessage(id, pdf: true) }),
                              ("Export as Email File (.eml)…", { model.exportMessage(id, pdf: false) })],
                             enabled: model.exportProgress == nil)
            return
        }
        guard parts.count == 2, items.indices.contains(parts[0]),
              items[parts[0]].msg.attachments.indices.contains(parts[1]) else { return }
        let part = items[parts[0]].msg.attachments[parts[1]]
        if url.scheme == "mboxviewer-save" { model.save(part) } else { model.preview(part) }
    }

}
