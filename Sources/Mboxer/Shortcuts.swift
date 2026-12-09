import AppKit
import SwiftUI

/// One menu command with a keyboard shortcut. `standard` is the app's own shortcut, written as the menus show it.
struct Shortcut: Identifiable {
    let id: String
    let title: String
    let menu: String
    let standard: String

    init(id: String, title: String.LocalizationValue, menu: String.LocalizationValue, standard: String) {
        (self.id, self.title, self.menu, self.standard) = (id, String(localized: title), String(localized: menu), standard)
    }
}

/// Every menu shortcut in one table: the menus, Settings › Shortcuts and its cheat sheet all read it (S-135).
/// A changed shortcut is stored as text ("⌥⌘L", or "" for none) under its id, so the menus change at once.
enum Shortcuts {
    static let key = "customShortcuts"

    static let all: [Shortcut] = [
        .init(id: "open", title: "Open Mailbox…", menu: "File", standard: "⌘O"),
        .init(id: "close", title: "Close Mailbox", menu: "File", standard: "⇧⌘W"),
        .init(id: "saveSearch", title: "Save Search…", menu: "File", standard: "⌘S"),
        .init(id: "exportPDF", title: "Export as PDF…", menu: "File", standard: "⌥⌘E"),
        .init(id: "exportEML", title: "Export as Email Files (.eml)…", menu: "File", standard: "⇧⌘E"),
        .init(id: "saveAttachments", title: "Save Attachments…", menu: "File", standard: "⇧⌘A"),
        .init(id: "print", title: "Print…", menu: "File", standard: "⌘P"),
        .init(id: "search", title: "Search", menu: "Edit", standard: "⌘F"),
        .init(id: "quickFind", title: "Quick Find…", menu: "Edit", standard: "⌘K"),
        .init(id: "clearFilters", title: "Clear Filters", menu: "Edit", standard: "⌥⌘L"),
        .init(id: "findInMessage", title: "Find in Message…", menu: "Edit", standard: "⌥⌘F"),
        .init(id: "findNext", title: "Find Next", menu: "Edit", standard: "⌘G"),
        .init(id: "findPrevious", title: "Find Previous", menu: "Edit", standard: "⇧⌘G"),
        .init(id: "actualSize", title: "Actual Size", menu: "View", standard: "⌘0"),
        .init(id: "bigger", title: "Bigger", menu: "View", standard: "⌘+"),
        .init(id: "smaller", title: "Smaller", menu: "View", standard: "⌘-"),
        .init(id: "conversations", title: "Show Conversations", menu: "View", standard: "⌥⌘T"),
        .init(id: "preview", title: "Show Message Preview", menu: "View", standard: "⌥⌘P"),
        .init(id: "statistics", title: "Show Statistics", menu: "View", standard: "⇧⌘S"),
        .init(id: "next", title: "Next Message", menu: "Message", standard: "⌥⌘↓"),
        .init(id: "previous", title: "Previous Message", menu: "Message", standard: "⌥⌘↑"),
        .init(id: "quickLook", title: "Quick Look", menu: "Message", standard: "⌘Y"),
        .init(id: "original", title: "Show Original", menu: "Message", standard: "⌥⌘U"),
        .init(id: "summarise", title: "Summarise", menu: "Message", standard: "⌃⌘S"),
        .init(id: "ask", title: "Ask About Your Mail…", menu: "Message", standard: "⌃⌘A"),
        .init(id: "remoteImages", title: "Load Remote Images", menu: "Message", standard: "⇧⌘I"),
        .init(id: "welcome", title: "Welcome to Mboxer", menu: "Window", standard: "⇧⌘1"),
        .init(id: "cheatSheet", title: "Keyboard Shortcuts", menu: "Help", standard: "⌘/"),
    ]

