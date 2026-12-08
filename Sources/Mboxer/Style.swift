import AppKit
import MboxCore
import SwiftUI
import UniformTypeIdentifiers

enum Fmt {
    static let full: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .full
        f.timeStyle = .medium
        return f
    }()
    static let medium: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()
    private static func template(_ t: String) -> DateFormatter {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate(t)
        return f
    }
    static let time = template("jmm")
    private static let weekday = template("EEEE")
    private static let dayMonth = template("dMMM")
    private static let short: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        return f
    }()

    /// Mail-style: the time today, the weekday this week, day and month this year, else the short date.
    static func smart(_ d: Date?) -> String {
        guard let d else { return "—" }
        let cal = Calendar.current
        if cal.isDateInToday(d) { return time.string(from: d) }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: .now)).day ?? 99
        if (1 ..< 7).contains(days) { return weekday.string(from: d) }
        if cal.isDate(d, equalTo: .now, toGranularity: .year) { return dayMonth.string(from: d) }
        return short.string(from: d)
    }
}

/// Gmail's built-in labels in the sidebar: order and icons from `SystemLabel`.
enum GmailLabels {
    static let categoryPrefixes = SearchQuery.categoryPrefixes

    static func systemRank(_ l: String) -> Int? { SystemLabel.all.firstIndex { $0.names.contains(l) } }
    static func icon(_ l: String) -> String { SystemLabel.named(l)?.icon ?? "tag" }
    static func isCategory(_ l: String) -> Bool { categoryPrefixes.contains { l.hasPrefix($0) } }
    static func categoryName(_ l: String) -> String {
        categoryPrefixes.first { l.hasPrefix($0) }.map { String(l.dropFirst($0.count)) } ?? l
    }
    static func isUser(_ l: String) -> Bool { systemRank(l) == nil && !isCategory(l) }
}

/// Up to two initials of a name, "?" if it has no letters.
func initialsOf(_ name: String) -> String {
    let words = name.split { !$0.isLetter }.prefix(2)
    let s = words.compactMap(\.first).map { String($0).uppercased() }.joined()
    return s.isEmpty ? "?" : s
}

/// Stable colour per string (labels, senders); String.hashValue changes every launch.
func stableHue(_ s: String) -> Double {
    var h: UInt64 = 0xcbf29ce484222325
    for b in s.lowercased().utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
    return Double(h % 360) / 360
}

func stableColor(_ s: String) -> Color { Color(hue: stableHue(s), saturation: 0.6, brightness: 0.62) }

/// Initials background: white text on it meets 4.5:1 for every hue.
func avatarColor(_ s: String) -> Color {
    let c = AvatarColor.rgb(hue: stableHue(s))
    return Color(red: c.r, green: c.g, blue: c.b)
}


/// Each recipient of an address header as (display name, address).
func addressEntries(_ raw: String) -> [(name: String, addr: String)] {
    let names = MIME.displayNames(raw)
    var items: [String] = [], cur = "", quoted = false, angle = false
    for ch in raw {   // same split as MIME.displayNames: commas outside quotes and <>
        if ch == "\"" { quoted.toggle() }
        if ch == "<" && !quoted { angle = true }
        if ch == ">" && !quoted { angle = false }
        if ch == "," && !quoted && !angle { items.append(cur); cur = "" } else { cur.append(ch) }
    }
    items.append(cur)
    let addrs = items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        .map { emailAddress(MIME.decodeWords($0)) }
    guard addrs.count == names.count else { return names.map { ($0, $0) } }
    return Array(zip(names, addrs))
}

struct Avatar: View {
    let name: String
    let key: String
    var baseSize: CGFloat = 30
    @AppStorage("loadAvatars") private var loadAvatars = false
    @AppStorage(TextSize.key) private var textStep = 0
    var size: CGFloat { (baseSize * TextSize.scale(textStep)).rounded() }
    @State private var picture: NSImage?

    init(name: String, key: String, size: CGFloat = 30) {
        self.name = name
        self.key = key
        self.baseSize = size
    }

    var initials: String { initialsOf(name) }

    var body: some View {
        Group {
            if loadAvatars, let img = picture {
                Image(nsImage: img).resizable().scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
                    .accessibilityHidden(true)
            } else {
                initialsCircle
            }
        }
        .task(id: loadAvatars ? key : "") {
            picture = nil
            guard loadAvatars else { return }
            try? await Task.sleep(for: .milliseconds(150))   // rows scrolled past quickly never ask
            if Task.isCancelled { return }
            picture = await AvatarStore.shared.picture(emailAddress(key))
        }
    }

