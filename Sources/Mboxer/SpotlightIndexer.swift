import CoreSpotlight
import Foundation
import MboxCore

/// Adds the emails of each opened mailbox to Spotlight (S-062), once per version of the mailbox, off the main thread.
@MainActor
enum SpotlightIndexer {
    nonisolated static let enabledKey = "showInSpotlight"
    nonisolated private static let doneKey = "spotlightIndexed2"   // [opened path: mailbox version]; 2: entries that never expire

    nonisolated static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    static func index(opened: URL, mailbox: String, file: MboxFile, _ messages: [MessageMeta]) {
        guard enabled, Snapshot.dir == nil, PerfProbe.mode == nil else { return }
        let path = opened.path
        let stamp = (try? FileManager.default.attributesOfItem(atPath: file.url.path)).map {
            "\(($0[.size] as? NSNumber)?.intValue ?? 0)-\(($0[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        } ?? ""
        guard (UserDefaults.standard.dictionary(forKey: doneKey) as? [String: String])?[path] != stamp else { return }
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
                done[path] = stamp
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
