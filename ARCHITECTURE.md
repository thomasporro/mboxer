# Architecture

Three targets plus two command lines and a Quick Look extension, dependencies point one way: Mboxer → MboxCore, MboxCLI → MboxCore, mbox → MboxCLI, mboxcheck → MboxCore, MboxQuickLook → MboxCore. The one outside dependency is Sparkle, in Mboxer only (`Updates.swift`).

- **MboxCore** (library, no UI, fully unit-tested in Tests/MboxCoreTests): mbox scanning (`Mbox.swift`; parsed parts are slices
  of the memory-mapped file), the binary on-disk index keyed by size+mtime+head hash, with `paths.json` (which index each path uses) and 90-day pruning (`IndexStore.swift`), folders of mailboxes (`MailboxSource.mailboxes(in:)`), MIME parsing, forwarded emails and S/MIME/PGP security state (`MIME.swift`), iCalendar event parsing (`CalendarEvent.swift`), Outlook `winmail.dat` TNEF unpacking (`TNEF.swift`), Gmail-style queries (`Query.swift`), the body-search index
  (`BodyIndex.swift`, `.body` and the attachment-text `.atts` index), sender dark-mode CSS switched off (`DarkMode.swift`),
  everyone in the mailbox with counts and fast column sorts, grouped into persons by name with split/merge fixes in
  `people.json` beside the index (`People.swift`, `PeopleFixes`; the `person:` operator in `Query.swift` expands to every
  address), sender verification and Received hops (`Trust.swift`), email text cut for on-device summaries
  (`SummaryText.swift`) and the Ask filter turned into a query with relaxation steps (`AskFilter.swift`), typed words
  turned into filters by rules (`SearchIntent.swift`: people, dates, attachments; uses `People.nameWords`), DKIM
  signatures verified against a given TXT record and DMARC policies read (`DKIM.swift`, no network), quote folding (`Quote.swift`), which messages the list shows plus per-label search match counts (`MessageFilter.swift`), saved searches (`SavedSearch.swift`), and where
  exported PDFs break into pages (`PageBreaks.swift`), where a mailbox came from and which file to read for it
  (`MailboxSource.swift`: Gmail, an Apple Mail `.mbox` folder, Thunderbird, other), and read/starred/deleted state
  from Thunderbird and `Status:` headers plus the one unread rule for list and Search (`MailFlags.swift`), a mailbox's Quick Look
  summary (`MailboxSummary.swift`) and its Spotlight items (`SpotlightItems.swift`).
  Everything here takes plain values and is safe off the main thread.
- **Mboxer** (SwiftUI app): `Workspace.shared` (@Observable, @MainActor) holds one `AppModel` per open mailbox and
  which one shows; the window injects `workspace.current` as the environment model, and `ContentView`'s detail is keyed by
  the model so switching rebuilds it. Windows: main (`WorkspaceRoot`), `WelcomeView` (shown when nothing is open),
  `SettingsView` (`SettingsRequest` opens a tab and highlights one setting; the search index and shared parts live in
  SettingsView.swift, each page in its own file: SettingsGeneral, SettingsPrivacy (Reading and Privacy), SettingsAbout,
  ShortcutsSettings). Text size is one `TextSize` step applied by `.scaledFont`, `TextSize.controlSize` and the reader's
  page zoom. Colours come from `ThemeStore` (Theme.swift): `.themed()` on every scene root sets the tint, and views use
  `Palette` (accent, backdrop, pane). Strings go through `String(localized:)` or `String.LocalizationValue` parameters;
  translations are Resources/Localization/<lang>.lproj, checked by tools/strings.sh.
  Each `AppModel` (@Observable, @MainActor) owns its mailbox, filter/sort state,
  the reader selection and exports; heavy work runs in detached tasks and every result checks it is still current
  (CancelFlag or the newest Task). `AppModel.swift` holds state, opening, filtering, the reader and body search;
  `AppModel+Actions.swift` holds what the user does with messages (commands, .eml/PDF export, Quick Look, attachments).
  `PDFExport` renders the print page offscreen and asks `PageBreaks` where to cut. Views: `ContentView` (window, list, sidebar, status), `Conversation` + `ConversationParts` (reader page HTML, forwarded insets, event cards, signed/encrypted display),
  `ReaderView` (WKWebView wrapper; dark bodies and pictures applied by script), `Avatars` (sender pictures), `Style`.
  Long lists are AppKit tables with cells from plain values: `MessageTable` (`NativeTable.swift`, hosted SwiftUI cells) and
  `PeopleList` (`PeopleView.swift`, NSOutlineView of persons and their addresses); SwiftUI `Table` stalled on 20k rows.
  `GalleryView` shows attachments, off until Settings turns it on (`AppModel.galleryKey`; text in photos needs it);
  photo, document or other (`Gallery.kind`) and a document's type (`GalleryItem.DocumentType`) come from one extension
  table, `DocumentType.byExtension`, which the Document Type menu and the `type:` operator in `Query.swift` share;
  `Thumbnails` caches CGImages (NSCache, 24 MB cap, 3 renders at once). Quick Look's panel takes the keys while open, so a
  local key monitor in `GalleryView` moves the selection with the arrows.
  `QuickFind` (⌘K) is the first feature sub-model: its own @Observable owned by AppModel, drawn as an overlay
  (`QuickFindPanel`); it is mailbox-wide only: matches and Search use `SearchIntent` (or the planner for a whole
  question), and Ask; with conversations grouped its rows are conversations, and an email it opens keeps the searched
  words highlighted in the reader (`QuickFind.opened`) while it stays selected. Asking about one conversation lives in its header (`ConversationAsk.swift`, `AppModel.threadAsk`,
  keyed like the summary); `runAsk` streams into either Ask through a key path. The sender badge and its panel are HTML
  (`ConversationParts.trust`): a label for a hidden checkbox, closed by Escape from ReaderView's script. Check senders
  online (`OnlineCheck.swift`, off by default) looks keys up with dnssd off the main thread (3 s timeout, session cache)
  and fills the panel's `.mbv-online` line through `HTMLView.online`, without reloading. Image text (OCR) starts from
  `startImageText()`, at open after the text indexes or when Settings turns it on.
  On-device AI (`Summary.swift`, `Ask.swift`) uses FoundationModels, weak-linked in `Package.swift` so the app still
  runs before macOS 26; `Summarise.state` gates the menu items and says why when off, and is nil when Settings › General
  turns Apple Intelligence off (`Summarise.device` is what the Mac can do).
