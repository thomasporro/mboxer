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

## Installing (unsigned app)

The app is ad-hoc signed, not notarized. The first time, Gatekeeper will refuse a double-click:
**right-click the app (or Control-click), choose Open, then Open again** in the dialog.
If macOS still blocks it, open System Settings › Privacy & Security and click **Open Anyway**.

## Building

```sh
./build.sh          # -> dist/MboxViewer.app (universal) and dist/MboxViewer.dmg
swift test          # parser and index tests
swift run -c release mboxcheck <file.mbox> --labels   # CLI check: counts only, no bodies
```

Icon: `swift scripts/make-icon.swift <dir>.iconset && iconutil -c icns <dir>.iconset -o Resources/AppIcon.icns`.
