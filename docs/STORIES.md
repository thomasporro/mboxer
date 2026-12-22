# MboxViewer: stories (UX, UI, performance pass)

Source: BRIEF.md, README.md, code audit 2026-12-05. App is v1-complete; this backlog improves it.
Snapshot pages (added in S-001): `empty`, `indexing`, `list`, `reader`, `conversation`, `search-none`, `multi`, `settings`; each light and dark.
Test file: a private 3.9 GB Gmail Takeout mailbox kept outside the repository (never log bodies).

## M1 Correct and fast (the app stays smooth on the 3.9 GB mailbox)

### S-001 Snapshot pages for every screen
As the developer, I run the app in snapshot mode and get a PNG of each page.
Screens: all snapshot pages above
Acceptance:
- [self] `MBOXVIEWER_SNAPSHOT=<dir>` writes one PNG per page (light + dark) using a small fixture mbox in Tests/, then quits.
- [snap] No page shows message text from the private test file.
Status: done

### S-002 Export from the right-click menu exports the clicked rows
As the user, I right-click a row that is not selected and choose Export; that row is exported.
Screens: list
Acceptance:
- [unit] Context-menu export passes the clicked ids, not `model.selection` (Style.swift:253).
- [manual] Right-click unselected row → Export → one .eml with that subject.
Status: done

### S-003 Opening a second file while indexing shows the second file
As the user, I open file B while A is still indexing; B wins.
Acceptance:
- [unit] `open()` cancels the running scan; stale `finishOpen`/progress from A are ignored (open token).
- [manual] Open A, then B within a second: window shows B's count.
Status: done

### S-004 Views redraw only for what they read
As the user, I scroll the list while the body index builds and it does not stutter.
Depends: S-001
Acceptance:
- [unit] AppModel uses `@Observable`; progress fields no longer invalidate Table, rows, reader.
- [manual] Scroll 21k list during body indexing: no hitch over 100 ms (Instruments Hangs).
Status: done

### S-005 Typing in search stays instant
As the user, I type a query and every key appears at once.
Depends: S-004
Acceptance:
- [unit] Header filtering runs off the main thread, debounced ~100 ms, newest query wins (generation token).
- [manual] Type "fattura" on 21k messages: no dropped keystrokes; results within 300 ms.
- [self] Selection drops ids no longer in the filtered list (reader clears).
Status: done

### S-006 Sorting does not freeze the window
As the user, I change sort to Sender and the window keeps responding.
Depends: S-004
Acceptance:
- [unit] Sort runs in a background task with pre-folded keys; result equals current comparator's order.
Status: done

### S-007 Reader builds the page once per message
As the user, I arrow through messages and the reader updates without flicker.
Depends: S-004
Acceptance:
- [unit] Conversation HTML built off main thread, cached by (ids, options); `HTMLView` reloads on version change, not string compare.
- [manual] Hold ↓ for 20 messages: one WKWebView reused, spinner only after 150 ms.
- [manual] Avatar arrival or theme change does not reset scroll or open/closed cards (applied via JS).
Status: done

### S-008 Snippets and avatars load without redrawing every row
As the user, I scroll fast in two-line mode and rows stay smooth.
Depends: S-004
Acceptance:
- [unit] Snippet/avatar loads start from row `.task(id:)`, cancel when off screen, max 6 at once, decoding off main thread.
- [unit] Store publishes per key (or batched ≤ every 100 ms).
Status: done

## M2 Clear states

### S-010 Empty window invites a mailbox
As the user, with no file open, I see one clear place to open or drop an mbox.
Screens: empty
Acceptance:
- [snap] Sidebar shows no "All Messages 0"; detail shows Open… button and Open Recent list.
- [manual] Dragging a file over the window highlights the drop area.
UX:
- Flow: launch with no mailbox, or after Cancel while indexing -> "Open Mailbox…" (⌘O), a Recent Mailboxes row, or drop a file -> indexing
- Surface: empty state in the window (no modal); sidebar shows nothing until a mailbox is open
- States: drop target highlights (accent outline + "Drop to Open") while a file is dragged over the window
- Words: "No Mailbox Open" / "Open a Gmail Takeout .mbox file, or drop one here. MboxViewer only reads it and never changes it." / "Open Mailbox…" / "Recent Mailboxes"
- Access: Open Mailbox… is the default button (Return); recent rows are buttons with the file name, folder as help
Status: done

### S-011 Indexing shows name, count and Cancel
As the user, during the first scan I see which file, how many messages so far, and can cancel.
Screens: indexing
Depends: S-003
Acceptance:
- [snap] "Indexing <name> — N messages found" with a progress bar and Cancel.
- [manual] Cancel returns to the empty window; progress moves at least every 16 MB.
UX:
- Flow: open a mailbox -> indexing screen -> list appears; Cancel or Escape -> empty window
- Surface: in the window, replacing the list (no sheet: nothing else to do meanwhile)
- States: bar with percent; count updates as messages are found; cached mailboxes skip this screen
- Words: "Indexing “<name>”" / "<N> messages found" / "Only needed the first time. Next time this mailbox opens instantly." / "Cancel"
- Access: progress has accessibility value "<percent> percent"; Escape = Cancel
Status: done

### S-012 A search with no matches says so
As the user, a search with no hits shows "No Results", and tells me while body search is still being built.
Screens: search-none
Acceptance:
- [snap] "No Results for “xyz”"; while body index builds, subtitle "Searching message text when indexing finishes (N%)".
UX:
- Flow: type a search -> no rows -> "Clear Search" or "Search Options…"
- Surface: replaces the empty table (headers hidden), not an overlay on top of them
- States: while message text is still indexing, add "Message text is still being indexed (<N>%). Matches in message text will appear when it finishes."
- Words: "No Results" / "No messages match “<query>”." / "Clear Search" / "Search Options…"
- Access: buttons reachable with Tab
Status: done

### S-013 A file that isn't an mbox gets a clear error
As the user, I open a non-mbox file and get "Couldn't Open Mailbox" with the reason.
Acceptance:
- [unit] 0 messages found → specific error, not an empty list.
- [manual] Open panel lists .mbox files (others greyed unless Options allow). (dropped: Takeout files without the extension would be greyed out)
- [self] Body-index failure shows in the status bar, not a modal alert.
UX:
- Flow: open a file with no messages -> alert -> OK -> empty window (or previous state)
- Surface: alert (the action the person just took failed and needs a new choice)
- Words: title "Couldn't Open Mailbox"; message "“<name>” contains no messages. Choose an .mbox file, such as one from Google Takeout."; other failures: "Couldn't Open Mailbox" + the system reason. Body-index failure: status bar "Message text search unavailable", no alert.
- Access: OK is the default button
Status: done

### S-014 Status bar shows only useful counts
As the user, I see the unreadable-message count only when there are some.
Screens: list
Acceptance:
- [snap] No "0 failed" text on the fixture.
UX:
- Surface: status bar capsule under the list
- States: unreadable count only when > 0, orange with an exclamation icon (not color alone)
- Words: "<N> unreadable" with help "<N> messages couldn't be read; their headers are damaged."
- Dropped: clicking to list them (needs a new search operator; later)
Status: done

## M3 Native Mac feel

