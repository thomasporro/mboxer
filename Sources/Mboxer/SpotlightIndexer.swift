import CoreSpotlight
import Foundation
import MboxCore

/// Adds the emails of each opened mailbox to Spotlight (S-062), once per version of the mailbox and again every 30 days
/// it is opened, because entries expire (SpotlightItems), off the main thread.
@MainActor
enum SpotlightIndexer {
    nonisolated static let enabledKey = "showInSpotlight"
    nonisolated private static let doneKey = "spotlightIndexed"   // [opened path: mailbox version]

    nonisolated static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    static func index(opened: URL, mailbox: String, file: MboxFile, _ messages: [MessageMeta]) {
        guard enabled, Snapshot.dir == nil, PerfProbe.mode == nil else { return }
        let path = opened.path
        let stamp = (try? FileManager.default.attributesOfItem(atPath: file.url.path)).map {
            "\(($0[.size] as? NSNumber)?.intValue ?? 0)-\(($0[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        } ?? ""
        let version = "\(stamp)-\(Int(Date().timeIntervalSince1970 / (30 * 86_400)))"
        guard (UserDefaults.standard.dictionary(forKey: doneKey) as? [String: String])?[path] != version else { return }
        Task.detached(priority: .background) {
            let index = CSSearchableIndex.default()
            try? await index.deleteSearchableItems(withDomainIdentifiers: [path])
            let items = SpotlightItems.items(path: path, mailbox: mailbox, messages)
            for start in stride(from: 0, to: items.count, by: 1000) {
                guard enabled else { return }   // turned off meanwhile
                do { try await index.indexSearchableItems(Array(items[start ..< min(start + 1000, items.count)])) } catch { return }
            }
            await MainActor.run {
                var done = UserDefaults.standard.dictionary(forKey: doneKey) as? [String: String] ?? [:]
                done[path] = version
                UserDefaults.standard.set(done, forKey: doneKey)
            }
        }
    }

    /// Settings › Privacy › Show emails in Spotlight turned off: every item goes.
    static func removeAll() {
        UserDefaults.standard.removeObject(forKey: doneKey)
        CSSearchableIndex.default().deleteAllSearchableItems()
    }
}
