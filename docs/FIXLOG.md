# Fix log

## Crash when a search matches nothing (table view)
Symptom: typing a query with no results in the compact (table) list crashed: "No ObservableObject of type AppModel found".
Cause: `ThreadBadge` read `@EnvironmentObject` inside `Table` cells; cells torn down when rows vanish render without the environment.
Fix: `ThreadBadge` takes the count as a plain value.
Rule: Never use `@EnvironmentObject` inside Table/List cell content; pass values in.

## Right-click Export exported the wrong messages
Symptom: right-clicking an unselected row and choosing Export saved the selected rows instead.
Cause: the context menu titled itself from the clicked ids but called `exportSelected()`, which read `selection`.
Fix: `exportSelected(_ rows:)` takes the clicked ids.
Rule: Context-menu actions act on the ids the menu was built for, never on the selection.

## Opening a second mailbox while the first indexed could show the first
Symptom: open A, then B before A finished: whichever scan ended last filled the window; A's progress kept updating.
Cause: `open()` never cancelled or tagged the running scan.
Fix: each open gets a CancelFlag; close()/open() cancel the old one, the scan stops at the next 16 MB, stale results are dropped, and a cancelled scan is never cached.
Rule: Every background result checks it still belongs to the current request before touching state.

## No Results lost its icon in a short list pane
Symptom: with the reader taking most of the window, a search with no results showed only the text and buttons, no magnifying glass.
Cause: `ContentUnavailableView` drops its image when its height is tight; the list pane is about 300 pt tall by default.
Fix: `NoResults` is a plain VStack (icon, title, text, buttons) that keeps every part at any height.
Rule: Empty states inside resizable panes use a fixed layout, not ContentUnavailableView; check them with the pane at its default size.

## Load Remote Images enabled for plain-text mail
Symptom: the toolbar button and Message › Load Remote Images were enabled on emails with nothing to load.
Cause: their disabled state checked only the selection and the setting; whether the email asks for remote pictures lived in ConversationView's private state.
Fix: `ParsedMessage.hasRemoteImages` (computed when parsed, off the main thread); toolbar and menu use `AppModel.canLoadRemoteImages`, the reader banner reads the same flag.
Rule: A command's enabled state comes from one model property shared by every place that shows it.

## Snapshots showed filter chips without icons and with dimmed text
Symptom: in snapshots, "Has attachment", "Starred" and "Important" chips had no icon (light) and all chip labels looked disabled (dark).
Cause: without Screen Recording permission snapshot mode draws the view tree (`cacheDisplay`), which can't render content inside
Liquid Glass. The same chips drawn without glass showed every icon and label, so the app itself was fine.
Fix: `Snapshot.flatGlass`: when screen capture isn't allowed, glass helpers draw the pre-macOS 26 material look in snapshot mode.
Also: the fallback left the window background transparent, so dark empty/indexing pages showed white text on white; it now paints
the window background behind the capture.
Rule: Before calling a snapshot defect real, check how the PNG was made; a fallback capture must not draw what it can't render.

## Typing in Search froze the list for up to 0.3 s
Symptom: on a 21k-message mailbox, each key in Search stalled the main thread up to 288 ms; results settled 681 ms after the last key.
Cause: SwiftUI's `Table` diffed every new result set against the old one row by row on the main thread; each pause also refiltered
twice (header hits, then again when message-text hits landed).
Fix: `AppModel.rowsVersion` changes with each new result set and the list is rebuilt via `.id` (a fresh table only builds visible rows);
the header-only refilter is skipped while a text search is pending; text-search debounce 200 → 100 ms. Measured with
`MBOXVIEWER_TYPE_TEST` (PerfProbe): typing stalls ~10–30 ms, results settle ~230 ms after the last key.
Rule: Measure typing with the probe before and after any change to filtering or the message list; big lists are replaced, not diffed.

