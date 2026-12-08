import AppKit
import SwiftUI

/// Settings › Shortcuts: every shortcut by menu, searchable, and the menu ones changeable (S-135).
/// Doubles as the cheat sheet (Help › Keyboard Shortcuts).
struct ShortcutsSettings: View {
    @AppStorage(Shortcuts.key) private var raw = ""
    @State private var query = ProcessInfo.processInfo.environment["MBOXVIEWER_SHORTCUTS_SEARCH"] ?? ""
    @State private var recording: String?
    @State private var monitor: Any?
    @State private var hint: String?

    var custom: [String: String] { Shortcuts.decode(raw) }

    /// Words match the title, menu or modifier names; a one-letter word is a key, so "cmd k" finds ⌘K, not Quick Look.
    func matches(_ fields: String...) -> Bool {
        let keys = fields.last ?? ""
        let hay = fields.joined(separator: " ") + " " + Shortcuts.words(keys)
        let key = keys.filter { !"⌃⌥⇧⌘".contains($0) }
        return query.split(separator: " ").allSatisfy { w in
            w.count == 1 ? key.localizedCaseInsensitiveContains(w) : hay.localizedCaseInsensitiveContains(w)
        }
    }

    var body: some View {
        let custom = custom
        let shown = Shortcuts.all.filter { matches($0.title, $0.menu, Shortcuts.text($0.id, custom)) }
        let fixed = Shortcuts.fixed.filter { matches($0.title, $0.place, $0.keys) }
        Form {
            ForEach(["File", "Edit", "View", "Message", "Window", "Help"], id: \.self) { menu in
                let rows = shown.filter { $0.menu == menu }
                if !rows.isEmpty {
                    Section(menu) {
                        ForEach(rows) { row(for: $0, custom) }
                    }
                }
            }
            if !fixed.isEmpty {
                Section {
                    ForEach(fixed, id: \.title) { f in
                        LabeledContent {
                            Text(f.keys).monospaced()
                        } label: {
                            Text(f.title)
                            Text(f.place)   // the second line: where the keys work
                        }
                    }
                } header: {
                    Text("Outside the Menus")
                } footer: {
                    Text("These keys work in the list, Quick Find and the attachments gallery; they can't be changed.").settingsFooter()
                }
            }
            if shown.isEmpty && fixed.isEmpty {
                ContentUnavailableView.search(text: query)
            }
            Section {
                Button("Restore Defaults") { raw = ""; recording = nil }
                    .disabled(custom.isEmpty)
            } footer: {
                Text(hint ?? "Click a shortcut, then press the new keys with ⌘, ⌥ or ⌃. ⌫ removes it, ⎋ cancels.").settingsFooter()
            }
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .top, spacing: 0) {
            searchField.background(Color(nsColor: .windowBackgroundColor))   // rows scroll under a solid band, not the bare field
        }
        .onChange(of: recording) { _, id in listen(id != nil) }
        .onDisappear { recording = nil }
    }

    var searchField: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search shortcuts", text: $query).textFieldStyle(.plain)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .glassCapsule()
        .padding(.horizontal, Space.xl)
        .padding(.top, Space.md)
        .padding(.bottom, Space.md)   // rows start clear of the field (S-136)
    }

    func row(for s: Shortcut, _ custom: [String: String]) -> some View {
        let text = Shortcuts.text(s.id, custom)
        let clash = text.isEmpty ? nil : Shortcuts.all.first { $0.id != s.id && Shortcuts.text($0.id, custom) == text }
        return LabeledContent {
            HStack(spacing: Space.sm) {
                if let clash {
                    Label("Also \(clash.title)", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.caption)
                        .help("Two commands share \(text); the menu runs only one of them")
                }
                if custom[s.id] != nil {
                    Button { set(s.id, nil) } label: { Image(systemName: "arrow.uturn.backward") }
                        .buttonStyle(.borderless)
                        .help("Restore \(s.standard)")
                        .accessibilityLabel("Restore \(s.title) to \(s.standard)")
                }
                Button { recording = recording == s.id ? nil : s.id } label: {
                    Text(recording == s.id ? "Type a shortcut" : text.isEmpty ? "None" : text)
                        .monospaced(recording != s.id && !text.isEmpty)
                        .foregroundStyle(text.isEmpty && recording != s.id ? .secondary : .primary)
                        .frame(minWidth: 72)   // grid: ok room for "⌃⌥⇧⌘X"
                }
                .glassButton(prominent: recording == s.id)
                .accessibilityLabel("\(s.title) shortcut: \(text.isEmpty ? "none" : text)")
                .accessibilityHint("Press to record a new shortcut")
            }
        } label: {
            Text(s.title)
        }
        .settingHighlight("shortcut.\(s.id)")
    }

    func set(_ id: String, _ text: String?) {
        var c = custom
        c[id] = text == Shortcuts.all.first(where: { $0.id == id })?.standard ? nil : text
        raw = c.isEmpty ? "" : Shortcuts.encode(c)
    }

    /// While a row records, key presses go to it, not to the menus.
    func listen(_ on: Bool) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        hint = nil
        guard on else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let id = recording else { return event }
            if event.keyCode == 53 { recording = nil; return nil }   // ⎋ cancels
            if event.keyCode == 51, event.modifierFlags.isDisjoint(with: [.command, .option, .control]) {   // ⌫ removes
                set(id, ""); recording = nil; return nil
            }
            if let text = Shortcuts.text(of: event) {
                set(id, text); recording = nil
            } else {
                hint = "Use ⌘, ⌥ or ⌃ with a key, so typing still works."
            }
            return nil
        }
    }
}

