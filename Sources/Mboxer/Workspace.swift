import AppKit
import MboxCore

/// Every mailbox open in the window, one `AppModel` each, and the one shown (S-087). Switching keeps each mailbox's
/// index, selection and search; the sidebar's "Open Mailboxes" section lists them.
@MainActor @Observable
final class Workspace {
    static let shared = Workspace()

    private(set) var models: [AppModel]
    var current: AppModel
    private static let openKey = "openMailboxes"
    private static let currentKey = "currentMailbox"
    private static let groupsKey = "openMailboxGroups"

    private init() {
        let first = AppModel()
        models = [first]
        current = first
    }

    /// A model with nothing open or opening: the next mailbox opens in it instead of adding a row.
    private func isEmpty(_ m: AppModel) -> Bool { m.file == nil && !m.indexing && m.folder == nil }

    func openPanel() {
        let panel = NSOpenPanel()
        panel.message = String(localized: "Choose an mbox file, a Google Takeout .zip or .tgz, a mailbox exported from Apple Mail, or a folder of mailboxes")
        panel.canChooseDirectories = true   // Apple Mail exports a Name.mbox folder
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK, !panel.urls.isEmpty { open(panel.urls) }
    }

    /// Shows the mailbox if it is open already; otherwise opens it beside the others.
    @discardableResult
    func open(_ urls: [URL]) -> AppModel {
        if urls.count == 1, let m = model(for: urls[0]) {
            current = m
            if m.folder?.mailboxes.contains(urls[0]) == true { m.switchMailbox(urls[0]) }
            return m
        }
        let target: AppModel
        if isEmpty(current) {
            target = current
        } else {
            target = AppModel()
            models.append(target)
        }
        current = target
        target.picked = urls
        target.open(urls)
        return target
    }

    /// The open model showing this mailbox, or the folder it belongs to.
    func model(for url: URL) -> AppModel? {
        let url = Archive.isArchive(url) ? (Archive.unpacked(url) ?? url) : url   // a Takeout .zip opened again
        let path = url.standardizedFileURL.path
        let inside = Set(MailboxSource.mailboxes(in: url).map(\.standardizedFileURL.path))   // a folder opened again
        return models.first { m in
            if m.openedURL?.standardizedFileURL.path == path { return true }
            let folder = Set(m.folder?.mailboxes.map(\.standardizedFileURL.path) ?? [])
            return folder.contains(path) || (!inside.isEmpty && inside.isSubset(of: folder))
        }
    }

    /// Closes one mailbox; the next one shows. Closing the last leaves an empty window (S-088).
    func close(_ m: AppModel) {
        guard let i = models.firstIndex(where: { $0 === m }) else { return }
        m.close()
        if models.count == 1 { return }   // the window keeps one (empty) model
        models.remove(at: i)
        if current === m { current = models[min(i, models.count - 1)] }
    }

