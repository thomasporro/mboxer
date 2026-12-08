# Mboxer

A fast, read-only Mac app for reading and searching old email archives (.mbox, Gmail Takeout, Apple Mail, Thunderbird), for one person with years of exported mail.

Store subtitle and web title: **Mboxer: MBOX viewer for Mac**. The page description names Gmail Takeout, Apple Mail and Thunderbird.

## Name (2026-12-08)
Was MboxViewer. Renamed because the app now does much more than view one file, and because "MBOX Viewer" is taken by several Mac App Store apps, so a search for it never finds this one.
Mboxer contains "mbox", the word people search for, and no other app uses it (web search, 2026-12-08). It goes with the `mbox` CLI, which keeps its name.
Bundle id: `local.mboxer` (was `local.mboxviewer`).

## Replaces
Importing an export into Apple Mail or Thunderbird just to read it.

## Main jobs
1. Open a big mailbox, or a folder of them, and read it like one archive.
2. Search it the way Gmail does, from the app, Quick Find, Spotlight or Quick Look.
3. Get mail out: export, PDF, attachments, and the `mbox` CLI and MCP server for agents.

## Data
- Mailbox: source file or folder, kind (Gmail, Apple Mail, Thunderbird), index
- Message: headers, labels, flags, body, attachments
- Saved search: name, query

## Shape
A window with a sidebar, list and reader, macOS 14 or later. Local data. Works offline. No accounts. The file is never changed.

## System hooks
Spotlight, Quick Look extension, Finder Open With, `mbox` CLI and MCP.

## Reference
Gmail (search syntax), Apple Mail (layout).

## Look
Native, with the Mac's own accent color. Tokens in `design/DESIGN-SYSTEM.md`.

## Not in version one
- Sending or replying to mail
- IMAP or live accounts
- Changing the mbox file