    var initialsCircle: some View {
        Text(initials)
            .font(.system(size: size * 0.4, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(avatarColor(emailAddress(key)), in: Circle())
            .accessibilityHidden(true)
    }
}

/// The user's own labels as coloured tags; Gmail's built-in labels and categories are left out.
struct LabelChips: View {
    let labels: [String]

    var body: some View {
        let own = labels.filter(GmailLabels.isUser)
        if !own.isEmpty {
            HStack(spacing: 4) {
                ForEach(own, id: \.self) { l in
                    // (each tag reads as its name to VoiceOver)
                    Text(l)
                        .scaledFont(.caption2, weight: .medium)
                        .lineLimit(1)
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, 1)
                        .foregroundStyle(.primary)   // readable in both modes; the colour is the fill
                        .background(stableColor(l).opacity(0.35), in: Capsule())
                        .overlay(Capsule().strokeBorder(stableColor(l).opacity(0.6), lineWidth: 0.5))   // grid: ok hairline stroke
                }
            }
        }
    }
}

/// Message count of a conversation row; takes the count, not the model, so table cells being torn down never need the environment.
struct ThreadBadge: View {
    let n: Int

    var body: some View {
        if n > 1 {
            Text("\(n)").scaledFont(.caption, monospacedDigits: true).foregroundStyle(.secondary)
                .padding(.horizontal, Space.xs).background(.quaternary, in: Capsule())
                .help("\(n) messages in this conversation")
                .accessibilityLabel("\(n) messages")
        }
    }
}

func fileIcon(_ name: String) -> NSImage {
    NSWorkspace.shared.icon(for: UTType(filenameExtension: (name as NSString).pathExtension) ?? .data)
}

extension View {
    /// Liquid Glass on macOS 26 and later; a material bar on older systems (and in snapshots that can't draw glass).
    @ViewBuilder func glassCapsule() -> some View {
        if #available(macOS 26, *), !Snapshot.flatGlass {
            glassEffect(.regular, in: Capsule())
        } else {
            background(.bar, in: Capsule())
        }
    }

    /// Liquid Glass button (bordered before macOS 26); prominent = tinted with the accent colour.
    @ViewBuilder func glassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26, *), !Snapshot.flatGlass {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent).buttonBorderShape(.capsule) } else { buttonStyle(.bordered).buttonBorderShape(.capsule) }
        }
    }

    /// Glass shapes close together blend and morph as a group (macOS 26).
    @ViewBuilder func glassGroup(spacing: CGFloat) -> some View {
        if #available(macOS 26, *), !Snapshot.flatGlass { GlassEffectContainer(spacing: spacing) { self } } else { self }
    }

    /// Filter chip: interactive glass capsule, tinted when the filter is on.
    @ViewBuilder func glassChip(active: Bool) -> some View {
        if #available(macOS 26, *), !Snapshot.flatGlass {
            glassEffect(active ? .regular.tint(Palette.accent.opacity(0.35)).interactive() : .regular.interactive(), in: Capsule())
        } else {
            background(active ? Palette.accent.opacity(0.15) : Color.clear, in: Capsule())
                .overlay(Capsule().strokeBorder(active ? Palette.accent.opacity(0.6) : Color.secondary.opacity(0.35)))
        }
    }

    /// The list and the reader sit on the window as rounded cards (Outlook-style).
    /// A full hairline and a soft shadow lift them off the window background, which is close to white in light mode.
    /// The shadow sits on the background shape, not the content, so the list and the web view are not re-rendered for it.
    func paneCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return clipShape(shape)
            .background(shape.fill(Palette.pane).shadow(color: paneCardShadow, radius: 3, y: 1))   // grid: ok shadow
            .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))   // grid: ok hairline stroke
    }


    /// A Liquid Glass rounded panel (material fallback before macOS 26).
    @ViewBuilder func glassPanel() -> some View {
        if #available(macOS 26, *), !Snapshot.flatGlass {
            glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20))
        } else {
            background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        }
    }

    /// Right-click menu for message rows; every item acts on the clicked rows, not the selection.
    func messageContextMenu(_ model: AppModel) -> some View {
        contextMenu(forSelectionType: Int.self) { ids in
            ForEach(Array(MessageMenu.items(model, ids).enumerated()), id: \.offset) { _, item in
                switch item {
                case .divider: Divider()
                case let .button(title, enabled, action): Button(title, action: action).disabled(!enabled)
                }
            }
        }
    }
}

/// One line per distinct item on the general pasteboard, in order.
@MainActor func copyToPasteboard(_ lines: [String]) {
    var seen = Set<String>()
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(lines.filter { seen.insert($0).inserted }.joined(separator: "\n"), forType: .string)
}

/// Right-click menu items for message rows, shared by the SwiftUI list and the AppKit table.
enum MessageMenu {
    enum Item {
        case button(String, enabled: Bool = true, () -> Void)
        case divider
    }

