# Architecture review, 2026-12-05 (end of M1)

Hot spots: AppModel.swift (440 lines, touched by every M1 story), ContentView.swift (601 lines).
Fix log: 3 entries, all in AppModel/views (environment in table cells, context-menu ids, stale background results).

## Message filtering as a pure function in MboxCore  [Strong]

Files: Sources/MboxViewer/AppModel.swift (`AppModel.filter`, `MessageMeta.sortDate`)
Signal: pure logic inside a @MainActor store; tests cannot reach it (the app target has no test target).
Problem: label filter, query match and one-row-per-conversation grouping decide what the user sees, and none of it is tested.
S-005 moved it into a nonisolated static func, so it already takes plain values.
Proposal:
```swift
public enum MessageFilter {
    public static func rows(_ messages: [MessageMeta], query: SearchQuery, label: String,
                            hits: [String: Set<Int>], fields: [SearchFields], oneRowPerThread: Bool) -> [MessageMeta]
}
extension MessageMeta { public var sortDate: Date }
```
Benefits: locality (the list's content rule lives in one tested place); MboxCoreTests covers labels, queries and grouping.
Proof of same behavior: same code moved verbatim; snapshots of list, conversation, search-none unchanged; new unit tests.
Plan: 1 commit (move + tests).

## Split ContentView.swift by feature  [Worth exploring]

Files: Sources/MboxViewer/ContentView.swift (601 lines: window, search options, filter chips, command bar, split handle, sidebar, table, rows, sort menu, status bar, reader).
Signal: file over 600 lines.
Done 2026-12-05 (start of M3). Proposal: SearchViews.swift (SearchOptions, FilterChips, Chip), ListViews.swift (MessageTable, MessageList, MessageRow, SortMenu, StatusBar), keep ContentView/Sidebar/Reader.
Do it when M3 (toolbar, menus) next touches these views, so the move and the change don't fight.

## Test hooks in the app target  [Speculative]

Files: AppModel.swift, ContentView.swift, MboxViewerApp.swift, Snapshot.swift (MBOXVIEWER_* env vars).
They are small and read once; a debug bridge would cost more than they do today.

## Top recommendation
Message filtering as a pure function in MboxCore.

## Considered, not recommended
- Splitting AppModel into OpenModel/ReaderModel/ExportModel: the parts share selection and the open file; splitting now adds plumbing without locality gains.
- A protocol over MboxFile for tests: the fixture mbox already makes real files cheap.

## Check-in at end of M2

ContentView.swift grew to 684 lines (EmptyWindow, IndexingView, NoResults added). The "Split ContentView.swift by feature" card stays
Worth exploring and is first in line when M3 reworks the toolbar and menus. No new Strong candidates.

## Check-in at end of M3

ContentView.swift split done (2071774): ContentView 270, SearchViews 200, ListViews ~190, StateViews 77 lines.
AppModel.swift is now ~520 lines (message commands, Quick Look, attachment saving). Under the 600-line trigger; if M4 adds
more commands, move "message commands" + "export" + "attachments" into an AppModel+Actions.swift extension (pure move).
ReaderWeb is a static weak reference to the one reader web view: fine with one window; revisit if the app gets multiple windows.
No Strong candidates.

## Check-in at end of M4

AppModel.swift is 547 lines (under the 600 trigger); the planned AppModel+Actions.swift move can wait. Conversation.swift is 340
lines, mostly page CSS; moving the CSS string into its own file is the cheapest way under 300 if it grows. IndexStore moved out of
Mbox.swift into IndexStore.swift. No Strong candidates.

## Check-in 2026-12-06 (after M5 export work)

AppModel.swift had grown to 629 lines (PDF and per-message export), past the 600 trigger.
- Done (8a402f7): the planned pure move of message commands, export and attachments into `AppModel+Actions.swift`;
  AppModel.swift is 402 lines. Cost: `threadIDs` is readable and `exportFlag`, `exportProgress`, `info` are settable
  module-wide, because an extension in another file can't reach `private` members. Only the model writes them.
- Done (8c760b4): PDF page breaks (`PageBreaks.cuts`) moved from PDFExport into MboxCore with 8 tests. This is the
  logic behind the 14,400 pt fix (FIXLOG), which before this had only a manual check.
Remaining untested app-side logic: the export menu's choices (ExportMenu) and the stale-result guards in AppModel;
both need a debug bridge or an app test target, still Speculative. No Strong candidates.

## Check-in at end of M5 (any mbox)

No file near 600 lines (AppModel 415, MIME 394, Conversation 386). Fix log: one new entry (unread rule), now in MboxCore.

### One table of Gmail's system labels  [Worth exploring]
Files: Sources/MboxViewer/Style.swift (`GmailLabels.system`: names and icons), Sources/MboxCore/Query.swift
(`SearchQuery.systemLabels`: in:/is: keys), Sources/MboxCore/MailFlags.swift (read, unread, received key sets).
Signal: drifted copies; S-043 had to add "Deleted" and the unread keys in two of the three.
Proposal: one `SystemLabel` list in MboxCore (search key, Takeout names in each language, SF Symbol name, role:
location / state / category); the sidebar, Search and MailFlags read it.
Do it when the next story adds a language or a system label. Not Strong: today's copies agree and are tested.

## Check-in at end of M6 (everything inside an email)

No file near 600 lines (MIME 454, AppModel 415, Conversation 368, TNEF 230, ConversationParts 156, CalendarEvent 143).
New parsing (`CalendarEvent`, `TNEF`, `ParsedMessage.Security`, nested `forwarded`) lives in MboxCore with 58 passing tests;
reader extensions (`ConversationParts.swift`) kept `Conversation.swift` under 400 lines. No Strong candidates.

### Shared message parts between reader and PDF export  [Speculative]
Files: Sources/MboxViewer/ConversationParts.swift, Sources/MboxViewer/PrintHTML.swift.
Signal: `PrintHTML` mirrors the encrypted notice and `winmail.dat` label, but does not yet print forwarded insets or event cards.
Revisit only if a story asks for forwarded emails or calendar invitations in exported PDFs.

## Check-in at end of M7 (better search)

No file near 600 lines (MIME 454, AppModel 451, Conversation 371, ContentView 331, Query 322, SearchViews 277, ReaderView 266).
Per-label search counts (`MessageFilter.labelCounts`), highlight term extraction (`SearchQuery.highlightTerms`) and saved-search
persistence (`SavedSearch`, `SavedSearchStore`) all live in MboxCore with 61 passing tests; DOM highlighting runs in-place in
`ReaderView` without reloading the WebView. No Strong candidates.

## Check-in at end of M9 (many mailboxes)

AppModel.swift is 508 lines (folder of mailboxes, years), the only file past 400; MIME 454, ContentView 379.
New logic (folder listing, cached counts, year counts and filter, index pruning, In-Reply-To threading) lives in MboxCore
with tests (66 passing). No Strong candidates.

### Mailbox opening out of AppModel  [Worth exploring]
Files: Sources/MboxViewer/AppModel.swift (open, load, finishOpen, folder, recents: ~150 lines).
Signal: AppModel heads for 600 lines; opening is the part that grew in M4, M5 and M9.
Proposal: `AppModel+Open.swift` extension (pure move, like `AppModel+Actions`), when AppModel passes 600 lines.

## Check-in at end of M10 (Finder)

New target `MboxQuickLook` (Quick Look extension, depends only on MboxCore); its data comes from `MailboxSummary` (tested).
Spotlight items are built in MboxCore (`SpotlightItems`, tested); the app only writes them (`SpotlightIndexer`).
No file near 600 lines. No Strong candidates.

## Check-in at end of M11 (every email reads right)

New pure logic in MboxCore with tests: `HTMLBalance`, `DarkMode` (moved from the app), Content-Type name= in the scanner.
Two FIXLOG entries (CSS value bounds, PDF height in quirks mode), neither in a hot spot. No Strong candidates.

## Check-in at end of M12 (sturdier code)

Done: one `SystemLabel` table (S-067, also the shared category prefixes); the export menu's choices (`ExportChoice`) and the
reader's stale-result guard (`Latest`) are pure MboxCore types with tests (S-068). 77 core tests, 14 CLI tests.
Remaining untested app logic: the AppModel open/switch flow for folders (S-057), covered only by snapshots.
AppModel.swift is ~515 lines; see "Mailbox opening out of AppModel" (Worth exploring) above. No Strong candidates.
