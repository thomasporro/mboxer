# Architecture

Two targets plus a CLI, dependencies point one way: MboxViewer → MboxCore, mboxcheck → MboxCore.

- **MboxCore** (library, no UI, fully unit-tested in Tests/MboxCoreTests): mbox scanning (`Mbox.swift`; parsed parts are slices
  of the memory-mapped file), the binary on-disk index keyed by size+mtime+head hash (`IndexStore.swift`), MIME parsing and export (`MIME.swift`), Gmail-style queries (`Query.swift`), the body-search index
  (`BodyIndex.swift`), quote folding (`Quote.swift`) and which messages the list shows (`MessageFilter.swift`).
  Everything here takes plain values and is safe off the main thread.
- **MboxViewer** (SwiftUI app): `AppModel` (@Observable, @MainActor) owns the open mailbox, filter/sort state,
  the reader selection and exports; heavy work runs in detached tasks and every result checks it is still current
  (CancelFlag or the newest Task). Views: `ContentView` (window, list, sidebar, status), `Conversation` (reader page HTML),
  `ReaderView` (WKWebView wrapper; dark bodies and pictures applied by script), `Avatars` (sender pictures), `Style`.
- **Snapshot mode** (`Snapshot.swift`, `scripts/snap.sh`): renders every page from `Tests/Fixtures/sample.mbox`.

Rules: table/list cells take plain values, never the environment model (docs/FIXLOG.md).