    /// Asks, then closes the mailbox and deletes its index from this Mac; the mailbox file stays, unless it is
    /// Mboxer's own copy (S-089).
    func deleteIndex(of m: AppModel) {
        let urls = m.folder?.mailboxes ?? m.openedURL.map { [$0] } ?? []
        let size = ByteCountFormatter.string(fromByteCount: IndexStore.size(of: urls), countStyle: .file)
        let alert = NSAlert()
        let copy = urls.contains { IndexStore.isCopy($0) }
        if let folder = m.folder {   // one row in the sidebar, but every mailbox of the folder goes
            alert.messageText = String(inflecting: "Delete the indexes of the ^[\(urls.count) mailbox](inflect: true) in “\(folder.name)”?")
            alert.informativeText = copy
                ? String(localized: "The mailboxes close. Their indexes and Mboxer’s copy of the mail (\(size)) are removed from this Mac. The original archive or Maildir isn’t touched: without it, this email is gone.")
                : String(localized: "The mailboxes close and their indexes (\(size)) are removed from this Mac. The mailboxes themselves aren’t touched; opening them again rebuilds the indexes.")
        } else {
            alert.messageText = String(localized: "Delete the index of “\(m.displayName)”?")
            alert.informativeText = copy
                ? String(localized: "The mailbox closes. Its index and Mboxer’s copy of the mail (\(size)) are removed from this Mac, with any other mailbox from the same archive. The original archive or Maildir isn’t touched: without it, this email is gone.")
                : String(localized: "The mailbox closes and its index (\(size)) is removed from this Mac. The mailbox itself isn’t touched; opening it again rebuilds the index.")
        }
        alert.addButton(withTitle: String(localized: "Delete Index")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        TestRun.hide(alert.window)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let together = Self.paths(IndexStore.deletedTogether(with: urls))
        for other in models where other === m || !together.isDisjoint(with: Self.paths([other.openedURL].compactMap { $0 })) {
            close(other)   // first, so no index task writes the files again
        }
        IndexStore.delete(of: urls)
        SpotlightIndexer.removeDeleted()
    }

    /// Settings › Stored on This Mac (S-130): one mailbox's index by the path it was made from. An open mailbox goes
    /// through `deleteIndex(of:)` (it closes first); a closed one asks here.
    func deleteIndex(path: String, name: String, size: String) {
        let file = URL(fileURLWithPath: path), copy = IndexStore.isCopy(file)
        let together = Self.paths(IndexStore.deletedTogether(with: [file]))
        // `openedURL` too: `file` is nil while the mailbox is still being indexed
        if let m = models.first(where: { !together.isDisjoint(with: Self.paths([$0.file?.url, $0.openedURL, $0.openedURL.flatMap { Maildir.savedCopy(of: $0) }].compactMap { $0 })) }) { return deleteIndex(of: m) }
        let size = copy ? ByteCountFormatter.string(fromByteCount: IndexStore.size(of: [file]), countStyle: .file) : size
        let alert = NSAlert()
        alert.messageText = String(localized: "Delete the index of “\(name)”?")
        alert.informativeText = copy
            ? String(localized: "Its index and Mboxer’s copy of the mail (\(size)) are removed from this Mac, with any other mailbox from the same archive. The original archive or Maildir isn’t touched: without it, this email is gone.")
            : String(localized: "Its index (\(size)) is removed from this Mac. The mailbox itself isn’t touched; opening it again rebuilds the index.")
        alert.addButton(withTitle: String(localized: "Delete Index")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        TestRun.hide(alert.window)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        IndexStore.delete(path: path)
        SpotlightIndexer.removeDeleted()
    }

    private static func paths(_ urls: [URL]) -> Set<String> { Set(urls.map { $0.resolvingSymlinksInPath().path }) }

    func select(_ index: Int) {
        if models.indices.contains(index) { current = models[index] }
    }

    // MARK: launch and quit

    /// Reopens what was open at quit: each folder, set of files or archive as picked (S-145), showing the mailbox each
    /// showed and the one that was current. Falls back to the S-087 list of mailboxes, then to the last one.
    func restore(from d: UserDefaults = .standard) {
        let exists = { FileManager.default.fileExists(atPath: $0) }
        let groups = d.array(forKey: Self.groupsKey) as? [[String: Any]]
            ?? (d.stringArray(forKey: Self.openKey) ?? d.string(forKey: "lastMailboxPath").map { [$0] } ?? []).map { ["open": [$0]] }
        for g in groups {
            let paths = (g["open"] as? [String] ?? []).filter(exists)
            guard !paths.isEmpty else { continue }
            let m = open(paths.map { URL(fileURLWithPath: $0) })
            if let shown = g["shown"] as? String { m.switchMailbox(URL(fileURLWithPath: shown)) }
        }
        if let c = d.string(forKey: Self.currentKey), let m = model(for: URL(fileURLWithPath: c)) { current = m }
    }

    func save(to d: UserDefaults = .standard) {
        let groups: [[String: Any]] = models.compactMap { m in
            guard let shown = m.openedURL?.path else { return nil }
            let open = m.picked.isEmpty ? [shown] : m.picked.map(\.path)
            return ["open": open, "shown": shown]
        }
        d.set(groups, forKey: Self.groupsKey)
        d.set(current.openedURL?.path, forKey: Self.currentKey)
    }
}
