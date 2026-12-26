import AppKit
import MboxCore
import SwiftUI
import UniformTypeIdentifiers

/// What the user does with messages: reader commands, export (.eml and PDF), Quick Look and attachments.
extension AppModel {
    // MARK: message commands

    /// What the reader shows: the whole conversation or the single email.
    var shownMessages: [ParsedMessage] {
        guard selection.count == 1 else { return [] }
        if !threadMessages.isEmpty { return conversation?.map(\.msg) ?? [] }
        return reading.map { [$0] } ?? []
    }
    /// The newest email in the reader (the one Load Remote Images applies to).
    var newestShownID: Int? { threadMessages.isEmpty ? readingID : conversation?.last?.id }
    /// Load Remote Images has something to do: the shown email asks for remote pictures not loaded yet.
    func canLoadRemoteImages(always: Bool) -> Bool {
        !always && newestShownID != nil && remoteImagesID != newestShownID && shownMessages.contains(where: \.hasRemoteImages)
    }

    /// Selects the next (+1) or previous (-1) row of the list; the first row when nothing is selected.
    func step(_ d: Int) {
        guard !filtered.isEmpty else { return }
        let i = selection.count == 1 ? filtered.firstIndex { selection.contains($0.id) } : nil
        let j = i.map { min(max($0 + d, 0), filtered.count - 1) } ?? 0
        selection = [filtered[j].id]
    }