## An empty strip ran down the right edge of the reader
Symptom: a darker band, about 10 pt wide, along the reader's right edge beside the cards.
Cause: the page forced a classic scrollbar (`html{overflow-y:scroll}` plus `::-webkit-scrollbar` styles). Its gutter always took
10 px, and the page's gradient background didn't paint under it.
Fix: dropped the scrollbar styles, so WebKit uses macOS overlay scrollers; the page padding is 12 px on both sides.
Rule: Never style `::-webkit-scrollbar` in the reader page; overlay scrollers take no width and follow the user's setting.

## Hovering an open email's header cut through its To and Cc lines
Symptom: on an open card, the rounded hover fill covered only the sender row and ended across the To/Cc rows under it.
Cause: the fill was on `.mbv-head` (the `<summary>`), but the recipients live outside the summary, right below it.
Fix: the header's hover fill shows only on collapsed cards, where the header is all there is; open cards keep the pointer cursor
and the To/Cc rows keep their own hover.
Rule: A hover fill must cover a whole visual group; if the group spans two elements, don't fill either.

## Clicking All Messages in the sidebar did nothing
Symptom: after picking a label, clicking All Messages kept the label's list; All Messages never showed as selected.
Cause: the sidebar List selects rows by their `ForEach` id. All Messages was the only static row (`.tag("")`), so it could not
be selected at all: a click was ignored, and setting the model to "" left nothing highlighted.
Fix: All Messages is a `ForEach` row with a sentinel id (`Sidebar.all`), mapped to `selectedLabel == ""`.
`MBOXVIEWER_LABEL=<label>` opens on a label for snapshots.
Rule: Every selectable sidebar row comes from a `ForEach` whose id is the selection value; never rely on `.tag` on a static row.

## Export looked like Share and seemed to save only the headers
Symptom: the toolbar's export button read as Share; exported messages seemed to hold only the subject and To/Cc.
Cause: the button used the Share glyph (`square.and.arrow.up`) but saved .eml files. The .eml files held the complete raw
message; the system's preview of .eml files shows little beyond the headers, so the export looked empty.
Fix: an Export menu with a document icon (`arrow.down.doc`), offering PDF (rendered like the reader, every email and quote
open) and .eml; with a conversation open it offers the newest message or the whole conversation.
Rule: `square.and.arrow.up` means Share; a button that saves files uses a document or download symbol.
Rule: WKWebView never lays out or paints outside a window, and its print operation renders blank pages offscreen;
make PDFs with `pdf(configuration:)` in an off-screen window, then paginate.

## The loading skeleton spilled out of a short reader
Symptom: with a small reader pane, the skeleton card ran past the pane's bottom edge.
Cause: `MessageSkeleton` had a fixed height (header plus four body lines) and fixed-width bars; nothing let it shrink.
Fix: `ViewThatFits` picks four, two or no body lines; bars take a maximum width and shrink; the view clips as a last resort.
`MBOXVIEWER_WINDOW=WxH` snapshots a smaller window.
Rule: Every placeholder or overlay must have a compact form; snapshot it in a cramped pane before calling it done.

## Long conversations lost their end in the PDF
Symptom: exporting a long conversation (two emails of ~200 paragraphs) dropped the end of the second email.
Cause: the page was rendered as one tall PDF page and then cut into A4 pages; PDF pages stop at 14,400 pt, so
everything below that was lost.
Fix: page breaks are computed from the layout first, then WebKit renders one PDF per page slice (`WKPDFConfiguration.rect`),
each placed on its A4 page. Checked with a 38-page export: both emails end on the last page.
Rule: Never build a single PDF page taller than 14,400 pt; render page-sized slices.