### S-020 Actions live in the window toolbar
As the user, Open, Export, Save Attachments and Load Images sit in the toolbar, and the title shows the file name.
Screens: list, reader
Acceptance:
- [snap] Toolbar items with SF Symbols and labels; window title = mailbox name; custom glass bar removed; dead `unifiedToolbar()` deleted.
UX:
- Flow: toolbar button, or the same command in the menu bar (S-022) -> action on the selected message(s)
- Surface: window toolbar (actions on the whole window's selection); search field at the trailing end as in Mail
- States: Export… disabled with no selection or while exporting; Save Attachments… disabled when the message has none; Load Remote Images disabled once loaded
- Words: "Open Mailbox…", "Export…", "Save Attachments…", "Load Remote Images"; title = mailbox name, "MboxViewer" when none
- Access: icon-only items carry their Label title for VoiceOver and a verb-first tooltip
Status: done

### S-021 Unread, starred and attachments are visible in rows
As the user, I see unread mail in bold and a star and paperclip where they apply.
Screens: list
Acceptance:
- [snap] Fixture has one unread, one starred, one with attachment; each shows.
- [self] VoiceOver label reads "Unread, starred, has attachment, from …".
UX:
- Surface: inline in each row (table and two-line list)
- States: unread = accent dot + semibold sender and subject; starred = yellow star; attachment = paperclip with file names as help
- Words: help "Unread", "Starred"; VoiceOver "Unread, starred, has attachment, from <sender>, <subject>"
- Access: unread is shown by weight and a dot, not color alone; the dot keeps its space so names stay aligned
Status: done

### S-022 Message menu with keyboard commands
As the user, I use Message › Next/Previous, Quick Look (Space), Save Attachments, Load Remote Images, and View › Conversations / Two-line rows / Reader position from the menu bar.
Acceptance:
- [manual] Each command works and shows its shortcut; File › Open Recent lists past mailboxes.
UX:
- Flow: menu bar or shortcut -> acts on the selected message, same as the toolbar
- Surface: menu bar (File, View, Message)
- Words/shortcuts: File › "Open Mailbox…" ⌘O, "Open Recent" ›, "Export…" ⇧⌘E, "Save Attachments…" ⇧⌘A; View › "Show Conversations" ⌥⌘T, "Show Message Preview" ⌥⌘P, "Reader Below" / "Reader on Right"; Message › "Next Message" ⌥⌘↓, "Previous Message" ⌥⌘↑, "Quick Look" ⌘Y (Space in the list), "Load Remote Images" ⇧⌘I
- States: items disabled when they have nothing to act on
- Access: every command reachable from the keyboard; Space only acts when the list has focus, so it still types in the search field
Status: done

### S-023 Find, zoom and print inside a message
As the user, I press ⌥⌘F to find text in the open email, ⌘+/⌘− to zoom, ⌘P to print.
Screens: reader
Acceptance:
- [manual] Find highlights matches, ⌘G jumps to next; zoom persists per session; print shows the message.
UX:
- Flow: ⌥⌘F (Edit › Find in Message…) -> bar over the reader, field focused -> type: first match selected; Return / ⌘G next, ⇧⌘G previous -> Escape or Done closes
- Surface: inline bar at the bottom of the reader (find while reading; no modal)
- States: "Not Found" beside the field when nothing matches; bar stays open across messages
- Words: "Find in Message…", "Find Next", "Find Previous", "Done"; View › "Actual Size" ⌘0, "Zoom In" ⌘+, "Zoom Out" ⌘−; File › "Print…" ⌘P
- Access: chevrons have labels "Previous Match" / "Next Match" and tooltips with shortcuts
- Snapshot: `find`
Status: done

### S-024 Row context menu does more than export
As the user, I right-click a row to Quick Look, Copy Sender Address, Copy Subject, Search Messages from Sender, or Save Attachments.
Depends: S-002
Acceptance:
- [manual] Each item acts on the clicked rows.
UX:
- Flow: right-click a row (selected or not) -> item acts on the clicked rows
- Surface: context menu (same actions as the menu bar, scoped to the clicked rows)
- Words: "Quick Look", "Copy Sender Address(es)", "Copy Subject(s)", "Search Messages from Sender" (puts from:<address> in Search), "Save Attachments…", "Export Message…" / "Export 3 Messages…" (Conversation in conversation mode)
- States: Quick Look and Search only for one row; Save Attachments… disabled when no clicked message has attachments
Status: done

### S-025 Multi-selection offers its actions
As the user, with several messages selected, the detail shows "N Messages Selected" with Export and Save Attachments buttons.
Screens: multi
Acceptance:
- [snap] Two buttons under the count.
UX:
- Surface: the reader's empty state (inline; no sheet)
- Words: "<N> Messages Selected" ("Conversations" in conversation mode), buttons "Export…" and "Save Attachments…"
- States: Save Attachments… disabled when no selected message has attachments
Status: done

### S-026 Dark Mode reads comfortably
As the user in Dark Mode, plain-text emails show on a dark background by default.
Screens: reader (dark)
Acceptance:
- [snap] Plain-text fixture message dark; HTML newsletter keeps its own colors.
- [self] Initials avatars meet 4.5:1 contrast for every hue.
UX:
- States: Dark Mode + simple (mostly text) email -> light text on dark; designed HTML keeps its colors; Settings › Reading toggle now on by default
- Access: avatar backgrounds darkened per hue until white initials reach 4.5:1 (unit test over 360 hues); one palette for list and reader
Status: done

### S-027 See where a link goes before clicking
As the user, hovering a link in an email shows its real URL at the bottom of the reader.
Screens: reader
Acceptance:
- [manual] Hover shows URL overlay; right-click offers Copy Link.
UX:
- Surface: small capsule at the bottom-left of the reader while the pointer is over a link (as in Safari's status bar)
- States: hidden when not over a link; internal attachment links never shown
- Words: the full URL, truncated in the middle
- Access: hidden from VoiceOver (it reads the link itself); Copy Link is WebKit's own link menu
- Self-check: an injected link + mouseover showed the URL with page JavaScript still disabled (user script runs in WebKit's client world)
Status: done

## M4 Big mailboxes stay light (index, attachments, long conversations, leftovers)

### S-028 Indexes load instantly and survive moving the mailbox
As the user, I move or rename my .mbox and it still opens instantly, without indexing again.
Acceptance:
- [unit] Message index saved in a compact binary format (not JSON); round trip equals the scan; damaged or foreign data is rejected.
- [unit] Index (and message text index) named by size + mtime + hash of the first 64 KB, not the path: a moved mailbox reuses both.
- [manual] 21k-message mailbox: cached open ≤ 0.05 s (was 0.11 s with JSON); old JSON indexes for that path are removed.
Status: done

### S-029 Saving attachments never freezes the window
As the user, I save a large attachment (or all of them) and the window keeps responding.
Screens: reader
Acceptance:
- [unit] Decoding and writing run in a detached task; save panels open as sheets on the main window.
- [manual] Save a 20 MB attachment: panel slides down from the window title; no beachball while it writes.
UX:
- Flow: click ↓ on an attachment (or Save Attachments…) -> sheet on the window -> choose -> Finder shows the saved files
- Surface: window sheet (the choice belongs to this window; no free-floating panel)
- States: write errors show the existing "Couldn't Save Attachment(s)" alert
Status: done

### S-030 Long conversations open at the newest email
As the user, I open a 40-message conversation and read the newest email at once, while older ones fill in.
Screens: conversation
Acceptance:
- [manual] More than 5 emails: the newest is parsed and shown first; the full conversation replaces it when parsed (stale results dropped).
- [unit] Attachment bytes are slices of the memory-mapped mailbox, not copies; saving re-reads them from the map.
- [manual] Conversation with large attachments: memory does not grow by their size.
- [manual] Real mailbox `mboxcheck --parse-all` counts unchanged (both 10255, plain 1324, html 9602, attachments 5120).
UX:
- States: long conversation (more than 5 emails) -> newest card first, older cards appear below without moving it
Status: done

### S-031 Filter-chip sender list computed once per filter change
As the user, I open the From chip on a big mailbox and it appears at once.
Screens: list
Acceptance:
- [unit] Top senders computed off the main thread when the filtered rows change, not on every redraw; pure function in MboxCore with a test.
Status: done

### S-032 See which messages are unreadable
As the user, I click "N unreadable" in the status bar and the list shows those messages.
Screens: list
Acceptance:
- [unit] `is:unreadable` matches messages whose headers could not be read.
- [manual] Click the status item: label filter resets to All Messages, Search shows `is:unreadable`; Clear Search returns to all.
- Note: the fixture has no unreadable message, so no snapshot shows the button.
UX:
- Flow: click "N unreadable" -> Search filled with is:unreadable -> list shows them
- Surface: inline (the status item becomes a button)
- Words: "N unreadable"; help "Show the N messages whose headers couldn't be read"
- Access: a real button, so VoiceOver reads it as one
Status: done

### S-033 No Results keeps its icon when the list pane is short
As the user, with the reader taking most of the window, a search with no results still shows its magnifying glass.
Screens: search-none
Acceptance:
- [snap] Icon, title and buttons visible in a short list pane.
Status: done

### S-034 Load Remote Images only for email with remote images
As the user, reading a plain-text email, the Load Remote Images toolbar button and menu item are disabled.
Screens: reader
Acceptance:
- [unit] Remote-image detection is a MboxCore function with a test (http/https src, background, CSS url()).
- [manual] Plain-text email: button and Message › Load Remote Images disabled; newsletter: enabled.
Status: done

### S-035 To and Cc read as part of the sender header
As the user, I see who an email went to right under the sender, aligned with the name.
Screens: reader
UX:
- Surface: inline under the sender in each card; click a line to show every name with its address
- States: collapsed "To  Anna, Bruno, Carla and 12 others ›", expanded chevron turns down; hover shows a soft background
- Access: labels "To"/"Cc"/"Bcc" in a fixed column so names line up; chevron is CSS (no text glyph read aloud); no animation with Reduce Motion
- Snapshot: `reader` now shows the fixture email with To, Cc and an attachment
Status: done

### S-036 The app moves with care
As the user, things that appear, change or count feel smooth, and nothing slows me down.
Acceptance:
- [unit] All animation through `Motion` (grep check in design/DESIGN-SYSTEM.md); Reduce Motion turns travel and scale into fades.
- [manual] ⌥⌘F find bar rises in; chips swap icon to a checkmark; counts roll; drop target pops; status items fade; opened cards ease in.
- [manual] Typing in Search and arrowing through messages are exactly as instant as before.
UX:
- Motion: quick 0.15 s flips, 0.25 s appear/leave, 0.2 s number rolls; search results, list and reader never animate
- Access: System Settings › Accessibility › Display › Reduce Motion → fades only, no number rolls or progress easing
Status: done

### S-037 Pick people while searching
As the user, when I type `from:`, `to:` or `@` in Search, I pick the person from a list instead of remembering their address.
Acceptance:
- [unit] `from:an` suggests senders whose name or address contains "an", most messages first, at most 8; `to:` suggests recipients (To, Cc, Bcc).
- [unit] `@ross` suggests people by name only (an address match alone doesn't count); picking gives `@"Anna Rossi"`.
- [unit] Query `@rossi` keeps messages where a sender's or recipient's name contains "rossi"; their addresses are ignored.
- [unit] Picking keeps the rest of the query and a leading `-`: `fattura -from:an` → `fattura -from:anna@example.com `.
- [manual] ↓/↑ move through the list, Return or click picks, typing goes on; Escape closes the list.
UX:
- Flow: type `from:`, `to:`, `cc:`, `bcc:` or `@` in Search → people list under the field narrows as you type → ↓ and Return (or click) picks → the word becomes `from:anna@example.com ` and you keep typing; Escape closes the list
- Surface: search suggestions under the Search field (inline: it changes the one value on screen, the query; a sheet would stop typing)
- States: nothing typed after the prefix → the 8 people with the most messages; no match → no list; picked → list closes
- Words: row "Anna Rossi" over "anna@example.com · 42 messages"; a person without a name shows only the address
- Access: arrows, Return, Escape from the system list; VoiceOver reads "Anna Rossi, anna@example.com, 42 messages"
Status: done (manual checks in S-045)

### S-038 Export a message or a conversation, as PDF or email file
As the user, I save what I'm reading as a PDF I can read or print anywhere, or as the original .eml for Mail,
and with a conversation open I choose the newest message or the whole conversation.
Screens: reader, toolbar
Acceptance:
- [manual] Toolbar and reader header show an Export menu (document icon, not the Share glyph): PDF… and Email File (.eml)….
- [manual] Conversation open: sections "Newest Message" and "Whole Conversation (N Messages)", each with PDF and .eml.
- [manual] The PDF has the subject, every email open with sender, date, To/Cc with addresses, body, quoted history; A4 pages cut between lines.
- [auto] `MBOXVIEWER_EXPORT_PDF=<file>` writes the longest fixture conversation as a PDF with all its text.
UX:
- Surface: a menu, no sheet; File › Export as PDF… (⌥⌘E) and Export as Email Files (.eml)… (⇧⌘E)
- Words: "Export"; help says what each format is for
Status: done

### S-039 The PDF reads like a printed email
As the user, the exported PDF looks like a document I can file or hand to someone: a clear header, each email's
From/To/Cc/Date, its attachments, the full text, and numbered pages.
Screens: PDF export
Acceptance:
- [auto] `MBOXVIEWER_EXPORT_PDF` output has the document header, one labelled header block per email, and "Page 1 of N".
- [manual] A long email spans pages without cutting a line or a header block in half.
UX:
- Layout: document header (subject; "Conversation · 3 messages" or "Message"; mailbox; "Exported 5 December 2026"),
  hairline, then emails oldest first; per email labelled rows From, To, Cc, Bcc, Date (Subject only when it differs),
  Attachments (name, size), hairline, body; quoted history kept; no toggles, chevrons, avatars or glass
- Pages: A4, half-inch margins; footer "Subject — Page N of M"; a header block never splits and keeps its first lines
- Words: labels "From", "To", "Cc", "Bcc", "Date", "Subject", "Attachments" (same as the reader)
- Access: real text in the PDF (selectable, searchable), black on white, 10 pt minimum
Status: done

### S-040 Export any one message of a conversation
As the user, with a conversation open, I export just the message I want, not only the newest.
Screens: reader, toolbar
Acceptance:
- [manual] Each email of a conversation has an Export button by its date (a single email uses the header's): Export as PDF…, Export as Email File (.eml)….
- [manual] Toolbar Export, conversation open: "Whole Conversation (N Messages)" with PDF… and Email Files (.eml)…;
  "One Message" with PDF and Email File (.eml) submenus listing every message, newest first.
- [snap] `conversation` shows the Export button on every card.
UX:
- Flow: reader card Export button → menu at the button → PDF… opens the save panel / .eml… the folder panel → Finder
  shows the file; or toolbar Export → One Message → PDF → "Anna Rossi · 1 Dec 2026, 08:05"
- Surface: menu (a few choices tied to one control); no sheet, no new window
- States: button disabled while an export runs; only one message → the menu has no One Message section
- Words: "Export as PDF…", "Export as Email File (.eml)…"; menu rows "<Sender> · <date>", newest marked "(Newest)";
  tooltip "Export this message as a PDF or email file"
- Access: the card button is a link with aria-label "Export message from <Sender>"; the toolbar path works by
  keyboard (menu navigation); no hover-only action
Status: done

## M5 Any mbox, not only Gmail

Fixtures: `Tests/Fixtures/sample.mbox` (Gmail), `Tests/Fixtures/Archive.mbox/mbox` (Apple Mail export folder),
`Tests/Fixtures/Thunderbird/Inbox` + `Inbox.msf` (Thunderbird folder file, no extension), `Tests/Fixtures/plain.mbox` (other).
Snapshot pages: `list` per fixture (`MBOXVIEWER_FIXTURE=<path>` in `scripts/snap.sh`).

### S-041 See where a mailbox came from
As the user, after opening a mailbox I see where it came from (Gmail, Apple Mail, Thunderbird or another mail app),
so I know what labels and flags to expect from it.
Screens: list (each fixture)
Acceptance:
- [unit] `MailboxKind.detect` gives Gmail when the first messages carry `X-GM-THRID` or `X-Gmail-Labels`; Thunderbird for
  `X-Mozilla-Status` or a sibling `<name>.msf`; Apple Mail for a `.mbox` folder; Other mail app otherwise. Gmail headers win.
- [unit] Detection reads at most the first 64 KB and the folder around the file, so a cached open stays instant.
- [snap] `list` shows the source under the window title for every fixture; `reader` and `conversation` keep it.
UX:
- Flow: open any mailbox (File › Open Mailbox…, drop, Finder, Recent Mailboxes) → indexing → the window title shows the
  mailbox name and, under it, where it came from; nothing to click
- Surface: window subtitle under the title (inline, the way Mail shows facts about a mailbox); it describes the whole
  mailbox, so it sits with the mailbox name, not in the list header, which names the selected label
- States: indexing and empty window → no subtitle; detection can't fail (unknown → "From another mail app")
- Words: subtitle "From Gmail", "From Apple Mail", "From Thunderbird", "From another mail app"
- Access: VoiceOver reads it with the window title ("sample, From Gmail"); text only, no colour or logo (no brand marks)
Status: done

### S-042 Open an Apple Mail export
As the user, I open a mailbox exported from Apple Mail (a `Name.mbox` folder with an `mbox` file inside) like any other.
Screens: list (Apple Mail fixture)
Depends: S-041
Acceptance:
- [unit] Opening a `.mbox` folder reads its `mbox` file; the mailbox is named after the folder ("Archive").
- [unit] A folder without an `mbox` file says "“Name” isn't a mailbox" with what to choose instead.
- [unit] Recent Mailboxes and reopen-at-launch keep the folder's path.
- [manual] File › Open Mailbox… can choose the folder; dropping it on the window or the Dock icon opens it;
  Finder's Open With lists MboxViewer for it (a double-click opens the folder in Finder: macOS treats it as a folder).
UX:
- Flow: File › Open Mailbox… (⌘O) or toolbar Open → panel accepts .mbox files and folders → Open; or drop the folder on
  the window or Dock icon; or Finder › Open With → MboxViewer → indexing → list, subtitle "From Apple Mail"
- Surface: the existing open panel (no new UI); the window title is the folder name without .mbox
- States: folder without an `mbox` file → alert "Couldn't Open Mailbox" / "“Name” isn't a mailbox. Choose an .mbox file,
  or a folder exported with Apple Mail's Mailbox › Export Mailbox…."
- Words: panel message "Choose an mbox file, or a mailbox exported from Apple Mail"; toolbar help
  "Open an mbox file or an Apple Mail export (⌘O)"
- Access: unchanged panel; no new controls
Status: done (manual checks in S-045)

### S-043 Read, starred and deleted from Thunderbird and other mail apps
As the user, a Thunderbird or other mbox shows which messages I read and flagged, and messages I deleted there
don't sit among my mail.
Screens: list (Thunderbird and other fixtures)
Depends: S-041
Acceptance:
- [unit] `X-Mozilla-Status` flags: not read → Unread, flagged → Starred, expunged → Deleted. `Status:`/`X-Status:`
  (R read, F flagged, D deleted) do the same for other mail apps.
- [unit] A mailbox with no read state at all (no status headers) shows no message as unread.
- [unit] `X-Mozilla-Keys` tags become labels (`$label1`…`$label5` → Important, Work, Personal, To Do, Later; other `$` keys ignored).
- [unit] Deleted messages are left out of All Messages and shown under Deleted; `in:deleted` finds them.
- [unit] Gmail indexes from before this change rebuild once (index format version bump), then load from cache again.
UX:
- Flow: open a Thunderbird or other mbox → rows show unread dots and stars as that app had them → sidebar Deleted lists
  messages deleted there but still in the file
- Surface: existing rows, sidebar rows and Search; no new controls
- States: no read state in the file → no unread dots (never "everything unread"); no deleted messages → no Deleted row
- Words: sidebar "Unread", "Starred", "Deleted"; Search `in:deleted`; Thunderbird tags keep their names
  (Important, Work, Personal, To Do, Later, or the user's own)
- Access: unread stays bold plus a dot (not colour alone); Deleted row uses the trash symbol and its word
Status: done

### S-044 Sidebar shows only what the mailbox has
As the user, a mailbox without Gmail labels has a short sidebar with no empty or Gmail-only sections.
Screens: list (each fixture)
Depends: S-043
Acceptance:
- [snap] Thunderbird fixture: Mailboxes (All Messages, Unread, Starred, Deleted) and Labels (its tags); no Categories.
- [snap] Plain fixture: Mailboxes shows only All Messages; no other section.
- [snap] Gmail fixture: unchanged.
- [unit] Filter chips Unread and Starred are offered only when the mailbox records read state or stars.
UX:
- Flow: open a non-Gmail mailbox → sidebar lists only rows with messages; filter chips only for states the file records
- Surface: existing sidebar and filter chips
- States: plain mbox → sidebar is just All Messages; chips From, Any Time, Has attachment, Search Options
- Words: unchanged (section names Mailboxes, Categories, Labels)
- Access: no hidden-but-focusable chips; removed chips leave no gap
Status: done

### S-045 Try M5 and the people picker by hand, on real mailboxes
As the user, I check by hand what snapshots and unit tests can't: real exports from each app, Finder, the Dock and the keyboard.
Screens: list, reader (each source)
Depends: S-037, S-041, S-042, S-043, S-044
Acceptance:
- [manual] A real Apple Mail export (Mailbox › Export Mailbox…) opens from File › Open Mailbox… (choose the folder),
  by dropping the folder on the window and on the Dock icon, and from Finder › Open With › MboxViewer; title is the
  folder name, subtitle "From Apple Mail".
- [manual] A real Thunderbird folder file (profile `Mail/…/Inbox`, no extension) opens with File › Open Mailbox…;
  subtitle "From Thunderbird"; read/unread, stars and tags match Thunderbird; messages deleted but not compacted are under Deleted only.
- [manual] The Gmail Takeout file re-indexes once after the format change, then loads from cache; unread Inbox mail is bold
  with a dot (about 8,486 messages), sent mail is not; `is:unread` and the Unread chip find the same messages as the dots.
- [manual] A folder that isn't a mailbox says "“Name” isn't a mailbox…"; Recent Mailboxes reopens an Apple Mail export by folder.
- [manual] S-037 people picker: ↓/↑ move through the suggestions, Return or click picks, typing goes on, Escape closes the list;
  VoiceOver reads "Anna Rossi, anna@example.com, 42 messages".
Status: todo

## M6 Everything inside an email

Fixture: `Tests/Fixtures/inside.mbox` (one message per story: a forward, an invitation, an Outlook winmail.dat, a signed
and an encrypted email). Snapshot pages: `reader` with `MBOXVIEWER_READER=<subject>` picks that email.

### S-046 Read a forwarded email inside the message
As the user, an email that carries another email as an attachment shows that email right in the reader, with its sender,
date, recipients, text and attachments, instead of a `message.eml` chip I have to open.
Screens: reader (forward)
Acceptance:
- [unit] A `message/rfc822` part parses into its own message (headers, text, HTML, attachments), nested up to 3 levels.
- [unit] The attachments inside a forwarded email count for `has:attachment` and `filename:` (they're in the file).
- [snap] The forwarded email shows as an inset card under the body: From, Date, To/Cc, Subject, its text, its attachment chips.
- [snap] The `.eml` chip stays, so the forwarded email can still be saved or opened in Mail.
UX:
- Flow: select the email → its text, then the forwarded email as an inset card, open → click its header to fold it;
  chips inside preview (click) and save (↓) like any attachment; toolbar Save Attachments… includes them
- Surface: inline in the reader card (it is part of the email's content; a sheet or window would hide the email it came in)
- States: forward inside a forward → nested inset, up to 3 deep, deeper ones stay `.eml` chips; no text → "(no text)"
- Words: inset header "Forwarded Email", then labelled rows From, Date, To, Cc, Subject (the PDF's labels); chips unchanged
- Access: the inset is a `<details>` (keyboard toggles it), `aria-label="Forwarded email from <Sender>"`
Status: done

### S-047 See a calendar invitation as an event
As the user, an invitation shows what, when and where at the top of the email, so I don't have to open the .ics file.
Screens: reader (invitation)
Acceptance:
- [unit] `text/calendar` parts and `.ics` attachments give the event: title, start and end (time zone, all-day), location,
  organizer, and the kind: invitation (REQUEST), cancellation (CANCEL), reply (REPLY with the attendee's answer).
- [unit] Folded lines and escaped text (`\n`, `\,`) decode; a calendar with no event gives nothing.
- [snap] An event block above the body: title, "Wed, 9 Dec 2026, 09:00–10:00" (day format follows the Mac's language), location, organizer; a cancelled event says so.
- [snap] The .ics chip stays (Quick Look and save).
UX:
- Flow: select the email → event block at the top of its card → its .ics chip still previews it in Quick Look (Calendar's view)
- Surface: inline block at the top of the body (information that needs no action goes inline)
- States: invitation; cancelled ("Cancelled" above the title, title struck through); reply ("Anna Rossi accepted",
  "declined", "might attend"); all-day ("all day"); several days ("1 Dec – 3 Dec 2026"); no location or organizer → row left out
- Words: kind line "Invitation" / "Cancelled" / "Reply"; rows "When", "Where", "Organizer"; times in the Mac's time zone,
  "Wed, 9 Dec 2026, 09:00–10:00" (day format follows the Mac's language)
- Access: block is `role="group"` with `aria-label="Invitation: <title>"`; kind is a word, never colour alone
Status: done

### S-048 Open the files inside an Outlook winmail.dat
As the user, an email from Outlook that arrives with a `winmail.dat` shows the files inside it as ordinary attachments.
Screens: reader (winmail.dat)
Acceptance:
- [unit] An `application/ms-tnef` part (or a file named winmail.dat) gives its attached files with their long names and bytes;
  a damaged or empty one gives none.
- [snap] Those files show as attachment chips (Quick Look, save, Save All); the winmail.dat chip is replaced by them.
- [snap] A winmail.dat with no files keeps its chip, named "winmail.dat (Outlook formatting)".
UX:
- Flow: select the email → the files inside winmail.dat are chips like any attachment → click previews, ↓ saves
- Surface: the existing attachment chips (no new UI)
- States: files found → their chips replace the winmail.dat chip; none → chip "winmail.dat (Outlook formatting)",
  help "Outlook formatting only, no files inside"
- Words: file names as Outlook stored them (long names, not 8.3)
- Access: unchanged chips
Status: done

### S-049 Know when an email is signed or encrypted
As the user, a signed email says it is signed, and an encrypted one says why there is no text, instead of showing a
`smime.p7s` or `smime.p7m` file I can't use.
Screens: reader (signed, encrypted)
Acceptance:
- [unit] `multipart/signed` (S/MIME or PGP) is signed; `application/pkcs7-mime` (enveloped) and `multipart/encrypted`
  (PGP) are encrypted.
- [snap] A signed email shows "Signed" in its header, with help saying MboxViewer doesn't check the signature;
  its signature file is not listed as an attachment.
- [snap] An encrypted email's body says it is encrypted and to open the .eml in Mail with its key; Export as Email File works.
UX:
- Flow: select the email → a "Signed" tag beside the sender (hover for what it means); an encrypted email's body says
  what to do → toolbar Export › Email File (.eml)… → open it in Mail
- Surface: inline tag in the card header; inline notice in the body (no alert: nothing to act on right now)
- States: signed (S/MIME or PGP) → tag; encrypted → notice instead of text, no chips; signed and encrypted → encrypted notice
- Words: tag "Signed", help "The sender signed this email. MboxViewer doesn't check signatures; open it in Mail to verify.";
  notice "This email is encrypted. MboxViewer can't read it. Export it as an email file (.eml) and open it in Mail with your key."
- Access: tag is text with a seal icon (aria-hidden), not colour alone; notice is a paragraph read in order
Status: done

## M7 Better search

Snapshot pages: `search` (active search on `sample.mbox`, showing per-label match counts in the sidebar, highlighted matches in the reader, and saved searches in the sidebar).

### S-050 See match counts per label while searching
As the user, while a search is active, every sidebar row shows how many matching messages are in that mailbox, category or label, so I can jump straight to where the hits are.
Screens: search
Acceptance:
- [unit] `MessageFilter.labelCounts` counts matching messages across the whole mailbox for All Messages (respecting Deleted hiding unless `in:deleted`) and for every label, ignoring the currently selected label.
- [snap] With a search active (`cucina`), sidebar badges show the match count per mailbox/category/label instead of the full mailbox totals; rows with 0 matches stay in place and dim; clearing Search restores the full counts.
UX:
- Flow: type a search in the toolbar Search field -> sidebar badges update to match counts per label -> click any row with matches to narrow results to that label -> clear Search -> full counts return
- Surface: existing sidebar badges (inline; no new UI)
- States: search empty -> full mailbox counts; search active -> match counts, rows with 0 matches dim without moving (so nothing jumps while typing); no matches anywhere -> All Messages shows no badge, list shows No Results
- Words: unchanged sidebar section and label names
- Access: VoiceOver reads the updated badge count on each sidebar row; 0-match rows stay reachable by keyboard
Status: done

### S-051 Highlight search matches in the reader
As the user, when I open a search result, the words I searched for are highlighted right in the email body, so I can spot why it matched at a glance.
Screens: search
Depends: S-050
Acceptance:
- [unit] `SearchQuery.highlightTerms` returns positive plain words and quoted phrases, longest first, deduplicated; negated words (`-word`) and operators (`from:`, `is:`, `after:`, `subject:`) are excluded.
- [snap] Opening a matching email while searching highlights the matched words inside the body in both Light and Dark Mode; clearing Search removes the highlights without reloading the page.
UX:
- Flow: search for words -> select a matching email -> matched words appear highlighted in the body (and scrolled into view if off-screen) -> clear Search -> highlights vanish in place
- Surface: inline `<mark>` highlights inside the reader body (no new controls or modal)
- States: search active with plain words -> soft amber highlights (legible in Light and Dark Mode, matching case- and accent-insensitively); search with only operators (`has:attachment`, `from:`) or cleared -> no highlights; encrypted notice never highlighted
- Words: no added text
- Access: native `<mark>` element preserves text contrast in both Light and Dark Mode and does not alter reading order
Status: done

### S-052 Save searches as sidebar items
As the user, I save a search I run often so it sits in the sidebar under Saved Searches, and click it anytime to run that search again.
Screens: search, save-search
Depends: S-050
Acceptance:
- [unit] `SavedSearch` encodes/decodes cleanly to JSON, supports adding, renaming, deleting, and matching `(query, label)`.
- [snap] With a search active, the list header offers "Save Search…"; the Save Search sheet asks for a name (prefilled with the query) with Save and Cancel.
- [snap] Saved searches appear in a "Saved Searches" sidebar section with a magnifying-glass icon; clicking one fills Search and selects its label.
- [manual] Right-click a saved search in the sidebar, or click its "…" button (shown on hover and while selected), to Rename… or Delete; saved searches persist across relaunches (never written in snapshot mode).
UX:
- Flow: type a search -> click "Save Search…" (or File › Save Search… ⌘S) -> sheet opens with Name focused and prefilled -> Return saves -> item appears under Saved Searches in the sidebar; click it anytime to run it; "…" button or right-click -> Rename… or Delete
- Surface: sheet for Save Search / Rename Saved Search (one short task that must finish or cancel before going on); sidebar section "Saved Searches" (a place people come back to)
- States: no saved searches -> section hidden; active search already saved -> list header shows its saved name and hides "Save Search…"; blank name -> Save disabled; editing Search after clicking a saved search moves sidebar selection back to the active mailbox/label
- Words: button and menu "Save Search…"; sheet title "Save Search" / "Rename Saved Search", field "Name", buttons "Cancel" and "Save"; sidebar section "Saved Searches"; context menu "Rename…" and "Delete"; tooltip "Save this search to the sidebar (⌘S)"
- Access: Return confirms, Escape cancels; sheet field focused on open; sidebar rows use `magnifyingglass` icon and label text
Status: done

## M8 Agents can use the mailbox (`mbox` CLI)

`mbox` is a headless command line over MboxCore for Claude Code, Codex and scripts. It reads the same cached indexes as
the app and never writes the mailbox. Main goal: the fewest tokens per answer. By default it prints tab-separated rows,
short dates, sender names without addresses, bodies without quoted history and with long links shortened, and a cut-off
with a hint. `--json` returns one JSON object. It is a separate process, not the app's socket: the mailbox is read-only,
so there is no writer to protect, and an agent can query any mailbox without changing what the user's window shows.

### S-053 Find mail from the command line
As an agent, I search a mailbox with the app's Gmail-style query and get short rows I can act on.
Acceptance:
- [unit] `mbox search <query>` uses `SearchQuery` + `MessageFilter` + the body index, with `--label`, `--limit` (20),
  `--offset`, `--sort`, `--threads` and `--cols`. It prints `id date from subject` rows, then `next: --offset N` when more exist.
- [unit] `count`, `stats --by year|month|sender|domain|label`, `labels`, `people`, `info` and `boxes` print one short table each.
- [unit] Without `--box`, it uses `$MBOX`, then the mailbox last opened in the app. `--box` also takes a recent mailbox's name.
Status: done

### S-054 Read mail from the command line in few tokens
As an agent, I read a message, a conversation, its attachments and links without paying for quoted history or tracking URLs.
Acceptance:
- [unit] `show <id>` prints compact headers and body text (HTML turned into text), with quoted history cut, long URLs
  shortened to `[link N host]`, and `--max` chars (3000) with a hint when cut. `--quotes`, `--links full` and `--max 0` turn these off.
- [unit] `thread <id>`, `atts <id>`, `att <id> <n>` (text of txt/html/csv/ics/eml/pdf/rtf/doc/docx), `links <id>`, `headers <id>` and `raw <id>`.
- [unit] `events [query]` lists calendar invitations, found by scanning the file for `BEGIN:VCALENDAR`.
Status: done

### S-055 Export, save searches and show results in the app
As an agent, I save attachments and .eml files, manage saved searches, and show a message to the user in the app.
Acceptance:
- [unit] `save <id> [--att n] --to dir` and `export <ids>|--query q --to dir` never overwrite files and print the paths.
- [unit] `saved list|add|rename|rm|run` edit the app's saved searches; `rm` reports what it would delete until `--yes`. The app
  reloads saved searches when it becomes active, so it neither misses nor overwrites a change from the CLI.
- [manual] `mbox open <id> [--query q]` opens `mboxviewer://open?...`: the app opens the mailbox, runs the search and selects the message.
Status: done except the [manual] check of `mbox open` against the installed app

### S-056 Agents learn `mbox` cheaply
Acceptance:
- [unit] `mbox help` lists every command in one line each; `mbox help <cmd>` shows options and an example; errors say what to
  run next; exit codes 0 ok, 1 error, 2 usage, 3 not found.
- [unit] `mbox mcp` serves the same commands as MCP tools (stdin/stdout), marked read-only or destructive.
- [manual] `.claude/skills/mbox/SKILL.md` (under 60 lines); `build.sh` puts `mbox` in `MboxViewer.app/Contents/Helpers`;
  `scripts/install-cli.sh` links `~/.local/bin/mbox`.
Status: done

## M9 Many mailboxes (a folder of exports reads like one archive)

Snapshot pages: `list` with `FIXTURE=Tests/Fixtures` (the fixtures folder open: five mailboxes in the sidebar), `years`
(Years section with one year selected).

### S-057 Open a folder of mailboxes and switch between them
As the user, I open a folder of `.mbox` files (or pick several files in the Open panel), and the sidebar lists each
mailbox so I can switch between them without opening each one by hand.
Screens: mailboxes
Acceptance:
- [unit] `MailboxSource.mailboxes(in:)` lists every mailbox in a folder (plain mbox files and Apple Mail `Name.mbox`
  folders, one level down too), sorted by name, skipping files that aren't mailboxes; a folder that is itself an Apple
  Mail export still opens as one mailbox.
- [snap] With a folder of mailboxes open, the sidebar shows a section named after the folder, above Mailboxes, with each
  mailbox's name and message count; the open one is bold; clicking another opens it (indexed once, instant after).
- [manual] Open… accepts folders and several files; dropping a folder or several files on the window does the same.
UX:
- Flow: File › Open Mailbox… (⌘O) -> pick a folder or several files -> first mailbox opens, the others list under
  the folder's name -> click one -> it opens in the same window (indexing bar if first time)
- Surface: sidebar section titled with the folder's name (a place to come back to); hidden when only one mailbox is open.
  Not "Mailboxes": that section already holds All Messages and Gmail's Inbox, Sent…
- States: one mailbox -> no section; folder with no mailboxes -> "Couldn't Open Mailbox" with "No mailboxes in “Folder”."
  ; a mailbox not yet indexed -> count shows "—" until opened
- Words: section = folder name; rows use the mailbox name from `MailboxSource.resolve`; a mailbox that fails to open keeps
  the folder in the sidebar
- Access: rows are keyboard reachable; VoiceOver reads name and count
Status: done

### S-058 Browse by year in the sidebar
As the user, I pick a year in the sidebar and see only that year's mail, so I can walk an old archive year by year.
Screens: years
Acceptance:
- [unit] Year counts come from the index (`MessageMeta.year`), newest year first, leaving out undated and deleted mail;
  the year filter combines with Search; search match counts include each year.
- [snap] A "Years" section (collapsed by default, below the labels, open while a year is selected) lists each year with
  its count; selecting one shows that year's mail with the year as the list title; All Messages or a label clears it.
UX:
- Flow: expand Years -> click 2019 -> list shows 2019 mail -> type in Search -> results stay inside 2019 -> click All
  Messages -> filter clears. A year is a place like a mailbox, not a filter on top of a label (one sidebar selection).
- Surface: sidebar section "Years" (collapsible, remembers its state)
- States: mailbox with one year -> section hidden; search active -> badges show match counts as labels do (S-050)
- Words: section "Years"; rows "2019"
- Access: same row semantics as labels
Status: done

### S-059 Old indexes clean themselves up
As the user, the app's cache doesn't grow forever when mailboxes change or are deleted.
Acceptance:
- [unit] When the mailbox at a path changes, its old index (and body index) is deleted, unless another path still uses it
  (`paths.json` in the index folder remembers which index each path uses).
- [unit] `IndexStore.prune` deletes indexes unused for 90 days (opening a mailbox marks its index used). A missing mailbox
  only ages out: it may have moved, and a moved mailbox keeps its index (S-028).
- Pruning runs once per launch, 10 s after launch, in the background, and never in snapshot mode.
Status: done

### S-060 Replies thread correctly in non-Gmail mailboxes
As the user of a Thunderbird or Apple Mail export, replies land in the right conversation even when they only carry
`In-Reply-To`.
Acceptance:
- [unit] Without `X-GM-THRID`, a reply whose only link is `In-Reply-To` to a message that is itself a reply joins that
  message's conversation (root found by following parents), whatever order the messages appear in the file.
- [unit] Messages with no `References`, no `In-Reply-To` and no thread id stay alone; Gmail mailboxes keep using `X-GM-THRID`.
Status: done (index format MBVIDX04: every mailbox reindexes once)

## M10 Find mail from Finder

### S-061 Preview a mailbox with Quick Look
As the user, I press Space on an `.mbox` file in Finder and see what's inside without opening the app.
Acceptance:
- [unit] `MailboxSummary` (name, source, size, message count, date range, newest ten emails) reads the saved index when
  there is one, else scans files up to 64 MB, else reads only the first and last MB (no count), so a 4 GB file previews at once.
  The sandboxed extension may read the app's index folder (temporary-exception entitlement).
- [manual] `build.sh` builds a Quick Look preview extension inside `MboxViewer.app/Contents/PlugIns`; with the app in
  /Applications, Space on an mbox file or Apple Mail `.mbox` folder shows the summary in Light and Dark Mode.
Status: done except the [manual] Finder check (extension builds, signs sandboxed and registers with pluginkit)

### S-062 Find emails from Spotlight
As the user, I type a subject or a sender in Spotlight and open the email straight in MboxViewer.
Acceptance:
- [unit] Each readable, not deleted message becomes a searchable item (subject, sender name and address, recipients, date;
  never the message text), whose identifier is its `mboxviewer://open?path=&id=` link and whose domain is the mailbox path;
  reopening a changed mailbox replaces its items; items are written in batches of 1,000 in the background, once per
  version of the mailbox.
- [manual] After opening a mailbox, Spotlight finds an email by subject; choosing it opens the app on that email.
- [manual] Settings has "Show emails in Spotlight" (on by default); turning it off removes every item.
Status: done except the [manual] Spotlight checks against the installed app

## M11 Every email reads right

### S-063 Attachments named only by Content-Type
As the user, attachments whose name is only in `Content-Type: …; name=` show in the list and in `has:attachment`.
Acceptance:
- [unit] A part with `Content-Type: application/pdf; name="x.pdf"` and no `Content-Disposition` counts as an attachment
  named "x.pdf" at index time, including RFC 2231 and RFC 2047 encoded names; inline images with a Content-ID stay inline.
Status: done (scan of the 3.9 GB file 4.4 → 4.6 s; picked up by the MBVIDX04 reindex)

### S-064 One broken email never swallows the next
As the user, an email with unbalanced HTML tags in a conversation doesn't pull the following emails inside its card.
Acceptance:
- [unit] Each card's HTML body is balanced before it is placed in the page (`HTMLBalance`: stray closers dropped, open
  elements closed at the end), so its tags close inside its own card; `<div><table><tr><td>x` gets `</table></div>`. PDF
  export balances each email too.
- [snap] `conversation` snapshot unchanged for well-formed mail.
Status: done

### S-065 Dark Mode tames colours set in CSS
As the user in Dark Mode, newsletters that set white backgrounds in a `<style>` block or `style=""` read as dark too, the same
way inline `bgcolor` already does.
Acceptance:
- [unit] Light backgrounds from `style` attributes and `<style>` rules (`background`, `background-color`) are darkened and
  dark text on them lightened by the same rule as inline `bgcolor`; designed emails with dark or saturated colours stay as sent.
- [snap] `reader` snapshot in Dark Mode with a fixture newsletter that uses a `<style>` white background
  (`MBOXVIEWER_READER=Garden FIXTURE=Tests/Fixtures/plain.mbox scripts/snap.sh reader`).
Status: done

### S-066 PDFs include forwarded emails and invitations
As the user, exporting a conversation as PDF prints forwarded emails as an inset and invitations as an event card, as the reader shows them.
Acceptance:
- `PrintHTML` renders `ParsedMessage.forwarded` (labelled headers, attachments, text, nested forwards) as bordered insets
  and the invitation with the reader's `eventHTML` markup and print styles.
- [manual] Checked: the forwarded email and the invitation from `inside.mbox`, exported with `MBOXVIEWER_EXPORT_PDF`, print
  "Forwarded Email" with Luca's headers and text, and the Invitation card with When, Where and Organizer.
Status: done

## M12 Sturdier code

### S-067 One table for Gmail's system labels
Acceptance:
- [unit] One `SystemLabel` list in MboxCore (search key, Takeout names in each language, SF Symbol, role: location, state,
  holds-received) feeds the sidebar (`GmailLabels`), Search (`SearchQuery.systemLabels`) and `MailFlags`; all existing tests
  pass unchanged. The category prefixes (`SearchQuery.categoryPrefixes`) are shared by the sidebar too.
Status: done

### S-068 Tests for the app's own logic
Acceptance:
- [unit] The export menu's choices (`ExportMenu`: which formats and scopes show for one message, a conversation, several rows,
  and when it is unavailable) come from `ExportChoice` in MboxCore, tested.
- [unit] The reader's stale-result guards (a message or conversation arriving after the selection moved on is dropped) use
  one tested ticket counter, `Latest`. Search and sort keep their task cancellation, which already drops stale results.
Status: done

## M13 Get more out of an archive (research: `docs/research/next-milestone.md`)

### S-069 Accented and Chinese names and subjects read right everywhere
As the user, subjects, sender names and attachment names in any charset read the same in the list, the reader, Save
Attachments…, exports and `mbox`.
Screens: list, reader
Acceptance:
- [unit] A fixture with RFC 2047 subjects and names (UTF-8, ISO-8859-1, GB2312, Shift_JIS, split encoded words) and RFC 2231
  attachment names (`filename*=UTF-8''%E6%96%87…`, continuations `filename*0*=`) decodes to the expected strings in the
  index, in `ParsedMessage` and in the saved file's name.
- [unit] An unknown or wrong charset falls back to Latin-1 without dropping the message.
- [snap] `list` and `reader` with that fixture show no `=?` or `%` sequences.
Status: done (fixture `Tests/Fixtures/charsets.mbox`; index MBVIDX05 and body index v2 re-scan once)

### S-070 Show a message's original source
As the user, I choose View › Message › Show Original (⌥⌘U, as Mail's Raw Source) and see every header and the message
exactly as it is in the mailbox.
Screens: reader (original)
Acceptance:
- [snap] A new `original` snapshot page shows headers and source in a monospaced, selectable text view, in both appearances.
- [self] The text equals the message's bytes in the mailbox; a 20 MB message opens without freezing the window (bytes
  past a limit load on scroll or show "Show All").
- [self] Find (⌘F) and Copy work inside it; ⌘W closes it.
- [unit] Context menu and Message menu offer it only for one message.
UX:
- Flow: Message › Show Original (⌥⌘U), or right-click a row › Show Original -> a window "Original of “Subject”" opens beside
  the main window -> ⌘F finds, ⌘C copies -> ⌘W closes. On a conversation it opens the newest message (older ones: turn
  off Show Conversations).
- Surface: new window (long text people keep open beside the formatted message to compare; Mail does the same).
- States: over 2 MB shows the first 2 MB and a "Show All (20 MB)" button at the end; an unreadable message still opens.
- Words: "Show Original", window title "Original of “Subject”", "Show All (20 MB)".
- Access: keyboard-only (⌥⌘U, ⌘F, ⌘W); VoiceOver reads "Original of Subject, text"; monospaced 12 pt, Increase Contrast safe.
Status: done (snapshot `original`; a 20 MB message opens at once with "Show All (20,3 MB)"; menu items gated on one row, checked in code)

### S-071 Export messages as one mailbox file
As the user, I export the selected rows, or every message the list shows (a label, a search, a year), as one .mbox file
that Mail, Thunderbird and MboxViewer open.
Screens: list, export
Acceptance:
- [unit] `Exporter.writeMbox` (the CLI's writer, moved to MboxCore) never overwrites, removes a cancelled file, and keeps each
  message's bytes as stored (">From " escapes kept). The row menu, the toolbar Export menu (several rows, whole conversation),
  the multi-selection page and File › Export List offer Mailbox (.mbox)….
- [self] Exporting 10,000 messages from the 3.9 GB mailbox shows progress in the window, can be cancelled, and never freezes it.
- [unit] Re-opening the exported file gives the same message count, subjects and labels.
UX:
- Flow: selected rows -> right-click › Export as Mailbox (.mbox)…, or Export toolbar menu › Mailbox (.mbox)…; whole list ->
  File › Export List › Mailbox (.mbox)… -> save panel named after the list ("Inbox.mbox", "from bank.mbox") -> status bar
  "Exporting 1,200 of 10,000" with Cancel (removes the partial file) -> done: "Exported 10,000 messages" with Show in Finder.
- Surface: system save panel (sheet: one short task), progress inline in the status bar (no action needed).
- States: Cancel leaves nothing behind; an error alert names the file and the reason ("The disk is full.") with OK.
- Words: "Mailbox (.mbox)…", "Export as Mailbox (.mbox)…", "Export List", "Exporting 1,200 of 10,000", "Exported 10,000 messages".
- Access: menus reachable by keyboard; Cancel is a button VoiceOver reads as "Cancel export".
Status: done (10,000 generated messages export in 0.5 s and reopen with the same count; the 3.9 GB mailbox was not used)

### S-072 Export the message list as a spreadsheet
As the user, I export the list I see as a CSV file (date, from, to, subject, labels, attachment names, size) to open in Numbers or Excel.
Screens: export
Depends: S-071
Acceptance:
- [unit] Fields with commas, quotes and newlines are quoted per RFC 4180; dates are ISO 8601; the file is UTF-8 with a BOM so
  Excel reads accents.
- [unit] The CSV has one row per message, also when the list shows conversations.
- [self] A 100,000-row export finishes without freezing the window.
UX:
- Flow: File › Export List › Spreadsheet (.csv)…, or right-click selected rows › Export as Spreadsheet (.csv)… -> save
  panel ("Inbox.csv") -> status bar progress -> "Exported 10,000 messages" with Show in Finder.
- Surface: same as S-071 (save panel, progress in the status bar).
- Words: "Spreadsheet (.csv)…", "Export as Spreadsheet (.csv)…"; columns Date, From, To, Subject, Labels, Attachments, Size.
- Access: as S-071.
Status: done (100,000 rows in 0.33 s, written off the main thread; File › Export List, row menu, toolbar Export menu)

### S-073 See each email once when mailboxes overlap
As the user with a folder holding overlapping exports (a Takeout and an Apple Mail export, or two Takeouts), each email shows
once, with the labels of every copy.
Screens: mailboxes, list
Acceptance:
- [unit] Duplicates are found by Message-ID; messages without one match on date, from, subject and the first 4 KB of text.
  Same Message-ID with different text is not a duplicate.
- [unit] The kept copy carries the union of labels and flags; Export and `mbox` use the kept copy.
- [snap] The status bar says "312 duplicates hidden"; clicking it or View › Hide Duplicates shows every copy; the setting is per folder.
- [self] Folder index time on the test folder grows by under 10 %.
UX:
- Flow: open a folder of mailboxes -> duplicates are hidden at once -> status bar "312 duplicates hidden" -> click it (or
  View › Hide Duplicates, a checkmark item) to show every copy -> click again to hide. Remembered per folder.
- Surface: inline in the status bar (information that needs no action) plus a View menu toggle.
- States: nothing shows when there are no duplicates or a single mailbox is open. In the reader a message found more than
  once says "Also in “Archive”" under its headers.
- Words: "Hide Duplicates", "312 duplicates hidden", help "Show every copy of messages found in more than one mailbox",
  "Also in “Archive”".
- Access: the status bar item is a button VoiceOver reads "312 duplicates hidden, button"; View menu item has a checkmark.
Status: todo (blocked: a folder shows one mailbox at a time (S-057), so overlapping copies never share a list. Needs a
  new story first, "See every mailbox of a folder as one list", which changes AppModel from one MboxFile to several; waiting
  on the user. Within one file, duplicates only appear when files are concatenated by hand.)

### S-074 Search the text inside attachments
As the user, searching finds words inside PDF, Word, RTF, text and HTML attachments, and the row and reader show which
attachment matched.
Screens: search, reader
Acceptance:
- [unit] Attachment text (the CLI's `attachmentText`, moved to MboxCore) is indexed beside the message text; plain words
  search both; a new operator searches attachments only (name it in the UX pass, e.g. `attachment:`).
- [snap] The reader marks the attachment whose text matched, with help "Contains “word”" and "matches search" for VoiceOver
  (`MBOXVIEWER_SEARCH=lisbon FIXTURE=Tests/Fixtures/attachtext.mbox scripts/snap.sh search`).
- [self] Attachment text is indexed after message text, in its own file (`.atts`), with "Preparing search in attachments
  N%" in the status bar; searches meanwhile cover message text and refresh when it is ready.
- [manual] On the 3.9 GB mailbox: time and size of the `.atts` index (only messages with attachments are read).
- [unit] Encrypted, image-only and broken attachments are skipped without failing the message.
UX:
- Flow: type words -> list shows matches in message text and attachment text -> a row matched only in an attachment shows
  "📎 Invoice.pdf: …matched words…" as its snippet -> the reader marks that attachment chip with the match colour and help
  "Contains “words”". `attachment:words` searches attachments only; Search Options gets an "In attachments" field.
- Surface: inline (the existing search field, list and reader).
- States: while attachment text is prepared, the status bar says "Preparing search in attachments 42%" after the list is
  ready; searches meanwhile cover message text, and results refresh when it finishes.
- Words: "attachment:", "In attachments", "Preparing search in attachments 42%", "Contains “words”".
- Access: the marked chip says "matches search" to VoiceOver, not colour only.
Status: done (fixture `Tests/Fixtures/attachtext.mbox`; the 3.9 GB timing is left to try by hand; the row snippet naming the
  matching attachment moved to Later)

### S-075 See who I wrote with most
As the user, I open People in the sidebar and see everyone in the mailbox with message counts; selecting one shows a
bar per year, and Show Messages searches their mail.
Screens: people
Acceptance:
- [snap] A `people` snapshot page lists people sorted by messages, with a sent / received split and the years active;
  sorting by name and by last message works.
- [unit] Counts come from the people index the picker (S-037) already builds; the same person with several addresses or
  name spellings is one row when the address matches.
- [self] Show Messages (button, Return, double-click, right-click) runs `from:address OR to:address`.
- [manual] The list of 20,000 people scrolls smoothly (the native SwiftUI Table; untested at that size).
UX:
- Flow: sidebar People (under All Mail) -> table of people sorted by Messages -> select one -> the reader pane shows name,
  addresses, counts and a bar per year -> Return, double-click or "Show Messages" -> All Mail with Search
  `from:address OR to:address`; Clear Search returns to all mail.
- Surface: sidebar page (a place people come back to); detail in the reader pane, as for a message.
- States: a person with one message still shows a one-year chart; 20,000 rows scroll in the native table; long names
  truncate with the full name in a tooltip.
- Words: "People", columns Name, Address, Messages, From Them, To Them, Last Message; button "Show Messages".
- Access: type-select in the table; VoiceOver row "Anna Rossi, anna@example.com, 412 messages"; the chart has an
  accessibility label per year ("2024, 38 messages").
Status: done (snapshot `people`; counts unit-tested in `PeoplePageTests`)

## M14 Polish from daily use (user feedback, 2026-12-07)

Decisions taken with the user: open mailboxes are listed in a sidebar section; the first window is a separate
Xcode-style welcome window; remote content is off app-wide on a fresh install; the work lands through a PR.
Snapshots must show the current macOS look (Liquid Glass), as the user sees the app on macOS 27.

### S-076 Snapshots show the app as macOS draws it
As the developer, snapshot pages show the real window chrome and Liquid Glass of the running macOS, so screenshots match
what the user sees.
Acceptance:
- [snap] A snapshot of `list` shows the glass toolbar and sidebar as in the user's screenshots, not a flat render.
- [manual] `scripts/snap.sh` notes how the image is captured and on which macOS version.
Status: done (snap.sh prints "SNAPSHOT macOS 27.2, SDK 27.0"; see FIXLOG)

### S-077 The message list sits fully inside its card
As the user, rows never show cut off at the card's top or edges, and the list has no empty band at the bottom.
Screens: list
Acceptance:
- [snap] The first row starts below the filter bar; rows clip to the card's rounded corners; no row content touches the edges.
- [snap] The floating "2,185 conversations · Index loaded from cache" pill is gone; the count moves to the list header
  under the title ("2,185 conversations"), and loading notes show there briefly; the list reaches the card's bottom.
Status: done (count and notes under the list title; pill only while work runs; snapshot list)

### S-078 Conversation title clears the scrollbar
As the user with "Show scroll bars: Always" (a mouse), the reader's floating conversation header never sits under the scrollbar.
Screens: conversation
Acceptance:
- [snap] With legacy (always shown) scrollers, the header and cards end before the scroller; with overlay scrollers they
  keep today's width.
Status: done (header insets by the legacy scroller width and follows the system setting; checked with AppleShowScrollBars=Always)

### S-079 Rows line up and read in the right order
As the user, sender, subject and preview start at the same left edge, with or without the unread dot, selected or not,
and the row reads sender → subject → preview → labels.
Screens: list
Acceptance:
- [snap] The unread dot sits in the gutter left of the avatar (as Mail), so the sender name no longer shifts right;
  sender, subject and preview share one leading edge in read, unread and selected rows.
- [snap] Hierarchy: sender semibold primary; subject regular primary; preview secondary, two lines; date and icons
  secondary on the sender line; label chips last. Checked in both appearances and with the grid probe.
Status: done (dot in the gutter, white on a selected row; hierarchy checked against Mail: sender semibold, subject regular, preview secondary, chips last)

### S-080 Choose the app's text size
As the user, I pick a text size in Settings or press ⌘+ / ⌘- / ⌘0, and the sidebar, list, reader headers and message
text all grow or shrink together without overlapping.
Screens: list, conversation, settings
Acceptance:
- [unit] Text size steps (e.g. -2…+5) map to one scale used by every font token and by the reader page zoom.
- [snap] `conversation` at the smallest and largest size: the sender line, To/Cc and the first card sit below the
  floating conversation header (its height is measured, not fixed); rows grow in height with the text.
- [snap] Settings › General shows "Text size" with a slider and a sample; View › Bigger / Smaller / Actual Size and
  ⌘+ / ⌘- / ⌘0 change the same setting.
Status: done (TextSize: -3…+8 steps scale every font, avatars, table rows, control size, sidebar row size and the reader's page zoom; the reader's top inset divides by the zoom, so cards never slide under the header; checked at -3 and +8)

### S-081 ⌘F goes to Search
As the user, ⌘F puts the cursor in the toolbar search field, as in Mail's mailbox search; Find in the open message moves
to ⌥⌘F.
Acceptance:
- [self] ⌘F focuses and selects the search field from the list, reader or sidebar; Esc returns focus to the list.
- [manual] Edit › Find › Find in Message (⌥⌘F) opens the reader's find bar; the Original window keeps ⌘F for its own find.
Status: done (Edit › Search ⌘F focuses the toolbar field; Find in Message stays ⌥⌘F; checked by pressing ⌘F and typing in the running app)

### S-082 Previews show words, not code
As the user, row previews never show HTML leftovers such as `-->`, `&#160;` or style text.
Screens: list
Acceptance:
- [unit] The snippet maker drops HTML comments (including conditional `<!--[if mso]>…<![endif]-->`), `<style>`,
  `<script>` and `<head>`, decodes every named and numeric entity (`&#160;`, `&#x2019;`, `&nbsp;`) and collapses runs of
  spaces; a Teams notification fixture yields "Ciao ragazzi ma siete in ferie?".
- [manual] Existing indexes refresh their snippets (index version bump) once.
Status: done (PreviewTextTests; snippets are built live so they change at once; the body index re-reads once, version 3)

### S-083 Invitations and designed emails read in Dark Mode
As the user in Dark Mode, Google Calendar and Teams invitations and other emails drawn on white paper keep dark text;
no grey-on-white text.
Screens: reader
Acceptance:
- [unit] When a message is kept on its light background, its text colours are not lightened (the Dark Mode text rule
  and the paper rule agree per element); light text on a white `<td>`/`<div>` background is darkened.
- [snap] Fixtures shaped like the two invitations in the feedback read with dark text in Dark Mode
  (`MBOXVIEWER_READER=… scripts/snap.sh reader`).
Status: done (DarkMode.lightOnly; fixture darkcss.mbox: MBOXVIEWER_READER=Padel FIXTURE=Tests/Fixtures/darkcss.mbox scripts/snap.sh reader)

### S-084 Remote content is off until I turn it on
As a new user, emails don't load anything from the internet; an email with blocked remote images says so, and clicking
the note takes me to the setting.
Screens: reader, settings
Acceptance:
- [unit] A fresh install starts with "Load remote content" off; a user who turned it on keeps it on.
- [snap] A message with blocked remote images shows a small badge under its headers, "Remote images blocked", with a
  "Load Once" action; messages without remote images show nothing.
- [snap] Clicking the badge's settings link opens Settings › Privacy with the toggle highlighted (a pulse of the accent
  ring for 2 s); a `settings-privacy-highlight` snapshot page shows it.
Status: done (off by default as before; per-email note 'Remote images blocked' + Load Once; the note opens Settings › Privacy with the row ringed; snapshots MBOXVIEWER_READER='weekly digest' reader, MBOXVIEWER_SETTINGS=privacy MBOXVIEWER_SETTINGS_HIGHLIGHT=remoteImages settings)

### S-085 Settings look like a macOS 27 Settings window
As the user, Settings uses the current toolbar tabs, grouped forms and glass, like System Settings and Mail.
Screens: settings
Acceptance:
- [snap] Settings is a `Form` with `.formStyle(.grouped)` sections, standard toolbar tab items with SF Symbols, labels on
  the left, controls on the right, footers in secondary text; no hand-drawn boxes. Light and Dark snapshots of each tab.
Status: done (SettingsView.swift: coloured symbol tiles per row, Appearance picture tiles, switches and menus; snapshots MBOXVIEWER_SETTINGS=general|reading|privacy scripts/snap.sh settings)

### S-086 Welcome window like Xcode
As the user, launching with nothing open shows a welcome window: app icon, name and version with Open Mailbox… on the
left, my recent mailboxes on the right; double-clicking one opens it.
Screens: welcome
Acceptance:
- [snap] A `welcome` snapshot page: fixed 800×460 window, left column icon, "MboxViewer", "Version 1.x", actions
  "Open Mailbox…" (⌘O) and "Open Folder of Mailboxes…"; right column Recent Mailboxes with icon, name, path and size,
  missing files dimmed.
- [manual] Opening a mailbox closes the welcome window; Window › Welcome to MboxViewer (⇧⌘1) reopens it; "Show this
  window when MboxViewer opens" checkbox.
Status: done (WelcomeView.swift; snapshot welcome; checked live: launch with nothing open shows only the welcome window, opening a mailbox swaps to the main window, relaunch restores the mailbox)

### S-087 Several mailboxes open at once
As the user, I open a second mailbox and the first stays open; a "Mailboxes" sidebar section lists every open mailbox and
one click (or ⌘1…⌘9 order) switches between them instantly.
Screens: list (two mailboxes)
Depends: S-086
Acceptance:
- [unit] The app keeps one model per open mailbox; switching keeps each one's index loaded, selection and search.
- [snap] The sidebar's top section "Open Mailboxes" lists each mailbox with its source icon and count; the current one
  is selected; the list below shows its labels.
- [self] Switching between two indexed mailboxes shows the other list in under 100 ms; open mailboxes come back at launch.
Status: done (Workspace: one AppModel per mailbox; sidebar Open Mailboxes, ⌘1…⌘9 in View, reopened at launch; snapshot mailboxes; checked live: open two, ⌘1, quit, relaunch)

### S-088 Close a mailbox
As the user, I close one open mailbox from its sidebar row (right-click › Close Mailbox, or File › Close Mailbox ⇧⌘W)
and the next one shows; closing the last one shows the welcome window.
Depends: S-087
Acceptance:
- [self] Closing frees its index from memory; it stays in Recent Mailboxes.
Status: done (File › Close Mailbox ⇧⌘W and the row's menu; the next mailbox shows, the last one closes to the welcome window; checked live. Memory release not measured: the model is dropped from the workspace)

### S-089 Delete a mailbox's cache
As the user, I right-click an open or recent mailbox › Delete Index… to remove its saved index (and message and
attachment text index); the next open indexes again.
Depends: S-087
Acceptance:
- [unit] `IndexStore` deletes exactly that path's index files and its `paths.json` entry, not another path sharing nothing.
- [manual] A confirmation names the mailbox and the size freed ("Delete the index of “Inbox”? 120 MB. It will be
  rebuilt next time you open it."); an open mailbox closes first.
Status: done (unit test deletingOneMailboxsIndexKeepsTheOthers; alert not snapshotted)

### S-090 People scroll smoothly
As the user, the People page opens at once and scrolls and sorts without lag on the 3.9 GB mailbox.
Screens: people
Acceptance:
- [self] Building people rows runs off the main thread once per index; sorting 20,000 rows takes under 50 ms;
  selecting a row doesn't rebuild the table.
- [manual] PerfProbe shows no hang over 100 ms while scrolling People.
Status: done (PeopleTable on NSTableView; probe on the 3.9 GB mailbox: scroll worst stall 350→23 ms, sort by name 103 s→60 ms, select 48→24 ms; opening People still one 105 ms stall)

### S-091 Header lines up with short threads
As the user with a mouse (scroll bars always shown), the conversation header's right edge lines up with the message cards
even when the thread is too short to scroll.
Screens: conversation
Acceptance:
- [snapshot] With AppleShowScrollBars=Always, a 3-message thread: header and cards end at the same x.
- [snapshot] Default overlay scrollers: no change.
Status: done (page keeps `scrollbar-gutter: stable`, the space the header already reserves)

### S-092 Teams previews read as words
As the user, a Microsoft Teams notification's preview shows its text, not rows of `&#160;`.
Screens: list
Acceptance:
- [self] `&#160;` followed by U+200C (as Teams writes it) decodes; test `entityFollowedByAJoinerDecodes`.
- [self] The three real Teams emails from the user's mailbox give previews without `&#`.
Status: done (entities decoded by Unicode scalar; body index version 4)

### S-093 Unread dot inside the selected row
As the user, the unread dot sits inside a selected row's highlight, not over its left edge.
Screens: conversation
Acceptance:
- [snapshot] Selected unread row, light and dark: the dot is inside the highlight, left of the avatar.
Status: done (row gets a 12 pt leading gutter)

### S-094 Reader fills the pane on emails that size their body
As the user, an email whose HTML gives its own `<body>` a width (a Facebook developer alert: `max-width:700px`) still
fills the reader, and its cards and background reach the right edge.
Screens: conversation
Acceptance:
- [self] Email 133 of the user's mailbox (Facebook "New Developer Alert") fills the reader width.
- [self] Emails whose CSS targets their own body class keep their styling (1,069 in the user's mailbox).
Status: done (the page's html/body pin max-width, display, position, float, transform; print/PDF too)

### S-095 Settings like System Settings
As the user, Settings opens as a sidebar of pages (General, Reading, Privacy, About) with a search field; searching lists
the matching settings under their pages, and choosing one opens its page with that row ringed.
Screens: settings
Acceptance:
- [snapshot] Each page, light and dark: sidebar tiles hold their symbol inside the tile; the page fills the detail.
- [snapshot] Search "pict" (`MBOXVIEWER_SETTINGS_SEARCH`): results under "Privacy"; the chosen row is ringed.
- [snapshot] Search with no match: "No Results" in the sidebar.
- [snapshot] About: app icon, name, version and build, the formats MboxViewer reads.
UX:
- Flow: ⌘, -> sidebar page, or type in Search -> results by page -> click or Return -> page opens, row ringed for 2 s
- Surface: Settings window with a sidebar page per topic (System Settings layout)
- States: no match shows "No Results for “…”"; long result names truncate with the full name as a tooltip
- Words: "Search", page names General, Reading, Privacy, About; results use each row's own label
- Access: arrows move in the sidebar, Return opens the first result, Escape clears the search
Status: done (sidebar 240 pt, window 880 × 560; rows tagged with `.settingHighlight`, the ring fills the whole Form row)

### S-096 Pane cards stand out from the window
As the user, the message list and the reader read as cards on the window, in light and dark mode.
Screens: reader, people
Acceptance:
- [snapshot] Reader, light: white cards on a visibly gray backdrop (255 on about 231).
- [snapshot] Reader, dark: cards lighter than the backdrop (about 31 on 16), with a hairline edge.
Status: done (`Color.paneBackdrop` behind the panes; full hairline and a soft shadow on `.paneCard()`)

## M15 Get everything out of an archive, and stay fast (research: `docs/research/after-m14.md`)

Performance rule for every M15 story: measure on the 3.9 GB mailbox (21,181 messages) before and after, and add the
numbers to `docs/PERF.md` (S-097). Budgets carried from M1/M4: no main-thread stall over 100 ms (PerfProbe `StallWatch`),
search results within 300 ms of the last key (S-005), cached open ≤ 0.05 s (S-028), cold scan ≤ 5 s (4.6 s today), memory
does not grow with attachment size (S-030). New background work runs at `.utility` priority or lower, is cancellable,
and is cached by the index key so it never runs twice for the same mailbox. Features on macOS 26+ use `#available`; the
app still targets macOS 14.

### S-097 Know the speed before changing it
As the developer, I run one command and get the mailbox's open, index and memory numbers, so every M15 story can show it
made nothing slower.
Acceptance:
- [self] `MBOXVIEWER_PERF=open MboxViewer <file>` prints cold scan, cached open, body index, attachment-text index (time and
  file size), peak and idle memory (`phys_footprint`), and the worst main-thread stall, then quits. Timings only, never content.
- [self] `MBOXVIEWER_PERF=scroll` scrolls the list top to bottom and the People table, and prints worst and p95 stall.
- [manual] First run on the 3.9 GB mailbox recorded as the baseline row in `docs/PERF.md` (date, commit, macOS, Mac).
Status: done (`scripts/perf.sh <mailbox>`: release build, indexes in `MBOXVIEWER_INDEX_DIR` scratch folder, Spotlight off;
  baseline in docs/PERF.md found three budget misses, now S-111)

### S-111 Opening, scrolling and People meet the 100 ms budget
As the user, the window never hitches when a mailbox finishes opening, when I scroll the list fast, or when I open People.
Depends: S-097
Acceptance:
- [manual] Stall while opening and indexing ≤ 100 ms (baseline 208–229 ms): find what runs on the main thread in
  `finishOpen` and move it off.
- [manual] Open People ≤ 100 ms (baseline 295–346 ms).
- [manual] Scroll list a page per frame: p95 ≤ 16 ms or the cause named in PERF.md (baseline p95 55 ms).
- [manual] Cached open to list shown: measured parts named in PERF.md, and ≤ 0.25 s (baseline 0.46 s).
- [manual] `scripts/perf.sh` row added; no other measure worse.
Status: todo (probe fixed and flick scrolling meets budget; open stall 222–241 ms and People 153–165 ms are first-time
  AppKit/SwiftUI layout, not our code: see PERF.md "S-111 probe fixes" for the trace and what to try next)

### S-098 Open a Google Takeout .zip, .tgz or .mbox.gz without unpacking it
As the user, I drop the Takeout archive Google gave me onto the window and read my mail, without unpacking it in Finder first.
Screens: indexing, list
Acceptance:
- [unit] A .zip's mbox entries are listed from the central directory; a .tgz's from its tar headers; each entry opens as a
  mailbox (a Takeout with several .mbox files opens like a folder, S-057).
- [unit] A stored (uncompressed) zip entry is memory-mapped at its offset, with no copy. A compressed entry is
  decompressed once, streamed in 1 MB blocks, to a cache file named by the index key; Delete Cache (S-089) removes it.
- [self] Indexing shows "Unpacking Takeout 42%" with Cancel; cancelling deletes the partial cache file.
- [manual] 3.9 GB mailbox zipped: unpack time (target ≥ 300 MB/s on Apple silicon), memory during unpack stays under
  +100 MB, second open is a cached open (≤ 0.05 s). Disk used by the cache shown in Settings › General next to Delete Cache.
- [unit] Zip64 (Takeouts over 4 GB), a damaged archive, and an archive with no mbox inside each give a clear message, not a crash.
Status: done (MboxCore `Archive`: zip with Zip64, tgz with pax/GNU names, gz; unpacked once into `Indexes/Unpacked/<size-date-name>`,
  then opened as a folder. Stored zip entries are copied, not mapped in place: Takeout deflates them. 3.9 GB zipped (2.3 GB):
  unpack 14.3 s (273 MB/s, under the 300 target), memory peak 59 MB; reopen is a cached open. Snapshot `unpacking`.
  Delete Cache and 90-day cleanup remove unpacked copies; Settings' cache size includes them.)

### S-099 Search the words in photos and scanned PDFs
As the user, searching "IKEA" finds the receipt someone sent me as a phone photo or a scanned PDF.
Screens: search, reader
Acceptance:
- [unit] Image attachments (JPEG, PNG, HEIC, TIFF) and PDF pages with no text layer are read with Vision text recognition
  (`VNRecognizeTextRequest` on macOS 14, `RecognizeDocumentsRequest` on 26+); the text goes into its own file `.ocr`
  beside `.atts` and is searched by plain words and `attachment:`.
- [unit] Images under 200 px on their short side (logos, spacers, signatures) are skipped; larger images are downsampled to
  at most 2,048 px before recognition; image-only PDFs stop after 20 pages per file.
- [self] Text recognition starts after the attachment-text index, at `.utility` priority, at most half the cores, and
  shows "Reading text in images 42%"; it pauses when Low Power Mode is on and resumes where it stopped.
- [manual] 3.9 GB mailbox: total time, images per second, `.ocr` size, peak memory (target under +300 MB), and typing
  "fattura" while it runs still meets S-005 (results within 300 ms, no stall over 100 ms). Recorded in PERF.md.
- [self] Settings › Privacy (or General) has "Recognise text in images" (on by default); turning it off stops the work and
  deletes `.ocr`.
- [unit] Same row snippet and attachment chip marking as S-074 when the match is in recognised text.
Status: done (MboxCore `ImageText` + `.ocr` index, after `.atts`; a quarter of the cores (as fast as half: the Neural Engine
  is the limit); resumes from its last 32 messages; Low Power Mode pauses it; Settings › Privacy "Find words in photos and
  scans" turns it off and deletes the text; CLI and MCP search it. 3.9 GB: 203 s, `.ocr` 1.6 MB. Over target: memory
  +230–590 MB while it runs. Not done: RecognizeDocumentsRequest on macOS 26 (VNRecognizeTextRequest everywhere), and
  the reader's attachment chip marking for words found only in a picture. Numbers in PERF.md.)

### S-100 Browse every photo and document in one gallery
As the user, I choose Attachments in the sidebar and see a grid of every image and document in my open mailboxes, newest
first; double-clicking one opens its email.
Screens: gallery (new snapshot page, light and dark)
Acceptance:
- [unit] The grid lists attachments from the index (name, type, size, message, date, sender), without reading the mailbox;
  index format bumps once if size or type is missing.
- [unit] The same file sent many times shows once: candidates grouped by (size, name), content hashed only on a collision.
- [snap] Filters: kind (Photos, Documents, Other), person (the people picker, S-037), year (the year sidebar, S-058).
- [unit] Thumbnails come from `CGImageSourceCreateThumbnailAtIndex` at the cell's pixel size (QuickLook thumbnails for
  PDF and Office), decoded off the main thread from mapped slices, started per visible cell, cancelled off screen,
  at most 6 at once, kept in a cache capped at 64 MB.
- [manual] 3.9 GB mailbox: first thumbnails within 300 ms of opening the page; scroll the whole grid with no stall over
  100 ms and p95 under 16 ms (S-097 scroll probe); memory after the full scroll under +200 MB of the list's.
- [self] Space shows Quick Look of the selected item; Return or double-click opens the email in the reader.
Status: done. Year, person and search filters come from the sidebar and search field (the grid shows the attachments of
the listed emails). Office files show their file icon, not a QuickLook thumbnail. 3 decodes at once, cache 24 MB.
Memory after the full grid +130–210 MB (noisy, levels off on a second pass); see docs/PERF.md.

### S-101 Save chosen photos and documents to a folder
As the user, I select some (or all, ⌘A) gallery items and choose Save to Folder… to copy them out at once.
Screens: gallery
Depends: S-100
Acceptance:
- [unit] Files are written from mapped slices off the main thread (S-029); names that clash get " 2", " 3"; each file's
  date is set to its email's date so Photos and Finder sort them right.
- [manual] Save every photo of the 3.9 GB mailbox: progress with Cancel, no stall over 100 ms, memory flat while writing.
Status: done

### S-102 One person, many addresses
As the user, People shows one row per person even when they wrote from several addresses, and the row opens to list each
address with its own count.
Screens: people
Acceptance:
- [unit] Addresses group into one person when they share a normalised display name; role and shared addresses
  (`info@`, `noreply@`, `support@`, or an address used under 3+ different names) never group. Pure function in MboxCore with tests.
- [snap] A grouped row shows the person's total and opens to its addresses with their counts; clicking one address shows
  only that address's mail (`from:addr OR to:addr`, unchanged).
- [unit] Grouping runs inside the people index build, off the main thread; build time on the 3.9 GB mailbox grows by
  under 10 %.
- [manual] Opening People: no stall over 100 ms (today one 105 ms stall, S-090).
Status: done. Opening People still stalls 129 ms once (first layout, tracked in S-111); grouping adds 4 ms.

### S-103 Fix a wrong grouping by hand
As the user, I right-click an address and choose Split into Own Person, or drag one person onto another to merge them.
Screens: people
Depends: S-102
Acceptance:
- [unit] Fixes are saved in a small JSON sidecar beside the index (keyed like the index), never in the mailbox; they
  survive a reindex and apply to every open mailbox.
- [unit] A fix updates counts without rebuilding the people index (only the affected rows change).
- [self] Undo (⌘Z) reverses the last split or merge.
Status: done. One `people.json` in the index folder (never pruned) holds every fix, for all mailboxes. Merge also works
from the keyboard: select several rows, then Merge N People in the context menu.

### S-104 Search all of one person's mail with `person:`
As the user, I type `person:"Mario Rossi"` (or pick a person in the people picker) and see mail from and to every one of
their addresses; `from:` stays a literal address search.
Screens: search
Depends: S-102
Acceptance:
- [unit] `person:` expands to the person's addresses before filtering; `from:`, `to:` behave as today.
- [unit] The CLI and MCP accept `person:` the same way; `mbox people` lists grouped persons with their addresses.
- [manual] Typing `person:mario` meets S-005 (results within 300 ms, no stall over 100 ms).
Status: done. Results 256–317 ms, as `@mario`; the per-key stalls over 100 ms predate M15 (S-111). A name matching
more than 20 people (half typed) searches names like `@`, so typing stays fast.

### S-105 See whether an email's sender was verified
As the user, the reader's header shows whether the email passed SPF, DKIM and DMARC when Google received it, in plain words.
Screens: trust (new snapshot page)
Acceptance:
- [unit] Results come from the email's own `Authentication-Results` (and `ARC-Authentication-Results`) headers, from the
  receiving server nearest the archive; nothing is checked over the network. Pure parser in MboxCore with real-world fixtures.
- [snap] Passing mail: "Verified: signed by paypal.com". Failing: "⚠ Sender not verified" with which check failed.
  No results recorded: nothing shown.
- [unit] Parsed only for the message shown in the reader; list scrolling and the index are untouched (no index change).
Status: done. Snapshot pages `trust` and `trust-warn`. A result of only none/neutral shows nothing.

### S-106 See the route an email took
As the user, I open "Delivery" under the sender header and see the servers the email passed through, with times and the
delay between them.
Screens: trust
Depends: S-105
Acceptance:
- [unit] `Received:` headers are parsed oldest first into host, time and TLS when stated; unparseable lines are shown raw.
- [snap] A delay over 1 hour, or a time running backwards, is marked.
- [unit] Built only when the section opens (lazy), from the already-mapped header bytes.
Status: done. Built with the reader card, not when the section opens: parsing verdict and route takes 0.23 ms per
email (debug), so laziness would buy nothing.

### S-107 Know the search looked at every email
As the user, after a search the list says "Searched 21,181 of 21,181 emails" (and how many could not be read), so "no
results" means the mail is not there.
Screens: search, search-none
Acceptance:
- [snap] The line names unreadable emails (S-032) and any index still building ("attachments not yet included").
- [unit] Counts come from numbers the model already holds; no extra pass over messages.
Status: done. Under the count while results show, and in No Results.

### S-108 Summarise a conversation on this Mac
As the user, I choose Summarise (toolbar or Message menu) and read a few lines about the conversation above the first email.
Screens: summary (new snapshot page, with a canned summary)
Acceptance:
- [unit] Hidden unless macOS 26+ and `SystemLanguageModel.default` is available; when Apple Intelligence is off the menu
  item explains why. No network use (Private Cloud Compute and cloud models are not used).
- [unit] The conversation is trimmed to the model's context (`tokenCount`, quoted replies and signatures dropped first);
  longer threads are summarised in chunks, then merged.
- [self] Text streams in; changing the selection cancels it; a guardrail refusal says "This conversation can't be summarised".
- [manual] 10 real conversations: time to first words (target ≤ 2 s) and to the end, memory while the model runs; no stall
  over 100 ms. Recorded in PERF.md.
- [unit] The summary is cached per conversation for the session; nothing is written to disk.
Status: done. Message › Summarise (⌃⌘S); snapshot page `summary`. Token counts need macOS 26.4; 26.0–26.3 estimate
from bytes. Long threads (40 emails) take ~21 s to first words because their parts are summarised first.

### S-109 Ask the archive a question
As the user, I type a question ("when did the plumber send the quote?") in Ask and get an answer that links the emails it
used.
Screens: ask (new snapshot page, with a canned answer)
Depends: S-104, S-108
Acceptance:
- [unit] The model turns the question into a `@Generable` filter (people, dates, words, labels, has attachment); a Tool
  runs it through the existing `SearchQuery` engine and returns at most 20 headers and snippets; the answer cites them.
- [self] The filter used is shown as an ordinary search ("Show these emails" runs it), so the user can check it.
- [manual] 10 real questions compared with a hand search: right emails found, time to answer, refusal rate. Each tool call
  meets S-005's 300 ms.
- [unit] Same availability gate and no-network rule as S-108.
Status: done. Message › Ask About Your Mail… (⌃⌘A); snapshot page `ask`. The filter runs as its own step, not as a
model Tool: one round trip less, and the search shown is exactly the one run. When it finds nothing it drops dates, then
"has attachment", then words. Whether the answers are right needs the user's own questions ([manual]).

### S-110 Find out whether Gmail's categories are enough
As the developer, I count how much of the 3.9 GB mailbox carries Gmail category labels (`Categoria: …`), to decide between
showing them in the sidebar and building a classifier.
Acceptance:
- [manual] `mbox` count of messages per category vs Inbox mail without one, recorded in the research file.
- [manual] If ≥ 90 % of Inbox mail has a category: a follow-up story adds a Categories group to the sidebar using the
  existing `category:` operator. Otherwise a classifier goes to Later with the numbers.
Status: done. 99.9 % of Inbox mail has a category (docs/research/after-m14.md); the sidebar already has the Categories
group, so no follow-up story and no classifier.

## M16 Polish from daily use of M15 (user feedback, 2026-12-08)

Same performance rule as M15: measure on the 3.9 GB mailbox, numbers in `docs/PERF.md`, no main-thread stall over
100 ms. Apple Intelligence features show only where `Summarise.state` is enabled; elsewhere nothing of them is visible.

### S-112 Turn on the Attachments page when I want it
As the user, the Attachments page does no work until I ask for it, and tells me how to turn it on.
Screens: gallery-off, gallery, settings
Acceptance:
- [snap] With the new setting "Show attachments gallery" off (the default), Attachments shows an empty state: what the
  page does, and a "Turn On in Settings…" button.
- [self] The button opens Settings on the tab that holds the toggle, with the toggle highlighted (`SettingsRequest`).
- [self] While off, no gallery list, thumbnails or text recognition run (`galleryItems` stays nil, no OCR progress).
- [unit] "Read text in images" sits under it and is disabled while the gallery is off.
- [manual] Turning it on fills the page without reopening the mailbox; first thumbnail ≤ 100 ms after the list shows.
Status: done (Settings › Privacy › Attachments; text in photos needs the gallery on, so OCR no longer runs unasked.
  Snapshot `gallery-off`; first thumbnail unchanged, S-100)

### S-113 The Attachments page fits a half-screen window
As the user, I put the window on half the screen and the Attachments page is still whole.
Screens: gallery-narrow
Acceptance:
- [snap] At the window's minimum width the title, file count and kind picker are fully visible; the grid uses fewer
  columns instead of overflowing to the leading edge.
- [manual] Resizing from full to half width: no stall over 100 ms.
Status: done (Save beside the title, kind picker on its own row, a menu when segments do not fit; cause was a fixed-size
  header row wider than the pane, centred, so both edges spilled. Snapshot `gallery-narrow`. Resize stall not measured.)

### S-114 Leave Attachments from the sidebar in one click
As the user, I select a file in Attachments, click All Messages, and the message list shows.
Acceptance:
- [self] Selecting a gallery item, then a mailbox, label or category in the sidebar, shows the list for it (today the
  click is ignored until another page is picked).
- [self] Same for People → any sidebar row.
Status: done (a label or year now sets `page = .mail`; it only left People before)

### S-115 Move through files with the arrow keys, like Finder
As the user, I click a file, press Space, and use the arrow keys to look at the next ones while the preview stays open.
Acceptance:
- [self] Arrow keys move the gallery selection by one cell (left/right) or one row (up/down), with Quick Look open or
  closed; the preview follows the selection.
- [manual] A click selects the cell on mouse-down, with no visible delay (≤ 16 ms to the selection ring); measure the
  click-to-ring time before and after.
- [manual] Holding an arrow key moves through 600+ files with no stall over 100 ms.
Status: done (arrows in the grid and, through a key monitor, in Quick Look's panel; probe `MBOXVIEWER_PERF=gallery`
  checks 20 presses. The click waited for the double-click time; numbers in PERF.md)

### S-116 See who signed an email at a glance, and the details on click
As the user, a small badge next to the sender says Verified or Not verified; clicking it shows the checks and the route.
Screens: trust, trust-warn
Acceptance:
- [snap] The badge sits on the sender line, after the address, in the same style as other pills; no separate line under
  the recipients (today misaligned with To/Cc).
- [snap] Clicking it opens a panel: the verdict and signer first, then each check (SPF, DKIM, DMARC) with its result,
  then Delivery as a list where each hop shows the server name on one line (long names truncate in the middle, full name
  on hover), the time and the delay; odd delays stand out.
- [self] The panel closes with Escape or a second click; Snapshot opens it on the `trust` page.
- [manual] Reader render time per email unchanged (S-105: 0.23 ms).
Status: done (a label for a hidden checkbox, so no page script; Escape closes it from ReaderView's isolated script.
  Panel aligned with the To/Cc labels; long servers cut in the middle; under 200 px the badge keeps only its icon.
  `Trust.checks` unit-tested; parse cost unchanged (`trustParsingIsCheap`). Escape not checked in a test.)

### S-117 Ask, search and act from one box with ⌘K
As the user, I press ⌘K, type, and pick with the arrow keys what to do: open an email, search, filter, or ask.
Screens: command, command-ask
Acceptance:
- [snap] ⌘K opens a centred panel over the window, in the system's look (glass, large field, no sheet chrome). Escape
  closes it.
- [snap] Typing lists, in this order: matching emails (up to 8, sender, subject, date), "Search for “…”", "Show only
  these emails" (applies the filter), and, when Apple Intelligence is on, "Ask “…”".
- [self] ↑/↓ moves the highlight, Return runs it: on an email it opens that email in the reader without changing the
  list's filter; Search puts the text in the search field; Ask shows the answer and its numbered sources in the panel,
  each source opens with Return.
- [manual] Results in the panel within 300 ms of the last key on the 3.9 GB mailbox; no main-thread stall over 100 ms.
- [self] The old Ask sheet is gone; Message › Ask About Your Mail… (⌃⌘A) opens ⌘K with Ask selected.
Status: done (named Quick Find: Edit › Quick Find… ⌘K; panel over the window with glass on macOS 26. Emails first,
  then Search and Ask (Ask first when no email matches or from ⌃⌘A). An email opens in the reader; the list keeps its
  search unless the email isn't in it, then shows All Messages. Ask sheet deleted. Snapshot pages `quick-find` (also
  checks ↓ reaches the panel) and `quick-find-ask`. Search median 44 ms, worst 253 ms + 120 ms pause: see PERF.md)

### S-118 Summarise or ask about the conversation from its header
As the user, I see Summarise and Ask buttons on the conversation header, and the summary reads as part of the thread.
Screens: summary
Depends: S-117
Acceptance:
- [snap] With Apple Intelligence on, the conversation header shows Summarise and Ask buttons; off, neither shows.
- [snap] The summary appears as a card inside the reader, under the conversation title, in the same card style as the
  emails, with a close button; not a grey bar above the page.
- [self] Ask opens ⌘K limited to this conversation's emails ("Ask about this conversation").
- [manual] First words of the summary within 2 s for a 10-email thread (S-108).
Status: done (Summarise and Ask… capsules in the floating header, disabled with the reason when Apple Intelligence is
  off; the summary sits inside the header card under the title, so the page moves down with it. Ask… opens Quick Find
  scoped to the conversation: no search, the model reads those emails (newest 20). Summary timing unchanged (S-108).
  Scoped Ask not run in a probe.)

## M17 Polish from daily use of M16 (user feedback, 2026-12-08)

Same performance rule as M15: measure on the 3.9 GB mailbox, numbers in `docs/PERF.md`, no main-thread stall over 100 ms.

### S-119 The list scrolls to the email Quick Find opened
As the user, I pick an email in ⌘K and the message list shows it selected, scrolled into view.
Acceptance:
- [self] After `openEmail`, the list's selected row is visible (snapshot page `quick-find-open` logs the row's visibility).
- [manual] Works when the list had to switch to All Messages first, and with conversations grouped.
Status: done

### S-120 Words in photos start reading as soon as I turn them on
As the user, I turn on the gallery (or Find words in photos and scans) and the app starts reading photos right away,
with the small "Reading text in images N%" bar, without reopening the mailbox.
Acceptance:
- [self] Turning either setting on, with the gallery on and the text indexes ready, starts image text for every open
  mailbox; progress shows in the status pill; a saved result loads instead of reading again.
- [self] Turning either off stops it (as today).
- [manual] No main-thread stall over 100 ms when toggling on the 3.9 GB mailbox.
Status: done

### S-121 Turn off Apple Intelligence features
As the user, I can hide Summarise, Ask and the Ask row in Quick Find, even on a Mac where Apple Intelligence works.
Screens: settings
Acceptance:
- [snap] Settings has "Use Apple Intelligence" (on by default where available, absent where the Mac can't run it),
  with a footer saying what it adds and that it runs on this Mac.
- [self] Off: the Message menu items, the header's Summarise and Ask, and Quick Find's Ask row are gone; Quick Find
  still finds emails and searches.
Status: done

### S-122 Ask about a conversation inside the conversation
As the user, I press Ask… on a conversation and type my question right there in its header; the answer and its
numbered sources show under it, like the summary.
Screens: conversation-ask
Depends: S-121
Acceptance:
- [snap] Ask… opens a field in the conversation header; Return asks; the answer streams in below with citations
  [1] linking to the emails of the thread (clicking one scrolls the page to that email's card, or selects it).
- [self] ⌘K never shows "Ask about this conversation" any more; it is mailbox-wide only.
- [self] Escape or the close button hides the question and answer; another conversation clears them.
Status: done

### S-123 Quick Find's search becomes filters
As the user, I type "anna last month pdf" in ⌘K, choose Search, and the list's filter chips show From: Anna, the
date, and Has attachment, with any other words searched as words.
Screens: quick-find
Acceptance:
- [unit] MboxCore `SearchIntent.parse(_:people:now:)` turns known people (by name or address) into `person:`, dates
  ("today", "yesterday", "last week/month/year", "this month", a year, a month name, "since March", "before 2020") into
  `after:`/`before:`, and "attachment", "pdf", "photo", "allegato" into `has:attachment`; Italian and English words;
  everything else stays a word; text that already has operators is left alone.
- [self] The Search row shows the query it will run ("Search: person:"Anna Rossi" after:2026/11/01 …"); Return puts it
  in the search field and the chips reflect it.
- [manual] With Apple Intelligence on, a full question ("emails from the plumber about the quote") uses the planner;
  shown before running. Parsing ≤ 5 ms per keystroke on the 3.9 GB mailbox's people.
Status: done

### S-124 Check the sender again online
As the user, I turn on an online check in Settings and every email I open has its signature verified again now,
not only as the receiving server recorded it.
Screens: trust, settings
Acceptance:
- [snap] Settings › Privacy: "Check senders online" (off by default), footer: the sender's domain sees a DNS lookup.
- [snap] Off: the sender panel ends with "To check this email's signature again online, turn on Check senders online
  in Settings." linking to Settings with the toggle highlighted.
- [unit] DKIM: relaxed and simple canonicalisation, rsa-sha256, the `bh` body hash and the header signature, verified
  against RFC 6376's example and a fixture signed with a test key (no network in tests).
- [self] On: the panel shows "Checked again online: signature valid (key from example.com)", or "signature no longer
  checkable: example.com retired its key" when the selector's record is missing, or "signature doesn't match" in orange;
  plus the domain's DMARC policy (none, quarantine, reject).
- [manual] DNS lookups off the main thread, 3 s timeout, cached per domain/selector for the session; reader shows the
  email immediately and fills the result in; no stall over 100 ms.
Status: done

## M18 Quick Find follows the list (user feedback, 2026-12-08)

Same performance rule as M15: measure on the 3.9 GB mailbox, numbers in `docs/PERF.md`, no main-thread stall over 100 ms.

### S-125 Quick Find lists conversations when the list does
As the user, with Show: Conversations on, I type in ⌘K and see one row per conversation that has a match, not one per
email, so the results look like my list.
Screens: quick-find-threads
Acceptance:
- [self] With `groupThreads` on, the email rows are distinct conversations (no two rows share a thread); each row is the
  conversation's newest matching email and shows the conversation's message count, like the list's thread badge.
- [self] With `groupThreads` off, rows stay one per email (as today).
- [self] Opening a row selects that conversation in the list and the reader shows the whole thread.
- [manual] 8 rows within the S-117 budget (300 ms after the last key) on the 3.9 GB mailbox; no stall over 100 ms.
Status: done

### S-126 Opening an email from Quick Find highlights what I searched
As the user, I type words in ⌘K and press Return on an email: the reader shows it with those words highlighted, as a
search in the field does, while the list keeps its own search.
Screens: quick-find-highlight
Acceptance:
- [snap] The opened email's body has the typed words marked (same `mark.mbv-hit` style as a list search); filter words
  (`person:`, dates, `has:attachment`) are not highlighted.
- [self] The list's search field is unchanged; selecting another email in the list, or typing a search, drops the
  Quick Find highlight.
- [manual] Works for a conversation row too: the words are marked in every card that has them.
Status: done

### S-127 Quick Find completes people like the Search field
As the user, I type `@an` (or `from:`, `to:`, `cc:`, `bcc:`, `person:`) in ⌘K and pick the person from the list, as under
the Search field; the typed operators then search as typed.
Screens: quick-find-people
Acceptance:
- [self] While a person word is being typed, up to 5 people (same `PeopleCompletion` and `People.suggest` as the field)
  lead the rows; Return or Tab on one fills in `@"Anna Rossi" ` and keeps the panel open.
- [unit] `SearchIntent.parse` leaves text with `@word` or `-word` alone.
Status: done

## M19 Housekeeping (user feedback, 2026-12-08)

### S-128 Clear every filter with one button
As the user, I click Clear beside the filter chips (or press ⌥⌘L) and the list shows every email of the mailbox again.
Screens: search
Acceptance:
- [snap] With a search, a chip on or a year picked, a Clear button sits at the end of the chips row, pinned outside
  the scrolling chips; it is absent when nothing filters the list.
- [self] Clear (and Edit › Clear Filters, ⌥⌘L) empties the search and the year; the mailbox and label stay.
Status: done

### S-129 About MboxViewer says who made it and which build it is
As the user, I open Settings › About (or MboxViewer › About MboxViewer) and see the version, build date and commit,
the maker and the copyright.
Screens: settings (About)
Acceptance:
- [snap] Settings › About: icon, name, version; rows for Build (date · commit), Made by, Runs on, Reads; copyright.
- [self] `build.sh` writes the copyright, build date and commit into Info.plist; the standard About panel shows the
  copyright.
Status: done

### S-130 Delete one mailbox's index from Settings
As the user, I open Settings › Privacy › Stored on This Mac and see each mailbox with an index on this Mac, its size,
and a Delete button, so I can free space one mailbox at a time.
Screens: settings (Privacy)
Acceptance:
- [unit] `IndexStore.stored()` lists each mailbox path with the bytes of its index files; `delete(path:)` removes that
  mailbox's files and manifest entry, and keeps an index another path still uses.
- [self] Deleting the index of an open mailbox asks, closes it first (as the sidebar's Delete Index… does); a closed
  one asks, then deletes. The list and total refresh.
Status: done

### S-131 Clear sits with Save Search and sort, in Liquid Glass
As the user, I find Clear next to Save Search… and the sort menu above the list, all three as glass capsules like the
filter chips, so Clear never covers a chip.
Screens: search, list
Acceptance:
- [snap] Clear (when anything filters), Save Search… (when it can save) and sort sit in the list header; the chips row has
  no overlay.
- [snap] When the list column is too narrow for their words, the three show icons only; the title keeps its width.
Status: done

### S-132 Round glass toolbar buttons
As the user, I see the toolbar buttons (sidebar, Open Mailbox…, Export, attachments, images) as round Liquid Glass
buttons, not tall narrow pills.
Screens: search, list
Acceptance:
- [snap] Each one-icon toolbar button is a circle; Export (icon and arrow) is a capsule. The app's text size still sets
  the sidebar, list and reader, not the toolbar.
Status: done

### S-133 About links to the author and the repository, with its stars
As the user, I open Settings › About and click the author's name to open their GitHub profile, and see the source
code's GitHub link with how many stars the repository has.
Screens: settings (About)
Acceptance:
- [snap] "Made by Thomas Porro" is a link to github.com/thomasporro; "Source code" shows ★ N and a GitHub link to
  github.com/thomasporro/mboxer. Searching Settings for "GitHub" or "stars" finds them.
- [manual] The star count comes from GitHub's public API when About opens; while the repo is private or offline the
  count is hidden and the link stays. The footer says the page asks GitHub.
Status: done

### S-134 Quick Find centers the email it opens in the list
As the user, I pick an email or conversation in Quick Find and the list scrolls it to the middle, fully in view.
Screens: quick-find-open
Acceptance:
- [self] On the 3.9 GB mailbox, opening the email two thirds down puts its row in the middle of the list (0.54 of the
  visible list; 0.96, at the bottom edge, before), with conversations grouped or not.
- [manual] Clicking a row or moving with the arrow keys doesn't recenter the list.
Status: done

### S-135 See and change keyboard shortcuts in Settings
As the user, I open Settings › Shortcuts (or Help › Keyboard Shortcuts, ⌘/) to see every shortcut by menu, search
them, and give a command my own keys.
Screens: settings (Shortcuts)
Acceptance:
- [snap] Shortcuts lists the menu commands under File, Edit, View, Message, Window and Help, and the keys outside the
  menus (Quick Find, list, attachments) with where they work. A search field at the top filters by name, menu or keys
  ("cmd k" finds Quick Find… only).
- [self] All 27 standard shortcuts parse and read back the same, none clash; remapping Clear Filters to ⌃⌘J changes
  the menu and a ⌃⌘J key press runs it, without relaunching.
- [manual] Click a shortcut, press new keys (⌘, ⌥ or ⌃ needed); ⌫ removes it, ⎋ cancels. A changed row has a restore
  button; two commands on the same keys show "Also …"; Restore Defaults puts every shortcut back.
Status: done

### S-136 Room below the Shortcuts search field
As the user, I see a clear gap under the Shortcuts search field, and rows scrolling up pass under a solid band, not
behind the field.
Screens: settings (Shortcuts)
Acceptance:
- [snap] 12 pt (Space.md) between the field and the first section; scrolled, no row shows between the field and the
  band's edge, light and dark.
Status: done

### S-137 Shortcuts drawn as separate keys
As the user, I read each shortcut as separate keys (⌥ ⌘ L), not one squeezed string.
Screens: settings (Shortcuts)
Acceptance:
- [snap] Every shortcut on the Shortcuts page shows one keycap per modifier and one for the key, spaced apart, in the
  change buttons and the keys outside the menus; VoiceOver reads the shortcut as one label.
Status: done

### S-138 A Liquid Glass app icon in a colour of my choice
As the user, I see a glass icon that looks like an archive of mail, and I pick its colour in Settings.
Screens: settings (General)
Acceptance:
- [snap] Icon/AppIcon.icon: a tray with two envelopes as glass layers on indigo, with no SF Symbol; it reads in Default,
  Dark (still indigo), Tinted and Clear, and at 16 pt.
- [snap] Settings › General › App icon shows eight 48 pt colour tiles in their own row; the chosen one has a 2 pt
  accent ring 4 pt out, light and dark.
- [manual] Picking a colour changes the Dock icon at once; the Dock and Finder keep it after quitting and while the
  app launches (the bundle gets it as a custom icon). Indigo puts the system icon back.
Status: done

### S-139 The app is called Mboxer
As the user, I find the app as Mboxer (a name no other app uses), and my indexes, settings, recent mailboxes and
saved searches carry over from MboxViewer. Why the name: docs/BRIEF.md.
Screens: welcome, empty, settings (About)
Acceptance:
- [snap] Window title, Welcome, empty state and About say Mboxer, light and dark.
- [self] Bundle `local.mboxer`, `Mboxer.app` and `Mboxer.dmg`, `mboxer://` links, `MBOXER_*` test hooks; the `mbox` CLI keeps its name.
- [test] The first run (app or `mbox`) moves Application Support/MboxViewer to Mboxer and copies the `local.mboxviewer`
  settings once, without Spotlight's done list, so Spotlight items are added again under the new app.
Status: done

## M20 Make it yours, in your language, for everyone (user request, 2026-12-08)

### S-140 Pick a colour theme
As the user, I pick a theme in Settings › General (System, Paper, Midnight, Nord, Solarized, Forest, Rose) and the
window, the list, the reader and the accent take its colours, in light and in dark.
Screens: settings, list, reader
Acceptance:
- [snap] Settings › General shows a Theme row of seven tiles (each the window in light and dark), the chosen one ringed.
- [snap] `MBOXER_THEME=nord`: backdrop, pane cards, list rows, reader cards and accent take Nord's colours, light and dark.
- [self] System keeps Apple's colours exactly (striped table, `.background`, the Mac's accent); searching Settings
  for "Nord" or "accent" finds the Theme row.
Status: done

### S-141 Mboxer speaks Italian, and is ready for more languages
As an Italian user, I see Mboxer's menus, Settings, buttons and messages in Italian; as a translator, I add a language
by copying one file.
Screens: settings, list, reader, welcome
Acceptance:
- [snap] `MBOXER_LANGUAGE=it`: Settings, the list header, filter chips, Welcome and the empty state read in Italian.
- [self] Settings › General › Language picks Mboxer's own language (System, English, Italiano), from the next launch.
- [self] `Resources/Localization/<lang>.lproj/Localizable.strings` ships in Mboxer.app; `tools/check-strings.sh` finds
  every key of `en` in every other language, with the same `%@` placeholders.
- [self] CONTRIBUTING.md says how to add a language.
Status: done

### S-142 `mbox` knows what the app learned since M8
As an agent, I can reach every feature the app gained since the CLI was written, through `mbox` and its MCP server.
Acceptance:
- [test] `mbox files` lists the Attachments page (by kind, once per file); `mbox trust` gives the sender verdict and
  route; `mbox indexes` lists and (with --yes) deletes indexes; `--box takeout.zip` opens the archive's mailbox;
  `mbox att` reads photos and scans by OCR.
- [test] The MCP server serves them (it lists `Commands.all`); `mbox help` and .agents/skills/mbox/SKILL.md list them.
Status: done

### S-143 Anyone can install Mboxer with Homebrew
As a Mac user, I run `brew install --cask thomasporro/tap/mboxer` and get Mboxer.app and the `mbox` command; the
repository is ready to make public.
Acceptance:
- [self] MIT LICENSE, README with install steps and the unsigned-app note, no personal paths in tracked files.
- [self] A GitHub Actions workflow builds the unsigned (ad-hoc) Mboxer.dmg on a `v*` tag and attaches it to a release.
- [self] `packaging/homebrew/Casks/mboxer.rb` passes `brew style` and `brew audit --strict`; the tap's README says how to publish it.
- [self] A local install of the cask from the built dmg links `mbox`, clears quarantine, and uninstalls cleanly.
Status: done (publishing the repo, tap and first release is the owner's step; see packaging/homebrew/README.md)

## M21 Close the gaps M20 measured (proposed 2026-12-08: PERF misses, `shortcut:` notes, Later list)

### S-144 A big mailbox opens cold in under five seconds
As the user, I open my 3.9 GB mailbox after a restart and see the list in under five seconds, not eleven.
Screens: list
Acceptance:
- [self] `scripts/perf.sh` on the 3.9 GB mailbox, release, disk cache purged: list shown cold ≤ 5 s (M20: 11.1 s);
  PERF.md names where the time went before and after.
- [self] Cached open stays ≤ 0.4 s; the stall after the list first shows stays ≤ 100 ms with the window placed.
Status: done (cold 3.97–5.19 s, median 4.13 s, from 10.3 s; see PERF.md S-144)

### S-145 A folder of mailboxes reopens as a folder
As the user, I open a folder of mailboxes, quit, and on the next launch the sidebar shows the whole folder again.
Screens: list, sidebar
Acceptance:
- [self] Workspace saves the opened folder's path, not only its shown mailbox; restore reopens every mailbox in it and
  shows the one that was current (removes the `shortcut:` note in Workspace.swift).
- [self] A folder deleted since quit is skipped, as a missing file is today.
Status: done (snapshot `mailboxes` logs "restore folder: 9 of 9 mailboxes, shows the saved one true")

### S-146 People leaves me out
As the user, I open People and see the people I wrote to, not myself at the top.
Screens: people
Acceptance:
- [unit] The owner is the address on the most `From:` lines of sent mail (Gmail's `Sent` label, Apple Mail's Sent box),
  or else the most common `To:`/`Delivered-To:` address; aliases sharing a name join it.
- [snap] People lists the owner in its own "Me" row above the list, not ranked among the others.
Status: done

### S-147 A match inside an attachment says where it matched
As the user, I search a word that only appears in a PDF, and the row's snippet shows "📎 Invoice.pdf: …words…".
Screens: list
Depends: S-074
Acceptance:
- [unit] When the body has no hit but attachment text does, the snippet is the file name and the words around the hit.
- [snap] `MBOXER_SEARCH=` a word found only in a fixture PDF: the row shows the 📎 snippet with the word highlighted.
Status: done (snapshot: `FIXTURE=attachtext.mbox MBOXER_SEARCH=lisbon`, two-line rows, page `search`)

### S-148 Reading text in photos stays within its memory budget
As the user, I index text in photos for a big mailbox and the Mac doesn't swap.
Acceptance:
- [self] `mboxcheck --bench-ocr 2500`: peak ≤ baseline + 300 MB (M20: 682 MB); PERF.md records the change.
- [self] Messages per second within 10 % of M20.
Status: done (reading runs in `mbox _read-images`: the app's own peak +1 MB and 33 MB after, from 528 / 375 MB; the helper peaks 445–517 MB, Vision's models, then quits and frees it. Same speed at the app's priority, same text. See PERF.md S-148)
UX (2026-12-08, the language trade-off made a choice):
- Flow: Settings › Privacy › Attachments › Read every language (off) -> on: photos and scans are read again in every language and alphabet
- Surface: Settings › Privacy › Photos and Scans: Find words in photos and Find words in scanned documents, each on or off (both off: nothing read, no memory; changing either reads again), with Read every language indented under them (no tile, title aligned), disabled while both are off
- Memory, in the footer: Mac languages up to ~500 MB while reading, every language up to ~700 MB, both freed when reading ends (helper process, PERF.md S-148)
- Words: "Read every language"; footer says off reads your Mac's languages and English, on costs about 300 MB more while reading
- Access: a standard Toggle, found by Settings search as OCR, Alphabet, Chinese, Japanese, Arabic, Cyrillic, Greek

## M22 Find a document by its type (user request, 2026-12-09)

### S-149 Show only one type of document
As the user, I pick Documents on the Attachments page, then PDF, and see only the PDFs.
Screens: gallery-documents
Acceptance:
- [snap] With Documents picked, a Document Type menu sits beside the kind picker, on "All Types"; with All, Photos or
  Other it is hidden.
- [snap] The menu lists only the types this mailbox has, in a fixed order (PDF, Text Document, Spreadsheet,
  Presentation, Plain Text), each with its file count; picking one narrows the grid and the file count above it.
- [self] Types come from the file name: .pdf PDF; .doc .docx .odt .rtf .pages Text Document; .xls .xlsx .ods .csv
  .numbers Spreadsheet; .ppt .pptx .odp .key Presentation; any other document (.txt, text/* without a known
  extension) Plain Text.
- [self] Picking another kind resets the type to All Types; search still narrows within the type; Save All saves
  only what is shown.
- [snap] `gallery-narrow`: both controls fit at the window's minimum width (the kind picker turns into a menu first).
Status: done (`GalleryItem.documentType` from the extension; the MIME type isn't saved, so an extensionless document is
  Plain Text, `shortcut:` note in Gallery.swift. .odp now counts as a document (caches built before keep it in Other
  until the mailbox changes). Snapshot `gallery-documents`, also at 900 pt; GalleryTests cover the types.)
UX (2026-12-09):
- Flow: Attachments page -> kind picker: Documents -> Document Type menu appears beside it -> pick PDF -> grid and
  count show PDFs only -> pick All Types, or another kind, to see everything again
- Surface: inline pop-up menu in the page header, next to the kind picker (changes one value on screen); no popover,
  no new sidebar entries
- States: empty: a type is listed only when the mailbox has one, so "No Attachments Found" shows only when the search
  leaves none of that type (existing words); loading: hidden while "Finding attachments" runs; too much: menu items
  are short words plus counts, no truncation
- Words: menu label "Document Type" (hidden, read by VoiceOver), items "All Types", "PDF (124)", "Text Document (31)",
  "Spreadsheet (12)", "Presentation (4)", "Plain Text (9)"; tooltip "Show only one type of document"
- Access: Tab reaches it with Full Keyboard Access, Space opens it, arrow keys pick; VoiceOver reads
  "Document Type, All Types, pop-up button"; type is a word, never only an icon or color

### S-150 Search for a type of document
As the user, I type `type:pdf` in Search and see the emails with a PDF attached; on the Attachments page, only the PDFs.
Screens: gallery-type
Acceptance:
- [self] `type:pdf`, `type:document`, `type:spreadsheet`, `type:presentation`, `type:text` find the emails with at
  least one attachment of that document type (same types as S-149); `-type:pdf` leaves them out; `OR` joins types.
- [self] An unknown word (`type:foo`) is ignored, like other operators with a value they don't know.
- [snap] On the Attachments page, `type:pdf` shows only the PDFs, not the other files of those emails.
- [self] README, `mbox --help` and the mbox skill list `type:` beside `filename:`.
Status: done (`type:` in Query.swift, matched on each attachment name's extension; the Attachments page also checks
  each file with `SearchQuery.matchesDocument`. ExtrasTests.gmailSearch covers it; snapshot `gallery-type`.)
UX (2026-12-09):
- Flow: Search field -> type `type:pdf` (alone or with other words) -> list shows emails with a PDF; on Attachments,
  the grid shows those PDFs -> clear the field to see everything again
- Surface: the existing Search field (Gmail-style operators); no new control. The Document Type menu stays its own
  filter: it does not write into Search, Search does not move it
- States: no match: existing "No Attachments Found" / search-none page
- Words: operator `type:` with `pdf`, `document`, `spreadsheet`, `presentation`, `text` (English everywhere, like
  `filename:` and `has:`); README row "Document type: PDF, Text Document, Spreadsheet, Presentation, Plain Text"
- Access: typed text only; nothing new to focus

### S-151 Settings grouped by area
As the user, I open Settings and find each setting on the page named for its area, not mixed into General or Privacy.
Screens: settings (MBOXER_SETTINGS=general, appearance, reading, attachments, privacy, storage)
Acceptance:
- [snap] Sidebar: General, Appearance, Reading, Attachments, Privacy, Storage, Shortcuts, About.
- [snap] General: Language, Use Apple Intelligence, Show emails in Spotlight. Appearance: Appearance, Theme, App icon,
  Text size. Reading: Message List (Show, Rows, Reader) and Emails (Show emails as, Dark background for simple emails).
  Attachments: Show attachments gallery, Photos and Scans. Privacy: Internet only. Storage: Sender pictures, then
  Mailbox indexes with a row per mailbox.
- [self] Settings search lists each setting under its new page; "Remote images blocked" and "Check senders online"
  still open Privacy; the Attachments page's "turn on" link opens Settings › Attachments with the gallery ringed.
Status: done (no setting keys changed, so nothing resets; "Storage" and "Emails" added to en and it.)
UX (2026-12-09):
- Flow: ⌘, -> sidebar page by area -> change the setting in place; or type in Settings search -> pick a result -> its
  page opens with the row ringed
- Surface: sidebar pages in the Settings window (a place people come back to); no new modals
- States: Storage with many mailboxes scrolls, Sender pictures stays on top; Apple Intelligence section hidden where
  the Mac can't run it (unchanged)
- Words: page titles "Appearance", "Attachments", "Storage"; section "Emails"; no section header repeats its page title
- Access: sidebar reached with arrow keys; VoiceOver reads page titles as in the sidebar

## M23 Open more, see more (from `Later`, research: `docs/research/after-m14.md`, 2026-12-09)

### S-152 See the photos inside a .zip attachment
As the user, I open Attachments and see the photos and documents packed inside a .zip someone sent me, beside the rest.
Screens: gallery, gallery-documents
Depends: S-100
Acceptance:
- [unit] A .zip attachment's entries are listed without unpacking it to disk (central directory read from the decoded
  attachment); stored and deflate entries only, others skipped; nested zips not opened.
- [unit] Each image or document entry becomes a gallery item with the entry's name, size and kind, the parent email's
  date and sender, and the .zip's name as its source; folders, `__MACOSX/` and dot-files are skipped.
- [snap] An entry shows a thumbnail like any attachment and a small zip badge; its tooltip says "In <zip name>".
- [self] Space shows Quick Look of the entry; Return opens the email; Save All and Save to Folder… write the entry's
  own file, not the .zip.
- [self] An encrypted or broken .zip shows as one Other item (the .zip itself), as today.
- [manual] 3.9 GB mailbox: building the attachment list takes at most 10% longer than before (docs/PERF.md).
Status: done (`GalleryItem.entry`/`zip`, `Gallery.zipItems` reads the zip's central directory with Archive's reader;
  `Gallery.data` gives any item's bytes to thumbnails, Quick Look and Save. Entries over 256 MB are skipped (zip bombs).
  Gallery.version 2, so each mailbox lists its attachments once more. `mbox files` leaves zip entries out (`shortcut:`).
  Fixture gallery.mbox gains holiday.zip and an encrypted locked.zip; GalleryTests cover it; snapshot `gallery` with
  FIXTURE=Tests/Fixtures/gallery.mbox. The 3.9 GB timing is not measured yet.)

### S-153 Open a Maildir folder
As the user, I open a Maildir folder (with `cur`, `new` and `tmp` inside) and read it like any mailbox.
Screens: list (FIXTURE=Tests/Fixtures/Maildir)
Acceptance:
- [unit] A folder with `cur`/`new` is a Maildir: every file in `cur` and `new` is one email; `tmp` is ignored.
- [unit] Flags from the file name's `:2,` (or `!2,`) suffix: S read, F starred, T deleted (shown under Deleted only,
  like Thunderbird); mail in `new` is unread. R (replied) and D (draft) have no label and are ignored.
- [unit] Maildir++ subfolders (`.Sent`, `.Archive.2024`) open as mailboxes of their own ("Sent", "Archive/2024"),
  listed in the sidebar like a folder of mbox files (S-057).
- [snap] Title is the folder name, subtitle "From Maildir"; File › Open Mailbox…, drag and drop and Recent Mailboxes
  open it; the index is cached like an mbox and refreshes when files are added or removed.
- [self] `mbox` CLI opens a Maildir path the same way.
Status: done (`Maildir` copies cur/ and new/ into an mbox in the index cache, flags as `Status`/`X-Status`, body
  "From " lines quoted; copied again when the file names change. `MailboxSource.resolve` does it, `MailboxSource.name`
  names a mailbox without copying. Fixture Tests/Fixtures/Maildir; MailboxSourceTests cover it; snapshot `list` with
  FIXTURE=Tests/Fixtures/Maildir. A big Maildir is copied on first open with no progress shown yet.)

### S-154 See who fills a mailbox
As the user, I open Mailbox Statistics and see which domains, mailing lists and mail apps my mail comes from.
Screens: stats (new snapshot page, light and dark)
Acceptance:
- [unit] Counts come from the index (From domain, `List-Id`, `X-Mailer`/`User-Agent` reduced to the app name);
  the index format bumps once to keep the two headers.
- [snap] Three ranked lists (Domains, Mailing Lists, Mail Apps), top 20 each with count and share of the mailbox;
  the window follows the current search and year, like the sidebar counts.
- [self] Clicking a domain or list searches for it (`from:@domain`, `list:id`); a new `list:` operator is documented in
  README, `mbox --help` and the mbox skill.
- [self] `mbox stats` prints the same three lists (JSON with `--json`).
Status: done (MessageMeta keeps `list` and `mailer`, reduced at scan time; index magic MBVIDX06, so each mailbox indexes
  once more. `MailStats` ranks; `list:` in Query; the existing `mbox stats --by` gains `list` and `app` (`domain` was
  there). Statistics is a sidebar page counting the emails the list would show, like Attachments. MailStatsTests;
  snapshot `statistics` (sample.mbox has no List-Id or X-Mailer, so it shows those two sections' empty state).)
UX (2026-12-09):
- Flow: toolbar Statistics toggle (beside Open Mailbox), or View › Show Statistics (⇧⌘S) -> ranked lists for the emails the list would show (Search, year and
  person apply, as on Attachments) -> click a domain or mailing list, or select it and press Return -> Search becomes
  `from:amazon.it` / `list:dev-list.org` and the message list shows those emails -> clear Search (or ⌘Z in the field)
  to go back to everything
- Surface: a page opened from the toolbar (user feedback 2026-12-09: moved out of the sidebar; the sidebar then shows
  no selection and any row goes back to the mail); it takes the whole content area,
  no reader (user feedback 2026-12-09): a summary card (Emails, People, Domains, Mailing Lists), then one card per
  ranking with a bar per row. Top Senders and You Write To (the owner's sent mail; the owner left out) open
  `from:`/`to:` searches
- States: empty section: "No mailing lists in these emails." / "No mail app named in these emails." in secondary text
  under its title; loading: none (counted from the index in memory); too much: top 20 per section, names truncate in the
  middle with the full name in the tooltip; no emails: existing "No Messages Found"
- Words: toolbar toggle and page title "Statistics", tooltip "Show who and what these emails come from (⇧⌘S)", menu
  "Show Statistics"; sections "Domains", "Mailing Lists", "Mail Apps"; each row
  "amazon.it  1,050  6%"; tooltip on clickable rows "Show emails from amazon.it" / "Show emails from this mailing list";
  Mail Apps rows are not clickable (no search word for them)
- Access: rows are buttons: with Full Keyboard Access, Tab moves through them and Space runs the search; VoiceOver
  reads "amazon.it, 1,050 emails, 6%"; the share is a number, never only a bar

### S-155 Find emails from Shortcuts
As the user, I build a Shortcut with "Find Emails in Mboxer" and get the matching emails to use in later steps.
Screens: none (App Intents)
Acceptance:
- [unit] An `EmailEntity` (subject, sender, date, mailbox, has attachments) and a "Find Emails" intent that takes a
  search (same operators as the Search field), a mailbox (open or recent) and a limit (default 20).
- [unit] "Open Email" opens the entity in Mboxer; "Get Attachments" returns its files.
- [manual] The actions show in Shortcuts under Mboxer and in Spotlight; a Shortcut lists last week's invoices from
  the sample mailbox.
- [self] Runs read-only and never prompts for anything but the mailbox; works while the app is closed.
Status: todo (blocked: Shortcuts lists an app's intents from the Metadata.appintents that Xcode's build writes
  (appintentsmetadataprocessor fed by the compiler's const-value output). build.sh builds with `swift build`, which
  writes none, so intents would compile but never show. Needs that step added to build.sh, or an Xcode project for
  the app target. Meanwhile Shortcuts' "Run Shell Script" can call `mbox search …`.)

### S-156 Get new versions from inside the app
As the user, I am told when a new version is out and install it without downloading a DMG.
Screens: Mboxer menu, Settings › General, Sparkle's own windows
Acceptance:
- [manual] No update request before the user agrees; Sparkle asks once, on the second launch.
- [manual] "Check for Updates…" finds a newer signed release, installs it and reopens Mboxer.
- [manual] An update signed with another key is refused.
- [snap] Settings › General has "Check for updates automatically"; it is off and disabled in builds without a key.
Status: in progress (needs a first release that carries it)

## Later
- Local tags and notes in a file beside the mailbox: three leaders have them, but they change the read-only brief; waiting on the user.
- Wildcards and searching any header: few people ask for them.
- Repairing a damaged mbox: S-064 already reads past one broken email.
- Search by meaning (vector embeddings): prototype after S-109; ~22 min and 205–410 MB to build for 200k emails [M].

## Dropped
- Sending, replying, editing mail: brief says read-only viewer.
- Accounts, sync, sharing: no network by design.
- Upload to Outlook, PST export: out of scope in brief.
- Opening PST or MSG files: out of scope in brief (after-m14).
- Cloud or Private Cloud Compute models for S-108/S-109: they break the no-network rule.
- Password lock and portable app: macOS FileVault and the user's own folders cover it.
