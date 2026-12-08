import Foundation

/// The app was MboxViewer until S-139. The first run under the new name (app or `mbox`) moves the saved indexes and
/// copies the settings, recent mailboxes and saved searches, so nothing is rebuilt or lost. The old settings stay.
public enum Rename {
    public static func migrate(support: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
                               from: String = "local.mboxviewer", to: String = "local.mboxer") {
        let fm = FileManager.default
        let old = support.appendingPathComponent("MboxViewer"), new = support.appendingPathComponent("Mboxer")
        if fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) { try? fm.moveItem(at: old, to: new) }

        let from = from as CFString, to = to as CFString
        let user = kCFPreferencesCurrentUser, host = kCFPreferencesAnyHost
        guard (CFPreferencesCopyKeyList(to, user, host) as? [String] ?? []).isEmpty,
              var keys = CFPreferencesCopyKeyList(from, user, host) as? [String], !keys.isEmpty else { return }
        keys.removeAll { $0 == "spotlightIndexed" }   // Spotlight items belong to the old app id: add them again
        let values = CFPreferencesCopyMultiple(keys as CFArray, from, user, host)
        CFPreferencesSetMultiple(values, nil, to, user, host)
        CFPreferencesSynchronize(to, user, host)
    }
}