## Unread mail showed no dot in a real Takeout mailbox
Symptom: on the 21k-message Takeout file no row was ever bold with a blue dot, though Search `is:unread` found thousands.
Cause: rows looked for a label "Unread"/"Non letti", which the fixture has but real Takeout files never write: Gmail marks read mail
"Opened"/"Aperto" and writes nothing for unread mail. Search used "no Opened", so it also called sent mail unread.
Fix: one rule in MboxCore (`MailFlags.isUnread`) for rows and `is:unread`: an Unread label, else no Opened on received Gmail mail
(Inbox, archive, Spam, Trash); sent mail, chats and mailboxes with no read state are never unread. Checked on the real file's
label counts: 8,486 received messages without Opened.
Rule: Read a flag from one shared function in MboxCore; check a fixture's labels against the real file's label counts (`mbox labels`).

## One broken email swallowed the next card
Symptom: in a conversation, an email with unbalanced HTML (an open `<table>`, a stray `</div>`) pulled the following emails
inside its card, or closed the card early.
Cause: every card's HTML body is pasted into one page; nothing kept an email's tags inside its own card.
Fix: `HTMLBalance.balance` (MboxCore) drops closing tags with nothing open and closes what is left open (never `p`, `td`, `li`…
whose end the browser infers), before quote folding; PDF export does the same per article. Well-formed HTML is unchanged
(the conversation and reader snapshots are byte-identical).
Rule: Never paste one email's HTML next to another's without balancing it first.

## Newsletters styled with a `<style>` block stayed white in Dark Mode
Symptom: an email whose white background came from a `<style>` rule (`body { background: #fff }`) kept its bright colours
in Dark Mode, while the same email with inline `bgcolor` was recoloured.
Cause: the background check read a CSS value up to the next `;`, quote or `>`; in a rule like `{background:#fff}` it ran on
past `}` and the line break into the next rule, so the value never looked white.
Fix: a value also ends at `}` or a line break; the check moved to MboxCore (`DarkMode.isSimple`) with tests.
Rule: When reading CSS values with a pattern, stop at every rule and declaration boundary: `;`, `}`, quotes and line ends.

## Every short PDF had a blank last page
Symptom: exporting one short email as PDF gave two pages, the second empty.
Cause: the page height came from `<body>`'s bottom; the PDF page has no doctype (emails rely on quirks-mode layout), and in
quirks mode `<body>` is at least as tall as the 800 px off-screen view, taller than one A4 page.
Fix: measure the bottom of `<body>`'s children instead. A one-email export is one page; a 300-paragraph email still prints
22 pages ending with its last line.
Rule: Measure content by its elements, never by `<body>` or `<html>` in a page without a doctype.