    /// Quick Look one message (default: the selected one) as an .eml; Mail's previewer draws it.
    func quickLook(_ id: Int? = nil) {
        guard let file, let id = id ?? (selection.count == 1 ? selection.first : nil), let m = meta(id) else { return }
        clearPreviews()
        let dir = Self.previewDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            previewURL = try Exporter.export(file, [m], to: dir).first
        } catch {
            errorTitle = String(localized: "Couldn't Preview Message")
            errorMessage = error.localizedDescription
        }
    }

    /// Opens one message's Original in its own window (S-070); a conversation row shows its newest message.
    func showOriginal(_ id: Int? = nil) {
        guard let file, let id = id ?? (selection.count == 1 ? selection.first : nil), let m = meta(id) else { return }
        let newest = groupThreads ? threadIDs[m.thread]?.compactMap(meta).max { $0.sortDate < $1.sortDate } : nil
        originalRequest = OriginalRef(path: file.url.path, meta: newest ?? m)
    }

    /// Show Messages on the People page: all mail from or to that address, or to any address of a grouped person.
    func showMessages(of person: Person) {
        selectedYear = nil
        selectedLabel = ""
        searchText = (person.addresses.isEmpty ? [person] : person.addresses)
            .map { "from:\($0.address) OR to:\($0.address)" }.joined(separator: " OR ")
        showPeople = false
    }

    // MARK: people fixes (S-103)

    /// Split into Own Person: the address leaves the person it was grouped into.
    func splitPerson(_ address: String, undo: UndoManager?) {
        changeFixes("Split Person", undo) { $0.split(address) }
    }

    /// Dropping people on a person, or Merge on several selected rows: every address joins `target`.
    func mergePeople(_ people: [Person], into target: Person, undo: UndoManager?) {
        changeFixes("Merge People", undo) { fixes in
            for p in people where p.id != target.id {
                for a in p.addresses.isEmpty ? [p] : p.addresses { fixes.merge(a.address, into: target.address) }
            }
        }
    }

    private func changeFixes(_ name: String.LocalizationValue, _ undo: UndoManager?, _ change: (inout PeopleFixes) -> Void) {
        let old = PeopleFixes.load()
        var new = old
        change(&new)
        if new != old { setFixes(new, undoing: old, name: String(localized: name), undo) }
    }

    private func setFixes(_ fixes: PeopleFixes, undoing old: PeopleFixes, name: String, _ undo: UndoManager?) {
        do { try fixes.save() } catch {
            errorTitle = String(localized: "Couldn't Save the Change")
            errorMessage = error.localizedDescription
            return
        }
        Workspace.shared.models.forEach { $0.regroupPeople(fixes) }   // fixes apply to every open mailbox
        undo?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated { model.setFixes(old, undoing: fixes, name: name, undo) }
        }
        undo?.setActionName(name)
    }

    // MARK: export

    /// Exports `rows` (the right-clicked rows), or the selection.
    func exportSelected(_ rows: Set<Int>? = nil) {
        let ids = messageIDs(rows ?? selection)
        let metas = messages.filter { ids.contains($0.id) }
        guard let file, !metas.isEmpty, exportProgress == nil else { return }
        Task { if let dir = await chooseFolder(prompt: "Export") { export(file, metas, to: dir) } }
    }

    private func export(_ file: MboxFile, _ metas: [MessageMeta], to dir: URL) {
        guard exportProgress == nil else { return }
        let flag = CancelFlag()
        exportFlag = flag
        exportProgress = (0, metas.count)
        Task.detached(priority: .userInitiated) { [weak self] in
            var urls: [URL] = []
            var failure: Error?
            for (i, m) in metas.enumerated() {
                if flag.cancelled { break }
                do { urls += try Exporter.export(file, [m], to: dir) } catch { failure = error; break }
                if i % 20 == 0 { await self?.setExportProgress(i + 1, metas.count) }
            }
            await self?.finishExport(urls, dir: dir, failure: failure)
        }
    }

    /// Label, year or All Messages: what the list shows before any search.
    var listName: String {
        if let y = selectedYear { return String(y) }
        let l = selectedLabel
        return l.isEmpty ? String(localized: "All Messages") : GmailLabels.isCategory(l) ? GmailLabels.categoryName(l) : l
    }

    /// Default export file name: the saved search, the search, or the list ("Inbox", "from bank").
    var exportName: String {
        Exporter.safeName(activeSavedSearch?.name ?? (searchText.isEmpty ? listName : searchText), fallback: mailboxName)
    }

    /// The messages of `rows` (right-clicked or selected), or every message the list shows, in file order.
    func exportMetas(_ rows: Set<Int>?, wholeList: Bool) -> [MessageMeta] {
        messageIDs(wholeList ? Set(filtered.map(\.id)) : rows ?? selection).sorted().compactMap(meta)
    }

    /// Exports the rows, or the whole list, as one .mbox file (S-071); progress and Cancel in the status bar.
    func exportMailbox(_ rows: Set<Int>? = nil, wholeList: Bool = false) {
        guard let file else { return }
        exportFile(rows, wholeList: wholeList, ext: "mbox") { metas, url, progress, cancelled in
            try Exporter.writeMbox(file, metas, to: url, progress: progress, cancelled: cancelled)
        }
    }

    /// Exports the rows, or the whole list, as a spreadsheet (S-072).
    func exportSpreadsheet(_ rows: Set<Int>? = nil, wholeList: Bool = false) {
        exportFile(rows, wholeList: wholeList, ext: "csv") { metas, url, _, _ in
            try Exporter.csv(metas).write(to: url, options: .withoutOverwriting)
            return true
        }
    }

    /// Save panel named after the list, then `write` off the main thread with progress, Cancel and Finder reveal.
    private func exportFile(_ rows: Set<Int>?, wholeList: Bool, ext: String,
                            write: @escaping @Sendable ([MessageMeta], URL, @escaping (Int) -> Void, @escaping () -> Bool) throws -> Bool) {
        let metas = exportMetas(rows, wholeList: wholeList)
        guard !metas.isEmpty, exportProgress == nil else { return }
        let sources = [file?.url, openedURL].compactMap { $0 }   // now: the mailbox can change while the panel is open
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = exportName + "." + ext
        Task {
            guard let url = await runSheet(panel) else { return }
            let flag = CancelFlag()
            exportFlag = flag
            exportProgress = (0, metas.count)
            let result = await Task.detached(priority: .userInitiated) { () -> Result<Bool, Error> in
                Result {
                    try Exporter.replacing(url, sources: sources) { new in
                        try write(metas, new, { n in Task { @MainActor in self.setExportProgress(n, metas.count) } }, { flag.cancelled })
                    }
                }
            }.value
            exportProgress = nil
            exportFlag = nil
            switch result {
            case .success(true):
                showInFinder([url], in: url.deletingLastPathComponent())
                info = String(inflecting: "Exported ^[\(metas.count) message](inflect: true)")
            case .success(false): info = String(localized: "Export cancelled")
            case .failure(let error):
                errorTitle = String(localized: "Couldn't Export “\(url.lastPathComponent)”")
                errorMessage = error.localizedDescription
            }
        }
    }

    /// The emails in the reader, oldest first: the conversation, or the one email.
    var shownItems: [ConversationItem] {
        guard selection.count == 1 else { return [] }
        if !threadMessages.isEmpty { return conversation ?? [] }
        guard let id = readingID, let m = meta(id), let msg = reading else { return [] }
        return [ConversationItem(meta: m, msg: msg)]
    }

    /// Exports what the reader shows: the newest email or the whole conversation, as one PDF or as .eml files.
    func exportShown(conversation whole: Bool, pdf: Bool) {
        let all = shownItems
        guard let newest = all.last else { return }
        export(whole ? all : [newest], pdf: pdf)
    }

    /// Exports one message of the reader (by message id) as a PDF or an .eml file.
    func exportMessage(_ id: Int, pdf: Bool) {
        if let it = shownItems.first(where: { $0.id == id }) { export([it], pdf: pdf) }
    }

    /// Saves `items` as one PDF (save panel) or as .eml files (folder panel), then shows them in Finder.
    func export(_ items: [ConversationItem], pdf: Bool) {
        guard let file, let newest = items.last, exportProgress == nil else { return }
        if !pdf {
            Task { if let dir = await chooseFolder(prompt: "Export") { export(file, items.map(\.meta), to: dir) } }
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = (Exporter.emlName(newest.meta) as NSString).deletingPathExtension + ".pdf"
        Task {
            guard let url = await runSheet(panel) else { return }
            exportProgress = (0, 1)
            do {
                try await PDFExport.write(items, mailbox: mailboxName, to: url)
                showInFinder([url], in: url.deletingLastPathComponent())
                info = String(localized: "Exported \(url.lastPathComponent)")
            } catch {
                errorTitle = String(localized: "Couldn't Export PDF")
                errorMessage = error.localizedDescription
            }
            exportProgress = nil
        }
    }

    /// In conversation mode a row stands for its whole thread.
    func messageIDs(_ rows: Set<Int>) -> Set<Int> {
        groupThreads ? Set(rows.flatMap { id in meta(id).flatMap { threadIDs[$0.thread] } ?? [id] }) : rows
    }

    /// Saves the attachments of right-clicked rows; parses those messages off the main thread first.
    func saveAttachments(of rows: Set<Int>) {
        guard let file else { return }
        let metas = messageIDs(rows).compactMap(meta).filter { !$0.attachments.isEmpty }
        guard !metas.isEmpty else { return }
        Task {
            let parts = await Task.detached(priority: .userInitiated) {
                metas.flatMap { ParsedMessage(data: file.rawMessage($0)).allAttachments }   // forwarded emails' too
            }.value
            saveAll(parts)
        }
    }

    /// Copies the chosen gallery items (or all it shows) to a folder, with progress and Cancel in the status bar (S-101).
    func saveGalleryItems(_ ids: Set<GalleryItem.ID>? = nil) {
        let items = galleryShown.filter { ids?.contains($0.id) ?? true }
        guard let file, !items.isEmpty, exportProgress == nil else { return }
        let metas = byID
        Task {
            guard let dir = await chooseFolder(prompt: "Save") else { return }
            let flag = CancelFlag()
            exportFlag = flag
            exportProgress = (0, items.count)
            let result = await Task.detached(priority: .userInitiated) { () -> Result<[URL], Error> in
                Result {
                    try Gallery.save(items, from: file, metas: metas, to: dir,
                                     progress: { n in Task { @MainActor in self.setExportProgress(n, items.count) } },
                                     isCancelled: { flag.cancelled })
                }
            }.value
            exportProgress = nil
            exportFlag = nil
            switch result {
            case .success(let urls):
                showInFinder(urls, in: dir)
                info = String(inflecting: "Saved ^[\(urls.count) file](inflect: true)")
            case .failure(let error):
                errorTitle = String(localized: "Couldn't Save the Files")
                errorMessage = error.localizedDescription
            }
        }
    }

    func cancelExport() { exportFlag?.cancelled = true }

    private func setExportProgress(_ done: Int, _ total: Int) {
        if exportProgress != nil { exportProgress = (done, total) }
    }

    private func finishExport(_ urls: [URL], dir: URL, failure: Error?) {
        exportProgress = nil
        exportFlag = nil
        if let failure {
            errorTitle = String(localized: "Export Stopped")
            errorMessage = String(localized: "\(urls.count) messages were exported before an error: \(failure.localizedDescription)")
        }
        showInFinder(urls, in: dir)
        info = String(inflecting: "Exported ^[\(urls.count) email file](inflect: true)")
    }

    // MARK: attachments

    private static var previewDir: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Mboxer-Preview", isDirectory: true)
    }

    /// Quick Look needs a file: decode (off the main thread) into a private temp folder, cleared on next preview and at quit.
    func preview(_ part: MimePart) { preview { try Exporter.saveAttachments([part], to: $0).first } }

    /// Quick Look of whatever `write` puts in the temp folder it is given (a file inside a .zip, S-152).
    func preview(_ write: @escaping @Sendable (URL) throws -> URL?) {
        clearPreviews()
        let dir = Self.previewDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        Task {
            do {
                previewURL = try await Task.detached(priority: .userInitiated) {
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                            attributes: [.posixPermissions: 0o700])
                    return try write(dir)
                }.value
            } catch {
                errorTitle = String(localized: "Couldn't Preview Attachment")
                errorMessage = error.localizedDescription
            }
        }
    }

    func clearPreviews() {
        try? FileManager.default.removeItem(at: Self.previewDir)
    }

    func save(_ part: MimePart) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = part.displayName
        Task {
            guard let url = await runSheet(panel) else { return }
            do {
                try await Task.detached(priority: .userInitiated) { try part.decodedData().write(to: url, options: .atomic) }.value
            } catch {
                errorTitle = String(localized: "Couldn't Save Attachment")
                errorMessage = error.localizedDescription
            }
        }
    }

    func saveAll(_ parts: [MimePart]) {
        guard !parts.isEmpty else { return }
        Task {
            guard let dir = await chooseFolder(prompt: "Save") else { return }
            do {
                let urls = try await Task.detached(priority: .userInitiated) { try Exporter.saveAttachments(parts, to: dir) }.value
                showInFinder(urls, in: dir)
            } catch {
                errorTitle = String(localized: "Couldn't Save Attachments")
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: saved searches

    func applySavedSearch(_ s: SavedSearch) {
        selectedLabel = s.label
        selectedYear = nil
        searchText = s.query
    }

    func saveCurrentSearch(named name: String) {
        reloadSavedSearches()   // keep changes `mbox saved` made meanwhile
        savedSearches = SavedSearchStore.adding(savedSearches, name: name, query: searchText, label: selectedLabel)
    }

    func renameSavedSearch(_ id: UUID, to name: String) {
        reloadSavedSearches()   // keep changes `mbox saved` made meanwhile
        savedSearches = SavedSearchStore.renaming(savedSearches, id: id, to: name)
    }

    func deleteSavedSearch(_ id: UUID) {
        reloadSavedSearches()   // keep changes `mbox saved` made meanwhile
        savedSearches = SavedSearchStore.removing(savedSearches, id: id)
    }
}

/// Runs a save/open panel as a sheet on the main window (a free panel when there is none).
@MainActor
func runSheet(_ panel: NSSavePanel) async -> URL? {
    TestRun.hide(panel)
    if let w = NSApp.mainWindow { return await panel.beginSheetModal(for: w) == .OK ? panel.url : nil }
    return panel.runModal() == .OK ? panel.url : nil
}

/// Selects the files just written in Finder; more than 200 only open their folder.
@MainActor
func showInFinder(_ urls: [URL], in dir: URL) {
    if urls.isEmpty || TestRun.noteShown(urls) { return }
    if urls.count <= 200 { NSWorkspace.shared.activateFileViewerSelecting(urls) } else { NSWorkspace.shared.open(dir) }
}

@MainActor
func chooseFolder(prompt: String.LocalizationValue) async -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.prompt = String(localized: prompt)
    return await runSheet(panel)
}

extension AppModel {
    /// Clear Filters (S-128): the search with its chips, and the year; the mailbox or label stays.
    func clearFilters() {
        searchText = ""
        selectedYear = nil
    }
}
