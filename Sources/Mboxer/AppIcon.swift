import AppKit

/// The Dock icon's colour (Settings › General). Indigo is the bundle's own Liquid Glass icon; the others are pictures
/// from tools/icon_variants.sh. Every colour stays colourful in dark mode; a picked one has no tinted or clear look.
enum AppIcon {
    static let key = "appIcon"
    static let standard = "indigo"
    /// Ids match the pictures tools/icon_variants.sh renders.
    static let all: [(id: String, name: String)] = [
        ("indigo", "Indigo"), ("blue", "Blue"), ("teal", "Teal"), ("green", "Green"),
        ("orange", "Orange"), ("red", "Red"), ("pink", "Pink"), ("graphite", "Graphite"),
    ]

    static func image(_ id: String) -> NSImage? {
        Bundle.main.url(forResource: "AppIcon-\(id)", withExtension: "heic").flatMap(NSImage.init(contentsOf:))
    }

    /// Nil clears the override, so the Dock shows the real .icon with every system look (and a missing picture
    /// falls back to it).
    @MainActor static func apply(_ id: String? = UserDefaults.standard.string(forKey: key)) {
        let picture = id.flatMap { $0 == standard ? nil : image($0) }
        NSApp.applicationIconImage = picture
        // The Dock shows the bundle's own icon while the app launches and after it quits, so the colour also goes on
        // the bundle as its custom (Finder) icon. That adds an `Icon\r` file; the ad-hoc signature still verifies.
        // Written only when it changed, or when a reinstall dropped it.
        let app = Bundle.main.bundlePath, onBundle = "appIconOnBundle"
        guard app.hasSuffix(".app") else { return }   // `swift run` has no bundle
        let custom = FileManager.default.fileExists(atPath: app + "/Icon\r")
        let stale = picture == nil ? custom : !custom || UserDefaults.standard.string(forKey: onBundle) != id
        if stale, NSWorkspace.shared.setIcon(picture, forFile: app) {   // false where the bundle is read-only
            UserDefaults.standard.set(id, forKey: onBundle)
        }
    }
}