## Classic scroll bars came back
Symptom: the message list showed always-visible scroll bars with a track instead of overlay scrollers.
Cause: not the app. "Show scroll bars: Automatically" picks classic bars while a mouse is connected (here a Bluetooth mouse
plus Karabiner's virtual pointer). Inside the app `NSScroller.preferredScrollerStyle` was legacy; a blank AppKit app flipped
to legacy too, ~2 s after launch.
Fix: none in code. System Settings > Appearance > Show scroll bars > When scrolling, or for this app only
`defaults write local.mboxviewer AppleShowScrollBars -string WhenScrolling`.
Rule: Check `preferredScrollerStyle` in a blank AppKit app before changing scroll code; never force a scroller style.

## Reader cards vanished in Light mode
Symptom: in Light mode the email cards, their white body and the attachment chips blended into the white page.
Cause: light tokens were white on white: 55 % white cards with a white edge, and a white hover.
Fix: light cards are a grey glass (`rgba(242,242,247,.78)`) with a dark 10 % edge; hover darkens (5 % black); the empty-body
note is #6e6e73 (4.5:1 on white).
Rule: In Light mode a surface and its edge differ from what sits behind and inside them; never a white edge or white hover.

## Chinese and Outlook mail showed garbled names and lost quotes
Symptom: a sender "王喆" in `gb2312` mail showed as "Íõ†´"; Outlook's "Don’t" (`iso-8859-1`) lost the apostrophe; an
attachment name split as `filename*0*=` / `filename*1*=` listed as "会" plus a raw `%E8…` name; a part with both `name=` and
`filename*=` listed twice.
Cause: charsets were read exactly as labelled, but mail software labels supersets with the narrow name (GBK as gb2312,
Windows-1252 as iso-8859-1); the index scanner read each RFC 2231 segment alone and added `name=` even beside a filename.
Fix: `MIME.supersets` maps labels to their superset as browsers do; the last fallback is Latin-1, which reads any bytes; the
scanner reads continued values once through `MIME.parseParams`; `name=` counts only in a part without a filename. Index
MBVIDX05, body index version 2. Fixture `Tests/Fixtures/charsets.mbox`.
Rule: Read a charset label as its WHATWG superset; never decode a parameter segment on its own.

## Snapshots showed the old flat look instead of Liquid Glass
Symptom: snapshot PNGs had a full-height flat sidebar and no glass, unlike the app the user runs on macOS 27.
Cause: `swift build` records the deployment target (14.0) as the SDK version, so macOS draws the pre-Liquid Glass look; build.sh
patched this but scripts/snap.sh did not. With the real SDK, a bare executable given a path argument got no window at all.
Fix: snap.sh patches the SDK with vtool, runs the binary from a small app bundle (`local.mboxviewer.snapshot`, fresh defaults)
and passes the fixture as `MBOXVIEWER_FIXTURE`; snapshot mode keeps real glass whenever `screencapture` works.
Rule: Every binary we look at (app or snapshot) records the real SDK version; check `vtool -show-build` when the look is off.

## Zooming out slid the email under the conversation header
Symptom: after ⌘- the first card's sender line and To/Cc sat under the floating subject header.
Cause: the header height (points) was written into the page as CSS pixels, and page zoom then shrank that padding.
Fix: the inset is divided by the page zoom; ⌘+ / ⌘- now change the app-wide text size (S-080).
Rule: Convert point sizes to CSS pixels through the page zoom before writing them into a zoomed web view.

## Previews showed "-->" and "&#160;" from Teams and Outlook mail
Symptom: rows previewed "--> --> Ciao ragazzi ma siete in ferie? &#160;&#160;&#160;…".
Cause: `MIME.stripTags` removed tags with `<[^>]+>`, which stops at the first `>` inside Outlook's conditional comments
(`<!--[if mso]>…<![endif]-->`), and decoded only six named entities, never numeric ones.
Fix: comments go first, then style/script/head/title, then tags; `MIME.decodeEntities` reads numeric and common named
entities; invisible spacers collapse. Body index version 3 re-reads message text once.
Rule: Strip HTML comments before tags, and decode numeric entities wherever HTML becomes text.

## Invitations read grey on white in Dark Mode
Symptom: Google Calendar and Teams invitations showed light grey text on the reader's white paper.
Cause: those emails ship `@media (prefers-color-scheme: dark)` rules and `color-scheme: light dark`; the reader's web view is
dark, so their rules lightened the text while the paper stayed white.
Fix: `DarkMode.lightOnly` (in `MIME.safeHTML`) switches off the sender's dark-mode media queries, `color-scheme` meta and
properties, and Outlook's `[data-ogsc]` rules. Fixture `Tests/Fixtures/darkcss.mbox`.
Rule: An email is drawn on our paper with our colours; never let its own Dark Mode CSS run.

## People page lagged (S-090)
- Symptom: scrolling People stuttered; clicking the Name header froze the app (103 s on 1,485 people).
- Cause: SwiftUI `Table` re-sorted all rows with `KeyPathComparator` on every body pass (each selection change)
  and built SwiftUI state per row while scrolling.
- Fix: `PeopleList` is an `NSTableView` with plain text cells; `People.sorted(by:ascending:)` compares folded keys.
  Measure with `MBOXVIEWER_PEOPLE_TEST=1` (stalls only). The probe saves column prefs in the app's domain:
  delete the `NSTableView * PeopleTable` keys after running it on the real app.

## ARCHITECTURE.md committed empty (found in the M14 check-in)
- Symptom: `ARCHITECTURE.md` was 0 bytes in HEAD since the M13 check-in (25c46b6).
- Cause: the file was rewritten from a tool result that came back condensed or empty, and the commit didn't show it.
- Fix: restored from 25c46b6~1, then updated for M11–M14.
Rule: before committing a doc rewrite, check `git diff --stat`: a doc losing all its lines is a bug, not an edit.

## Header narrower than the cards on short threads (S-091)
- Symptom: with scroll bars always shown, a thread too short to scroll had its header end ~8 pt before the cards.
- Cause: the SwiftUI header always reserves the legacy scroller's width (S-078); the web page only took that width once it scrolled.
- Fix: `html{scrollbar-gutter:stable}` in the reader page, so the page reserves the same width whether or not it scrolls.
Rule: when native chrome sits over a web view, reserve scroller space the same way on both sides, scrolling or not.

## Previews still showed `&#160;` on Teams emails (S-092)
- Symptom: after S-082, Teams notifications still previewed as "altro &#160; &#160; &#160;…".
- Cause: Teams writes `&#160;` + U+200C. A joiner after `;` makes `;\u{200C}` one Swift Character, so
  `firstIndex(of: ";")` never matched and the entity stayed.
- Fix: `MIME.decodeEntities` scans `unicodeScalars`. Body index version 4 so search sees the decoded text.
Rule: parse markup by Unicode scalars or UTF-8, never by Character: joiners and combining marks merge with ASCII delimiters.

## Body index builds collided (found with S-092)
- Symptom: the first `swift test` after a body index version bump failed `searchUsesGmailQueriesAndBodyText`.
- Cause: every build wrote `<base>.body.tmp`; two builds at once (CLI tests in parallel, or app and `mbox`) truncated
  or moved each other's file.
- Fix: a unique temp file per build, then `rename(2)` over the old index (atomic).
Rule: a cache file several processes may write gets a unique temp name and an atomic rename.

## Reader shrank to 700 px on a Facebook alert (S-094)
- Symptom: "New Developer Alert for MyMercato" drew its cards and background in the left half of the reader.
- Cause: the email has a second `<body style="max-width:700px;margin:0 auto">` after a table. The HTML parser merges a
  stray `<body>`'s attributes onto the page's own body; the reader CSS overrode width and margin but not max-width.
- Fix: the reader's `html,body` also force `max-width:none`, `display:block`, `position:static`, `float:none`,
  `transform:none`; print/PDF force width, max-width, margin, padding. Tags stay: dropping `<body>` would lose the body
  class that 1,069 emails' CSS needs.
Rule: an email's `<html>`/`<body>` attributes land on the page root; pin every page layout property there with `!important`.

## Attachments header cut off in a half-screen window (S-113)
Symptom: at half-screen width the Attachments title read "ttachments" and the kind picker was clipped on the leading edge.
Cause: the header row held a `.fixedSize()` segmented picker, a Spacer and Save All; its minimum width passed the pane's, so
SwiftUI centred the too-wide row and it spilled past both edges.
Fix: Save moved beside the title; the picker sits on its own row in `ViewThatFits` (segmented, else a menu).
Rule: a row with `.fixedSize()` children in a resizable pane needs a `ViewThatFits` fallback; check it at the window's minimum width.

## All Messages ignored after the Attachments page (S-114)
Symptom: with a file selected in Attachments, clicking All Messages or a label in the sidebar kept the gallery.
Cause: `selectedLabel`/`selectedYear` reset `showPeople`, which only leaves People; the Attachments page (added later as
`page = .attachments`) was never left.
Fix: both set `page = .mail`.
Rule: when a Bool page flag becomes an enum, replace every `flag = false` with the enum's default case.

## Gallery click felt slow (S-115)
Symptom: clicking a file in Attachments took about half a second to select it.
Cause: `.onTapGesture(count: 2)` before `.onTapGesture` makes SwiftUI wait the double-click interval before firing the single tap.
Fix: one tap gesture; `NSApp.currentEvent?.clickCount == 2` opens Quick Look.
Rule: never stack a count-2 tap gesture over a single tap on something people click to select; read `clickCount` instead.

## Quick Find opened an email the list didn't show (S-119)
Symptom: picking an email in ⌘K selected it and showed the preview, but the message list stayed where it was.
Cause: the list mirrors `model.selection` (NSTableView `selectRowIndexes`, SwiftUI `List(selection:)`), and neither scrolls.
Fix: the table calls `scrollRowToVisible` after a model-driven selection; the two-line list `scrollTo`s the single selected id.
Rule: when code (not a click) sets a list's selection, scroll the row into view in the same place.

## S-132 Toolbar buttons were tall narrow pills
Symptom: on macOS 26+ the toolbar's glass buttons (even the system sidebar toggle) drew as tall ovals, not circles.
Cause: `.controlSize(TextSize.controlSize(step))` sat on the NavigationSplitView, after `.toolbar`, so the toolbar and
the split view's own sidebar toggle took `.regular` — narrower than the toolbar's default — while keeping its height.
Fix: put the text size (`scaledFont`, `controlSize`) on the sidebar and detail columns, not on the split view.
Rule: never set controlSize or fonts on the view that owns the window toolbar; set them on the columns inside it.

## Quick Find's email sat at the list's edge, partly hidden (S-134)
Symptom: after picking an email in ⌘K the row was selected, but the list stopped with it at the bottom edge, cut off.
Cause: S-119 scrolled the least (`scrollRowToVisible`, `scrollTo(id)` with no anchor), and the snapshot check counted
any overlap with `visibleRect` (which includes the part under the header) as visible.
Fix: `AppModel.listReveal` names the opened row; the table and the two-line list center it once, then clear it. The
check logs where the row sits (0.54 now, 0.96 before).
Rule: check "in view" by position in the visible list, not by overlap with `visibleRect`.

## People: Return showed the person picked before
Symptom: on People, picking a person with the arrows and Return filtered by the person picked the time before.
Cause: not reproduced on the fixture (the snapshot check passes before and after). Return is the detail pane's default
button, whose action captured the person when the pane was drawn; a button drawn for an earlier person (a pane kept
from before Show Messages, or one not yet redrawn) shows that one.
Fix: Show Messages reads the selected person from the model when pressed. The `people` snapshot clicks, presses ↓ and
Return with real key events and checks the search names the selected person.
Rule: a default or shortcut button acts on the model's current state at press time, never on values captured in body.

## Settings › Appearance opened with a row ringed
Symptom: choosing Appearance in the Settings sidebar ringed the System/Light/Dark row, with nothing searched.
Cause: S-151 named the new page `appearance`, the id the System/Light/Dark setting already had. `SettingsView.open`
looks the id up among settings first, so the sidebar click opened the page as a search result and rang that row.
Fix: the setting's id is now `lightDark`; no page id equals a setting id.
Rule: a Settings page id is never also a setting id (the sidebar and search share one selection).

## Attachments in the sidebar looked disabled during a search
Symptom: with a search typed, the Attachments row in the sidebar was dimmed until clicked.
Cause: during a search the sidebar dims rows with 0 matches. The Attachments count is the gallery's size, 0 until the
page is first opened and the list loads; People's count is a total too, not a search count.
Fix: the People and Attachments rows never dim; other rows still dim when the search finds nothing in them.
Then: the count itself only appeared after a visit. With the gallery on, its list now loads (from cache after the first
build) when the mailbox opens and when the setting is turned on, so the row shows its number from the start.
Rule: only rows whose count is a search count dim during a search.

## Replacing a file on export could lose it
Symptom: exporting over an existing file and then cancelling, or running out of disk, left neither the old file nor a new one.
Exporting over the open mailbox replaced the archive with the exported part.
Cause: the old file was deleted before the new one was written.
Fix: `Exporter.replacing` writes beside the target and swaps at the end; it refuses the mailbox being read.
Rule: never delete the user's file before its replacement is complete.

## Photos stayed unsearchable after Vision failed once
Symptom: words in some photos were never found, however often the mailbox was opened.
Cause: `try?` turned a Vision error into "no text", and the index was saved as complete. Vision can fail when two programs of the
same name compile its models into `~/Library/Caches/<program>` at once.
Fix: errors end the build before the batch is saved, and the next one reads it again. A photo that fails while a test picture
works counts as unreadable, so it can't block the rest.
Rule: a failed read is never cached as an empty result.

## Maildir copies filled the disk and stayed after Delete Index
Cause: counting messages resolved every Maildir in the folder, which copies it; cleanup didn't know the `Maildir` folder.
Fix: counts, sizes and deletes use `Maildir.savedCopy`; the copy goes with its index and after 90 days unused.
Rule: whatever the app writes to the index folder needs its line in `prune` and in both `delete` functions.

## Check senders online showed another mailbox's result
Cause: results were cached by message id, and ids start at 0 in every mailbox.
Fix: `MessageKey` (file, offset, length).
Rule: a cache shared by mailboxes never uses a bare message id.

## A picture used many times made the email's page huge
Cause: only pictures the HTML does not refer to counted towards the 40 MB limit, and each use puts the whole picture in again.
Fix: every use counts; a picture left out is listed as an attachment (`ParsedMessage.inlined`).
Rule: whatever the page leaves out must still be reachable from a chip.

## An AI summary could show under another mailbox's email
Cause: summaries were cached by message id and `reset()` did not clear them.
Fix: `reset()` stops the running summary and empties the cache; a cancelled one never writes its result.
Rule: new per-mailbox state in `AppModel` is cleared in `reset()`.

## Unreadable saved searches or people merges were lost at the next save
Cause: a list that can't be decoded reads as empty, and saving wrote that over it.
Fix: the unreadable data is set aside first (`people-unreadable-*.json`, `savedSearchesUnreadable`).
Rule: before writing over data the user made, check that it could be read.

## Emails stayed in Spotlight after Delete Index
Cause: only the index files were deleted. Deleting a Spotlight group also deletes groups whose name continues it after a
period, so `/m/Archive` would have taken `/m/Archive.2024` along.
Fix: `SpotlightIndexer.removeDeleted` compares what was added with `paths.json`; group names have no periods.
Rule: a Spotlight domain identifier never contains a raw path.

## Mailboxes opened at the same moment could drop each other's index entry
Cause: `paths.json` was read, changed and written back with no lock.
Fix: `IndexStore.manifestLock` is held for the whole change.
Rule: code that writes `paths.json` takes `manifestLock` before it reads it.

## A PDF exported to a full disk cost the old file and said "Exported"
Symptom: replacing a PDF when the disk was full left 4 KB of a broken PDF in its place, with no error.
Cause: `CGContext(url:)` empties the file first and reports no write errors; the fix for the other exports missed the PDF.
Fix: `PDFExport.compose` makes the PDF in memory and writes it atomically. `scripts/snap.sh export` checks every kind of file.
Rule: never let Core Graphics write to the user's file; write its data with a call that throws.

## Delete Index named one mailbox and deleted a whole folder's indexes
Symptom: with a folder of mailboxes open, the alert asked about the one shown, then every index of the folder went.
Cause: the folder is one row in the sidebar, titled with the mailbox it shows, and the alert used that title.
Fix: for a folder the alert says how many mailboxes and names the folder (`Workspace.deleteIndex`; `scripts/snap.sh delete-index`).
Rule: an alert names everything its button deletes.
