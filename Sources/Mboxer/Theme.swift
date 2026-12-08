import AppKit
import Observation
import SwiftUI

/// A colour theme (Settings › General › Theme): an accent, and the three surfaces of the main window, each with a
/// light and a dark value. "System" keeps Apple's look and the Mac's accent; the others still follow Light and Dark.
///   MBOXER_THEME=nord Mboxer     run with another theme (snapshots too)
struct Theme: Identifiable, Hashable {
    struct Pair: Hashable { let light, dark: UInt32 }
    struct Surfaces: Hashable {
        let backdrop: Pair   // behind the pane cards (Palette.backdrop)
        let pane: Pair       // the list and reader cards (Palette.pane)
        let raised: Pair     // an email's card in the reader page
    }

    let id: String
    let name: String
    /// nil follows the accent colour in System Settings.
    let accent: UInt32?
    /// nil keeps the system's window colours.
    let surfaces: Surfaces?

    init(id: String, name: String.LocalizationValue, accent: UInt32?, surfaces: Surfaces?) {
        (self.id, self.name, self.accent, self.surfaces) = (id, String(localized: name), accent, surfaces)
    }

    static let system = Theme(id: "system", name: "System", accent: nil, surfaces: nil)

    static let all: [Theme] = [
        system,
        Theme(id: "paper", name: "Paper", accent: 0xB86B2E,
              surfaces: .init(backdrop: .init(light: 0xEAE3D4, dark: 0x161411), pane: .init(light: 0xFBF8F1, dark: 0x24211D),
                              raised: .init(light: 0xF0EADD, dark: 0x302C27))),
        Theme(id: "midnight", name: "Midnight", accent: 0x5B8CFF,
              surfaces: .init(backdrop: .init(light: 0xDCE2EF, dark: 0x080B14), pane: .init(light: 0xF5F7FC, dark: 0x121726),
                              raised: .init(light: 0xE8ECF6, dark: 0x1C2236))),
        Theme(id: "nord", name: "Nord", accent: 0x5E81AC,
              surfaces: .init(backdrop: .init(light: 0xD8DEE9, dark: 0x242933), pane: .init(light: 0xF4F6F9, dark: 0x2E3440),
                              raised: .init(light: 0xE5E9F0, dark: 0x3B4252))),
        Theme(id: "solarized", name: "Solarized", accent: 0x268BD2,
              surfaces: .init(backdrop: .init(light: 0xE6DFC8, dark: 0x00212B), pane: .init(light: 0xFDF6E3, dark: 0x002B36),
                              raised: .init(light: 0xEEE8D5, dark: 0x073642))),
        Theme(id: "forest", name: "Forest", accent: 0x2F855A,
              surfaces: .init(backdrop: .init(light: 0xDDE7DF, dark: 0x0E1511), pane: .init(light: 0xF6FAF6, dark: 0x18211B),
                              raised: .init(light: 0xE6EFE8, dark: 0x223026))),
        Theme(id: "rose", name: "Rose", accent: 0xC2416F,
              surfaces: .init(backdrop: .init(light: 0xF0DFE5, dark: 0x160E11), pane: .init(light: 0xFFF8FA, dark: 0x23191D),
                              raised: .init(light: 0xF6E7EC, dark: 0x302229))),
    ]

    /// The reader page's colours: an email card's fill (translucent unless Reduce Transparency) and the accent.
    func css(opaque: Bool) -> (lightCard: String, darkCard: String, accent: String)? {
        guard let s = surfaces else { return nil }
        func rgba(_ hex: UInt32, _ a: Double) -> String {
            "rgba(\(hex >> 16 & 0xFF),\(hex >> 8 & 0xFF),\(hex & 0xFF),\(opaque ? 1 : a))"
        }
        return (rgba(s.raised.light, 0.85), rgba(s.raised.dark, 0.7), rgba(accent ?? 0x0064D1, 1))
    }
}

/// The chosen theme, saved in UserDefaults. Views that read `theme` (directly or through `Palette`) redraw when it changes.
@MainActor @Observable
final class ThemeStore {
    static let shared = ThemeStore()
    static let key = "theme"

    var themeID: String {
        didSet { UserDefaults.standard.set(themeID, forKey: Self.key) }
    }

    var theme: Theme { Theme.all.first { $0.id == themeID } ?? .system }

    private init() {
        themeID = ProcessInfo.processInfo.environment["MBOXER_THEME"]
            ?? UserDefaults.standard.string(forKey: Self.key) ?? Theme.system.id
    }
}

/// Colour tokens for views. `Color.accentColor` ignores `.tint`, so accent-coloured shapes use `Palette.accent`.
@MainActor
enum Palette {
    private static var theme: Theme { ThemeStore.shared.theme }

    static var accent: Color { theme.accent.map { Color(hex: $0) } ?? .accentColor }
    /// Behind the pane cards: a shade darker than them (System: 6 % black in light mode, 40 % in dark).
    static var backdrop: Color {
        theme.surfaces.map { Color(light: $0.backdrop.light, dark: $0.backdrop.dark) } ?? .paneBackdrop
    }
    /// The pane cards and anything that sits flush on them (list header, gallery, People).
    static var pane: AnyShapeStyle {
        theme.surfaces.map { AnyShapeStyle(Color(light: $0.pane.light, dark: $0.pane.dark)) } ?? AnyShapeStyle(.background)
    }
    /// The pane colour for AppKit views (the message table), nil for the system's own.
    static var paneNS: NSColor? { theme.surfaces.map { NSColor(light: $0.pane.light, dark: $0.pane.dark) } }
}

extension View {
    /// The chosen accent for everything below. On every scene's root.
    func themed() -> some View { modifier(Themed()) }
}

private struct Themed: ViewModifier {
    private var store = ThemeStore.shared
    func body(content: Content) -> some View {
        content.tint(store.theme.accent.map { Color(hex: $0) })
    }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
    init(light: UInt32, dark: UInt32) { self.init(nsColor: NSColor(light: light, dark: dark)) }

    /// System theme's backdrop. The macOS 26 window background (246 light, 25 dark) is the cards' own white or
    /// near-black, so the backdrop darkens it: 6 % black in light mode, 40 % in dark.
    static let paneBackdrop = Color(nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .black.withAlphaComponent(0.4) : .black.withAlphaComponent(0.06)
    })
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    convenience init(light: UInt32, dark: UInt32) {
        self.init(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light) }
    }
}

extension NSTableView {
    /// A theme's pane colour under the rows, without the system's white stripes; System keeps its own look.
    @MainActor func applyTheme(stripes: Bool) {
        let themed = Palette.paneNS != nil
        usesAlternatingRowBackgroundColors = stripes && !themed
        backgroundColor = themed ? .clear : .controlBackgroundColor
        enumerateAvailableRowViews { row, _ in row.needsDisplay = true }   // the selection takes the new accent
    }
}

/// A table row whose selection takes the theme's accent (AppKit draws the Mac's accent otherwise).
final class ThemedRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard isEmphasized, let accent = MainActor.assumeIsolated({ ThemeStore.shared.theme.accent }) else {
            return super.drawSelection(in: dirtyRect)
        }
        NSColor(hex: accent).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()   // grid: ok inset-style selection
    }
}
