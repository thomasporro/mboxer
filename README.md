# MboxViewer

Read-only viewer for large mbox files: Gmail Takeout, Apple Mail exports, Thunderbird folders and other mail apps.
macOS 14 or later, Apple silicon and Intel.

- Open an `.mbox` by double-clicking it in Finder, with **File › Open…** (⌘O), or by dragging it onto the window.
  An Apple Mail export (a `Name.mbox` folder) opens the same way, or with Finder's Open With; a Thunderbird folder file
  (`Inbox`, no extension) opens with File › Open. The window subtitle says where the mailbox came from ("From Gmail").
  The file is never modified. The last mailbox reopens at launch.
- The first open scans the file once and saves an index in
  `~/Library/Application Support/MboxViewer/Indexes`; later opens of the same unchanged file are instant.
  A body-search index (about 100 MB for a 4 GB mailbox) is built in the background the first time.
- Sidebar: Gmail labels (`X-Gmail-Labels`) or Thunderbird tags with counts; read, starred and deleted state from Thunderbird
  (`X-Mozilla-Status`) and other mail apps (`Status:`). Messages deleted there but not compacted are under Deleted, not All Messages.
- Search (centre of the title bar, ⌘F) works like Gmail: words match sender, recipients, subject, attachment names and
  message text; `"exact phrase"`, `-exclude`, `OR`, and `from:` `to:` `cc:` `subject:` `label:` `category:` `in:inbox|sent|trash…`
  `is:unread|read|starred|important` `has:attachment` `filename:pdf` `larger:5M` `smaller:` `after:2024/01/31` `before:`
  `older_than:1y` `newer_than:7d`. The ⚙︎ button opens Gmail's search options form; quick filter chips above the list
  (From, time, Has attachment, Unread, Starred, Important) edit the same query. While searching, sidebar badges show
  match counts per label, matched words highlight in the reader body, and **Save Search…** (⌘S) saves frequent queries
  under **Saved Searches** in the sidebar.
- Sort with the menu above the list (or click a column header in the table). Sender names and short dates (time today, weekday
  this week) keep the list readable; Gmail's built-in labels are hidden from rows, your own labels show as coloured tags.
- Sidebar: Mailboxes (Inbox, Sent, Starred…), Categories and your Labels, each with counts.
- **Settings** (⌘,): show emails formatted (HTML) or as plain text, two-line rows with a text preview, reader beside the list instead of below,
  dark background for simple emails in Dark Mode, always load remote images, load sender pictures (Gravatar, else the company logo published via BIMI; off by default, cached in ~/Library/Caches/MboxViewer/Avatars).
- **Settings › List shows: One row per conversation** shows one row per Gmail thread with its message count; selecting
  one shows every email as its own card (newest on top and open; click a card to open or close it).
  Quoted history inside each email is folded behind •••. Single emails use the same glass card.
  To/Cc/Bcc show names ("and 12 others"); click the line to see every recipient with their address. Export takes the whole conversation.
- Reader shows headers (recipient names; hover for full addresses), HTML (scripts blocked; remote images
  blocked until you click **Load Remote Images** for that message, or turn on **Settings › Always load remote images**) or plain text, pictures (including animated GIFs, inline or attached), forwarded emails (`message/rfc822`) as inline inset cards, calendar invitations (`.ics`) as event cards, Outlook `winmail.dat` files unpacked as ordinary attachments, digital signature badges (S/MIME and PGP), encrypted-email notices, and attachments: click one for Quick Look, use its arrow to save, or **Save All…**.
- Use the export button in the reader header for the open message or conversation, or select messages and use **Export Selected** (⇧⌘E) to save one .eml per message; large exports run in the
  background with progress and a Cancel button.
- The status bar shows how many messages failed to parse.

## Command line for agents (`mbox`)

`mbox` lets Claude Code, Codex or a script read your mailboxes with few tokens: search with the same Gmail-style queries,
read messages and conversations without quoted history, read attachment text (PDF, Word, text), count, list people and
invitations, export, and manage saved searches. It never changes a mailbox and uses the app's indexes.

```sh
scripts/install-cli.sh          # links ~/.local/bin/mbox to MboxViewer.app/Contents/Helpers/mbox
mbox help                       # every command, one line each
mbox search from:anna has:attachment --limit 5
mbox show 1832                  # short headers + text; quoted history and long links cut
mbox open 1832                  # show that message in the app
```

It reads the mailbox last opened in the app unless you pass `--box <path or name>` or set `MBOX`. Agents learn it from
`.agents/skills/mbox/SKILL.md` (copy it to `~/.claude/skills/mbox/` to use it from any folder). For Claude Desktop:
`claude mcp add --scope user mbox -- /Applications/MboxViewer.app/Contents/Helpers/mbox mcp`.

## Installing (unsigned app)

The app is ad-hoc signed, not notarized. The first time, Gatekeeper will refuse a double-click:
**right-click the app (or Control-click), choose Open, then Open again** in the dialog.
If macOS still blocks it, open System Settings › Privacy & Security and click **Open Anyway**.

## Building

```sh
./build.sh          # -> dist/MboxViewer.app (universal) and dist/MboxViewer.dmg
swift test          # parser and index tests
swift run -c release mboxcheck <file.mbox> --labels   # CLI check: counts only, no bodies
swift run -c release mbox --box <file.mbox> help       # the agent CLI without installing
```

Icon: `Icon/AppIcon.icon` (Icon Composer file, SVG layers). `tools/make_icon.sh` compiles it to `Resources/Assets.car` and `Resources/AppIcon.icns` (`build.sh` runs it when the icon changed); `tools/icon_review.sh` renders every look into one contact sheet. `tools/icon_variants.sh` renders the Dock colours picked in Settings › General into `Resources/AppIconVariants`.
