import MboxCore
import SwiftUI

// Settings › General: appearance, theme, app icon, text size, the message list, Apple Intelligence, language.

struct GeneralSettings: View {
    @AppStorage("groupThreads") private var groupThreads = false
    @AppStorage("twoLineRows") private var twoLineRows = false
    @AppStorage("readerOnRight") private var readerOnRight = false
    @AppStorage(AppAppearance.key) private var appearance = ""
    @AppStorage(AppIcon.key) private var appIcon = AppIcon.standard
    @Bindable private var theme = ThemeStore.shared
    @State private var language = AppLanguage.chosen
    @State private var launchLanguage = AppLanguage.chosen
    @AppStorage(TextSize.key) private var textStep = 0
    @AppStorage(Summarise.key) private var useAI = true

    var body: some View {
        Form {
            Section {
                HStack(spacing: Space.lg) {
                    Spacer(minLength: 0)
                    AppearanceTile(name: "System", value: "", selection: $appearance)
                    AppearanceTile(name: "Light", value: "light", selection: $appearance)
                    AppearanceTile(name: "Dark", value: "dark", selection: $appearance)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, Space.xs)
                .onChange(of: appearance) { _, v in AppAppearance.apply(v) }
                .settingHighlight("appearance")
                VStack(alignment: .leading, spacing: Space.md) {
                    SettingLabel("Theme", "paintpalette.fill", .orange)
                    HStack(spacing: Space.sm) {
                        Spacer(minLength: 0)
                        ForEach(Theme.all) { ThemeTile(theme: $0, selection: $theme.themeID) }
                        Spacer(minLength: 0)
                    }
                }
                .padding(.vertical, Space.xs)
                .settingHighlight("theme")
                VStack(alignment: .leading, spacing: Space.md) {   // the tiles get the row's full width
                    SettingLabel("App icon", "app.badge", .purple)
                    HStack(spacing: Space.md) {
                        Spacer(minLength: 0)
                        ForEach(AppIcon.all, id: \.id) { AppIconTile(id: $0.id, name: $0.name, selection: $appIcon) }
                        Spacer(minLength: 0)
                    }
                }
                .padding(.vertical, Space.xs)
                .onChange(of: appIcon) { _, v in AppIcon.apply(v) }
                .settingHighlight("appIcon")
                LabeledContent {
                    HStack(spacing: Space.sm) {
                        Image(systemName: "textformat.size.smaller").foregroundStyle(.secondary).accessibilityHidden(true)
                        Slider(value: Binding(get: { Double(textStep) }, set: { textStep = Int($0.rounded()) }),
                               in: Double(TextSize.range.lowerBound)...Double(TextSize.range.upperBound), step: 1)
                            .accessibilityValue("\(Int(13 + textStep)) points")
                        Image(systemName: "textformat.size.larger").foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                    .frame(maxWidth: 220)
                } label: {
                    SettingLabel("Text size", "textformat.size", .blue)
                }
                .settingHighlight("textSize")
            } header: {
                Text("Appearance")
            } footer: {
                Text("A theme colours the window and the accent, in light and dark. The app icon colour shows in the Dock and in Finder. Text size applies to the whole window. View › Bigger (⌘+) and Smaller (⌘-) change it too.").settingsFooter()
            }
            Section {
                Picker(selection: $groupThreads) {
                    Text("Messages").tag(false)
                    Text("Conversations").tag(true)
                } label: { SettingLabel("Show", "bubble.left.and.bubble.right", .green) }
                .settingHighlight("groupThreads")
                Picker(selection: $twoLineRows) {
                    Text("Compact").tag(false)
                    Text("With Preview").tag(true)
                } label: { SettingLabel("Rows", "list.bullet.rectangle", .orange) }
                .settingHighlight("twoLineRows")
                Picker(selection: $readerOnRight) {
                    Label("Below the List", systemImage: "rectangle.split.1x2").tag(false)
                    Label("Right of the List", systemImage: "rectangle.split.2x1").tag(true)
                } label: { SettingLabel("Reader", "rectangle.split.2x1", .indigo) }
                .settingHighlight("readerOnRight")
            } header: {
                Text("Message List")
            } footer: {
                Text(groupThreads ? "One row per conversation; selecting it shows every email in the thread."
                                  : "One row per email. Drag the divider between the list and the reader to resize them.")
                    .settingsFooter()
            }
            if Summarise.device != nil {   // absent where the Mac can't run it
                Section {
                    Toggle(isOn: $useAI) { SettingLabel("Use Apple Intelligence", "apple.intelligence", .purple) }
                        .settingHighlight("appleIntelligence")
                } header: {
                    Text("Apple Intelligence")
                } footer: {
                    Text("Adds Summarise and Ask to conversations, and answers questions in Quick Find (⌘K). It runs on this Mac; your mail never leaves it.")
                        .settingsFooter()
                }
            }
            Section {
                Picker(selection: $language) {
                    Text("System (\(AppLanguage.name(AppLanguage.system)))").tag("")
                    ForEach(AppLanguage.available, id: \.self) { Text(verbatim: AppLanguage.name($0)).tag($0) }
                } label: { SettingLabel("Language", "globe", .blue) }
                .onChange(of: language) { _, v in AppLanguage.chosen = v }
                .settingHighlight("language")
            } footer: {
                Text(language == launchLanguage ? "Missing a language? CONTRIBUTING.md on GitHub says how to add one."
                                                : "Mboxer uses the new language the next time it opens.")
                    .settingsFooter()
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
    }
}

/// System, Light or Dark as a small picture of a window, as in System Settings › Appearance.
struct AppearanceTile: View {
    let name: LocalizedStringKey
    let value: String
    @Binding var selection: String

    var body: some View {
        let on = selection == value
        Button { selection = value } label: {
            VStack(spacing: Space.xs) {
                preview
                    .frame(width: 68, height: 46)   // grid: ok appearance thumbnail
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))   // grid: ok thumbnail radius, as System Settings
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)   // grid: ok thumbnail radius, as System Settings
                        .strokeBorder(on ? Palette.accent : Color.secondary.opacity(0.3), lineWidth: on ? 3 : 1))   // grid: ok selection ring
                Text(name).font(.callout).foregroundStyle(on ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder var preview: some View {
        switch value {
        case "light": window(light: true)
        case "dark": window(light: false)
        default: HStack(spacing: 0) { window(light: true); window(light: false) }
        }
    }

    func window(light: Bool) -> some View { ThemeWindow(theme: ThemeStore.shared.theme, light: light) }
}

/// A small picture of the window in a theme: backdrop, a pane card, an accent bar.
struct ThemeWindow: View {
    let theme: Theme
    let light: Bool

    var body: some View {
        let s = theme.surfaces
        ZStack(alignment: .topLeading) {
            s.map { Color(hex: light ? $0.backdrop.light : $0.backdrop.dark) } ?? (light ? Color(white: 0.93) : Color(white: 0.17))
            RoundedRectangle(cornerRadius: 3)   // grid: ok thumbnail detail
                .fill(s.map { Color(hex: light ? $0.pane.light : $0.pane.dark) } ?? (light ? Color.white : Color(white: 0.28)))
                .padding(.top, Space.sm).padding(.leading, Space.sm)
            RoundedRectangle(cornerRadius: 2).fill(theme.accent.map { Color(hex: $0) } ?? .accentColor)
                .frame(width: 18, height: 4)   // grid: ok thumbnail detail
                .padding(.top, Space.md).padding(.leading, Space.md)
        }
    }
}

/// One theme: its window in light and dark, ringed when chosen.
struct ThemeTile: View {
    let theme: Theme
    @Binding var selection: String

    var body: some View {
        let on = selection == theme.id
        Button { selection = theme.id } label: {
            VStack(spacing: Space.xs) {
                HStack(spacing: 0) { ThemeWindow(theme: theme, light: true); ThemeWindow(theme: theme, light: false) }
                    .frame(width: 52, height: 36)   // grid: ok theme thumbnail
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(on ? Palette.accent : Color.secondary.opacity(0.3), lineWidth: on ? 3 : 1))   // grid: ok selection ring
                Text(theme.name).font(.caption).foregroundStyle(on ? .primary : .secondary).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// One Dock icon colour: its picture, ringed when chosen.
struct AppIconTile: View {
    let id: String
    let name: String
    @Binding var selection: String

    var body: some View {
        let on = selection == id
        Button { selection = id } label: {
            Group {
                // Scaled past the picture's transparent Dock margin (412 of 512 px), so the icon fills its 48 pt box.
                if let image = AppIcon.image(id) { Image(nsImage: image).resizable().scaleEffect(512 / 412) } else { Color.clear }
            }
            .frame(width: 48, height: 48)   // grid: ok icon thumbnail
            .padding(Space.xs)
            // Concentric with the icon's corner (about 11 pt at 48 pt) plus the 4 pt gap.
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(on ? Palette.accent : Color.clear, lineWidth: 2))   // grid: ok selection ring
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