- **MboxCLI** (library, `mbox` is its 3-line executable; tests in Tests/MboxCLITests): the command line for agents (M8). One
  table of commands (`Commands*.swift`) feeds the CLI, `help` and the MCP server (`MCP.swift`, `mbox mcp`). It opens the
  mailbox itself with MboxCore and the same cached indexes as the app, instead of talking to the running app: the mailbox
  is read-only, so there is no writer to protect, and an agent can query any mailbox without changing the user's window.
  Output is built for few tokens: `Fmt` (tab-separated tables, short dates), `TextRender` (HTML to text, quotes and
  signature cut, long links to `[n host]`, cut at `--max` with a note), `Render` (one message, events, attachments).
  Shared state with the app is only preferences (`AppPrefs`: recent mailboxes, saved searches in `local.mboxer`) and
  `mboxer://open` (`AgentLink.swift`), which shows a result in the window. `build.sh` ships it as
  `Mboxer.app/Contents/Helpers/mbox`; `scripts/install-cli.sh` links `~/.local/bin/mbox`. The app also runs it as its
  text-in-photos helper (`mbox _read-images`, `ImageTextHelper.swift`, S-148): Vision's models stay loaded once used, and
  only a process that quits gives that memory back. `ImageTextHelper.read` is the one call: the helper when the bundle has
  it, else this process (snapshot mode, tests). The app restarts a helper silent for 5 minutes, and the helper exits when
  the app does.
- **Snapshot mode** (`Snapshot.swift`, `scripts/snap.sh`): renders every page from `Tests/Fixtures/sample.mbox`, run from a
  `.build/snap/Mboxer.app` bundle stamped with the real SDK so Liquid Glass draws. `scripts/perf.sh`
  measures opening and scrolling through `PerfProbe.swift`. The pages `export` and `delete-index` (`ActionChecks.swift`) run
  these actions, answer their panels and alerts, and check the files written.
- **Grid** (`Grid.swift`, `tools/grid-lint.sh`, `tools/check-layout.swift`): spacing comes from `Space` (4 pt steps);
  snapshots write `<page>-<mode>-layout.json` from `.gridProbe`s; `MBOXER_GRID=1` draws the grid. The reader page is HTML,
  so its card CSS follows the same steps by hand (comment in `ConversationHTML.css`).

Rules: table/list cells take plain values, never the environment model (docs/FIXLOG.md).

- **MboxQuickLook** (Quick Look preview extension, sandboxed, data-based HTML): `PreviewProvider` renders `MailboxSummary`;
  `build.sh` wraps it as `Contents/PlugIns/MboxQuickLook.appex` with `Resources/QuickLook/` Info.plist and entitlements.