    @MainActor
    static func items(_ model: AppModel, _ ids: Set<Int>) -> [Item] {
        let metas = ids.sorted().compactMap(model.meta)
        guard let m = metas.first else { return [] }
        let one = metas.count == 1
        let n = metas.count, threads = model.groupThreads
        /// One title per case, so each language words it its own way.
        func pick(_ message: String.LocalizationValue, _ conversation: String.LocalizationValue,
                  _ messages: String.LocalizationValue, _ conversations: String.LocalizationValue) -> String {
            one ? String(localized: threads ? conversation : message) : String(inflecting: threads ? conversations : messages)
        }
        var out: [Item] = []
        if one { out += [.button(String(localized: "Quick Look")) { model.quickLook(m.id) }, .button(String(localized: "Show Original")) { model.showOriginal(m.id) }, .divider] }
        out.append(.button(one ? String(localized: "Copy Sender Address") : String(localized: "Copy Sender Addresses")) { copyToPasteboard(metas.map { emailAddress($0.from) }) })
        out.append(.button(one ? String(localized: "Copy Subject") : String(localized: "Copy Subjects")) { copyToPasteboard(metas.map(\.subject)) })
        if one { out.append(.button(String(localized: "Search Messages from Sender")) { model.searchText = "from:" + emailAddress(m.from) }) }
        out.append(.divider)
        out.append(.button(String(localized: "Save Attachments…"), enabled: !(metas.allSatisfy { $0.attachments.isEmpty } && !model.groupThreads)) {
            model.saveAttachments(of: ids)
        })
        out.append(.button(pick("Export Message as Email File…", "Export Conversation as Email File…",
                                "Export ^[\(n) Message](inflect: true) as Email Files…", "Export ^[\(n) Conversation](inflect: true) as Email Files…"), enabled: model.exportProgress == nil) {
            model.exportSelected(ids)
        })
        out.append(.button(pick("Export Message as Mailbox (.mbox)…", "Export Conversation as Mailbox (.mbox)…",
                                "Export ^[\(n) Message](inflect: true) as Mailbox (.mbox)…", "Export ^[\(n) Conversation](inflect: true) as Mailbox (.mbox)…"), enabled: model.exportProgress == nil) {
            model.exportMailbox(ids)
        })
        out.append(.button(pick("Export Message as Spreadsheet (.csv)…", "Export Conversation as Spreadsheet (.csv)…",
                                "Export ^[\(n) Message](inflect: true) as Spreadsheet (.csv)…", "Export ^[\(n) Conversation](inflect: true) as Spreadsheet (.csv)…"), enabled: model.exportProgress == nil) {
            model.exportSpreadsheet(ids)
        })
        return out
    }
}

/// Keeps floating chrome clear of a scroll view's scroller when macOS shows scroll bars always (a mouse, or
/// "Show scroll bars: Always"); overlay scrollers take no width.
struct ScrollerInset: ViewModifier {
    @State private var width = ScrollerInset.current

    static var current: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }

    func body(content: Content) -> some View {
        content
            .padding(.trailing, width)
            .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in
                width = Self.current
            }
    }
}

extension View {
    func clearsScroller() -> some View { modifier(ScrollerInset()) }
}

/// The app's text size (S-080), one step = 1 pt of body text: Settings › General › Text size, and View › Bigger
/// (⌘+), Smaller (⌘-), Actual Size (⌘0). Every font, avatar, table row and the reader's page zoom follow it.
@MainActor
enum TextSize {
    static let key = "textSize"
    static let range = -3...8
    static var step: Int { UserDefaults.standard.integer(forKey: key) }
    static func scale(_ step: Int) -> CGFloat { (13 + CGFloat(step)) / 13 }

    static func change(by delta: Int) {
        let next = delta == 0 ? 0 : min(max(step + delta, range.lowerBound), range.upperBound)
        UserDefaults.standard.set(next, forKey: key)
    }

    /// AppKit-drawn controls (pop-up menus, buttons) take their text size from the control size.
    static func controlSize(_ step: Int) -> ControlSize {
        step <= -2 ? .small : step <= 1 ? .regular : step <= 4 ? .large : .extraLarge
    }

    static func sidebarRowSize(_ step: Int) -> SidebarRowSize { step < 0 ? .small : step < 3 ? .medium : .large }

    /// macOS point sizes of the text styles at the default size.
    static func points(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: 26
        case .title: 22
        case .title2: 17
        case .title3: 15
        case .callout: 12
        case .subheadline: 11
        case .footnote, .caption, .caption2: 10
        default: 13   // body, headline
        }
    }
}

struct ScaledFont: ViewModifier {
    @AppStorage(TextSize.key) private var step = 0
    let style: Font.TextStyle
    let weight: Font.Weight?
    let monospacedDigits: Bool

    func body(content: Content) -> some View {
        let font = Font.system(size: TextSize.points(style) * TextSize.scale(step),
                               weight: weight ?? (style == .headline ? .bold : .regular))
        content.font(monospacedDigits ? font.monospacedDigit() : font)
    }
}

extension View {
    /// A text style at the app's text size (use instead of `.scaledFont(.caption)`).
    func scaledFont(_ style: Font.TextStyle, weight: Font.Weight? = nil, monospacedDigits: Bool = false) -> some View {
        modifier(ScaledFont(style: style, weight: weight, monospacedDigits: monospacedDigits))
    }
}

/// Pane card shadow. Light: faint; dark: deeper, since dark cards sit on a near-black window.
private let paneCardShadow = Color(nsColor: NSColor(name: nil) {
    $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .black.withAlphaComponent(0.5) : .black.withAlphaComponent(0.12)
})
