import CoreSpotlight
import Foundation
import MboxCore

/// Adds the emails of each opened mailbox to Spotlight (S-062), once per version of the mailbox and again every 30 days
/// it is opened, because entries expire (SpotlightItems), off the main thread.
@MainActor
enum SpotlightIndexer {
    nonisolated static let enabledKey = "showInSpotlight"
    nonisolated private static let doneKey = "spotlightIndexed"   // [opened path: mailbox version; "" while entries are being added]
    private static var done: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: doneKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: doneKey) }
    }

    nonisolated static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    static func index(opened: URL, mailbox: String, file: MboxFile, _ messages: [MessageMeta]) {
        guard enabled, Snapshot.dir == nil, PerfProbe.mode == nil else { return }
        let path = opened.path
        let stamp = (try? FileManager.default.attributesOfItem(atPath: file.url.path)).map {
            "\(($0[.size] as? NSNumber)?.intValue ?? 0)-\(($0[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        } ?? ""
        let version = "\(stamp)-\(Int(Date().timeIntervalSince1970 / (30 * 86_400)))"
        guard done[path] != version else { return }
        done[path] = ""   // noted first, so entries of a run that is cut short can still be removed
        Task.detached(priority: .background) {
            let index = CSSearchableIndex.default()
            try? await index.deleteSearchableItems(withDomainIdentifiers: [path])
            let items = SpotlightItems.items(path: path, mailbox: mailbox, messages)
            for start in stride(from: 0, to: items.count, by: 1000) {
                // Turned off, or the index deleted, meanwhile: the batch before this one may have landed after that.
                guard await done[path] != nil else { try? await index.deleteSearchableItems(withDomainIdentifiers: [path]); return }
                do { try await index.indexSearchableItems(Array(items[start ..< min(start + 1000, items.count)])) } catch { return }
            }
            let kept = await MainActor.run {
                if done[path] != nil { done[path] = version }
                return done[path] != nil
            }
            if !kept { try? await index.deleteSearchableItems(withDomainIdentifiers: [path]) }
        }
    }

    /// Emails of mailboxes whose index is gone leave Spotlight: after Delete Index, and at launch for indexes `mbox` or
    /// the cleanup of unused ones removed.
    static func removeDeleted() {
        guard Snapshot.dir == nil, PerfProbe.mode == nil else { return }
        let gone = IndexStore.withoutIndex(Array(done.keys))
        guard !gone.isEmpty else { return }
        gone.forEach { done[$0] = nil }
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: gone)
    }

    /// Settings › Privacy › Show emails in Spotlight turned off: every item goes.
    static func removeAll() {
        UserDefaults.standard.removeObject(forKey: doneKey)
        CSSearchableIndex.default().deleteAllSearchableItems()
    }
}