    /// Keys outside the menus: on the cheat sheet, not changeable.
    static let fixed: [(keys: String, title: String, place: String)] = [
        ("⌘1 … ⌘9", String(localized: "Switch to an open mailbox"), String(localized: "View menu")),
        ("Space", String(localized: "Quick Look the selected email or file"), String(localized: "List, Attachments")),
        ("↑ ↓", String(localized: "Move through the results"), String(localized: "Quick Find")),
        ("↩", String(localized: "Open the highlighted result"), String(localized: "Quick Find")),
        ("⇥", String(localized: "Fill in the highlighted person"), String(localized: "Quick Find, Search")),
        ("⎋", String(localized: "Close"), String(localized: "Quick Find, Find in Message, Ask")),
        ("← → ↑ ↓", String(localized: "Move between files"), String(localized: "Attachments")),
        ("⌘A", String(localized: "Select every file shown"), String(localized: "Attachments")),
    ]

    static func decode(_ raw: String) -> [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: Data(raw.utf8))) ?? [:]
    }

    static func encode(_ custom: [String: String]) -> String {
        (try? JSONEncoder().encode(custom)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    /// The shortcut in use: the person's own, else the standard one. "" = none.
    static func text(_ id: String, _ custom: [String: String]) -> String {
        custom[id] ?? all.first { $0.id == id }?.standard ?? ""
    }

    /// For `.keyboardShortcut(_:)`; nil when the person removed it.
    static func shortcut(_ id: String, _ raw: String) -> KeyboardShortcut? { parse(text(id, decode(raw))) }

    private static let modifiers: [(glyph: Character, flag: EventModifiers, word: String)] = [
        ("⌃", .control, "control ctrl"), ("⌥", .option, "option opt alt"), ("⇧", .shift, "shift"), ("⌘", .command, "command cmd"),
    ]
    private static let named: [(text: String, key: KeyEquivalent, code: UInt16)] = [
        ("↑", .upArrow, 126), ("↓", .downArrow, 125), ("←", .leftArrow, 123), ("→", .rightArrow, 124),
        ("↩", .return, 36), ("⇥", .tab, 48), ("Space", .space, 49), ("⌫", .delete, 51), ("⌦", .deleteForward, 117),
    ]

    /// "⇧⌘E" → ⇧⌘E. Modifier glyphs first, then one key.
    static func parse(_ text: String) -> KeyboardShortcut? {
        var mods: EventModifiers = []
        var rest = Substring(text)
        while let c = rest.first, let m = modifiers.first(where: { $0.glyph == c }) {
            mods.insert(m.flag)
            rest = rest.dropFirst()
        }
        if let n = named.first(where: { $0.text == rest }) { return KeyboardShortcut(n.key, modifiers: mods) }
        guard rest.count == 1, let c = rest.lowercased().first else { return nil }
        return KeyboardShortcut(KeyEquivalent(c), modifiers: mods)
    }

    /// A key press as shortcut text; nil without ⌘, ⌥ or ⌃ (a bare letter would block typing).
    static func text(of event: NSEvent) -> String? {
        let flags = event.modifierFlags
        guard !flags.isDisjoint(with: [.command, .option, .control]) else { return nil }
        let mods = String(modifiers.filter { flags.contains(NSEvent.ModifierFlags($0.flag)) }.map(\.glyph))
        if let n = named.first(where: { $0.code == event.keyCode }) { return mods + n.text }
        guard let c = event.charactersIgnoringModifiers?.uppercased(), c.count == 1, c != "\u{1B}" else { return nil }
        return mods + c
    }

    /// Words a search can match besides the glyphs: "cmd k" finds ⌘K.
    static func words(_ text: String) -> String {
        modifiers.filter { text.contains($0.glyph) }.map(\.word).joined(separator: " ") + " " + text.filter { !"⌃⌥⇧⌘".contains($0) }
    }
}

private extension NSEvent.ModifierFlags {
    init(_ m: EventModifiers) {
        self = []
        if m.contains(.command) { insert(.command) }
        if m.contains(.option) { insert(.option) }
        if m.contains(.shift) { insert(.shift) }
        if m.contains(.control) { insert(.control) }
    }
}
