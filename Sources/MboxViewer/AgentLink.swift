import AppKit
import MboxCore

/// `mboxviewer://open?path=<mailbox>&id=<message>&q=<query>&label=<label>`, sent by `mbox open` (S-055): shows an agent's
/// result to the user. Opens the mailbox if it is not the one shown, runs the search, then selects the message.
extension AppModel {
    func reveal(_ url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.host == "open" else { return }
        func value(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }
        // At once, not in the task: at launch this runs before the app reopens the last mailbox, which it then skips.
        if let path = value("path") {
            let wanted = URL(fileURLWithPath: path)
            // Another open mailbox, or one not open yet while this one shows mail: reveal it there (S-087).
            let ws = Workspace.shared
            if let other = ws.model(for: wanted), other !== self { ws.current = other; return other.reveal(url) }
            if ws.model(for: wanted) == nil, file != nil || indexing { return ws.open([wanted]).reveal(url) }
            let wantedFile = (try? MailboxSource.resolve(wanted).file)?.resolvingSymlinksInPath().path
            if file?.url.resolvingSymlinksInPath().path != wantedFile {
                if folder?.mailboxes.contains(wanted) == true { switchMailbox(wanted) } else { open(wanted) }
            }
        }
        Task {
            while indexing { try? await Task.sleep(for: .milliseconds(100)) }
            guard file != nil else { return }   // the open failed; its error is showing
            selectedLabel = value("label") ?? ""
            searchText = value("q") ?? ""
            await filtersSettled()
            guard let id = value("id").flatMap(Int.init), meta(id) != nil else { return }
            if !groupThreads, !filtered.contains(where: { $0.id == id }) {   // hidden by the current search or label
                selectedLabel = ""
                searchText = ""
                await filtersSettled()
            }
            selection = [id]
        }
    }

    /// Saved searches as stored now: `mbox saved add|rename|rm` may have changed them while the app ran.
    func reloadSavedSearches() {
        guard Snapshot.dir == nil else { return }
        let stored = SavedSearchStore.decode(UserDefaults.standard.data(forKey: "savedSearches"))
        if stored != savedSearches { savedSearches = stored }
    }
}
