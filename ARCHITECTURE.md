# Architecture

Two targets plus a CLI, dependencies point one way: MboxViewer → MboxCore, mboxcheck → MboxCore.

- **MboxCore** (library, no UI, fully unit-tested in Tests/MboxCoreTests): mbox scanning (`Mbox.swift`; parsed parts are slices
  of the memory-mapped file), the binary on-disk index keyed by size+mtime+head hash (`IndexStore.swift`), MIME parsing, forwarded emails and S/MIME/PGP security state (`MIME.swift`), iCalendar event parsing (`CalendarEvent.swift`), Outlook `winmail.dat` TNEF unpacking (`TNEF.swift`), Gmail-style queries (`Query.swift`), the body-search index
  (`BodyIndex.swift`), quote folding (`Quote.swift`), which messages the list shows plus per-label search match counts (`MessageFilter.swift`), saved searches (`SavedSearch.swift`), and where
  exported PDFs break into pages (`PageBreaks.swift`), where a mailbox came from and which file to read for it
  (`MailboxSource.swift`: Gmail, an Apple Mail `.mbox` folder, Thunderbird, other), and read/starred/deleted state
  from Thunderbird and `Status:` headers plus the one unread rule for list and Search (`MailFlags.swift`).
  Everything here takes plain values and is safe off the main thread.
- **MboxViewer** (SwiftUI app): `AppModel` (@Observable, @MainActor) owns the open mailbox, filter/sort state,
  the reader selection and exports; heavy work runs in detached tasks and every result checks it is still current
  (CancelFlag or the newest Task). `AppModel.swift` holds state, opening, filtering, the reader and body search;
  `AppModel+Actions.swift` holds what the user does with messages (commands, .eml/PDF export, Quick Look, attachments).
  `PDFExport` renders the print page offscreen and asks `PageBreaks` where to cut. Views: `ContentView` (window, list, sidebar, status), `Conversation` + `ConversationParts` (reader page HTML, forwarded insets, event cards, signed/encrypted display),
  `ReaderView` (WKWebView wrapper; dark bodies and pictures applied by script), `Avatars` (sender pictures), `Style`.
- **Snapshot mode** (`Snapshot.swift`, `scripts/snap.sh`): renders every page from `Tests/Fixtures/sample.mbox`.
- **Grid** (`Grid.swift`, `tools/grid-lint.sh`, `tools/check-layout.swift`): spacing comes from `Space` (4 pt steps);
  snapshots write `<page>-<mode>-layout.json` from `.gridProbe`s; `MBOXVIEWER_GRID=1` draws the grid. The reader page is HTML,
  so its card CSS follows the same steps by hand (comment in `ConversationHTML.css`).

Rules: table/list cells take plain values, never the environment model (docs/FIXLOG.md).
