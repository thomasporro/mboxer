# MboxViewer: build brief

Build a native macOS SwiftUI app, **MboxViewer**, and package it as `MboxViewer.dmg`. Project folder: /Users/tporro-w/personal/workspace/mbox-viewer. Swift 6.4 and Xcode 27.1 are installed; `hdiutil` is available. No web server, no accounts, no network.

## Functions (version 1)
- Open an mbox: file dialog or drag-and-drop. Read-only; never modify the file.
- Fast indexing: first open scans the file once (byte offsets per message) and saves an index next to the app's support dir; later opens are instant. Must handle a 3.9 GB file with about 21,000 messages without loading it all into memory (memory-map or stream).
- Message list: date, sender, subject, labels; sorted by date; total count.
- Search: sender, subject, body text.
- Label sidebar: Gmail labels from the `X-Gmail-Labels` header with counts. Labels can be RFC 2047 encoded and folded across lines (for example `=?UTF-8?Q?Posta_in_arrivo` or labels with a \r\n inside); decode and unfold them.
- Reader: headers, plain text or HTML. Block remote images in HTML.
- Attachments: list; save one or all to a folder.
- Export: save selected messages as .eml files, one per message.
- Show how many messages failed to parse.

## Not in version 1
Sending, replying, editing, threading, upload to Outlook, PST export.

## Test file
`~/Downloads/Tutti i messaggi compresi Spam e Cestino-002.mbox` (3.9 GB, 21,181 messages, Gmail Takeout, Italian labels). Do not copy it into the project, and do not commit it. Treat its contents as private; do not print message bodies in logs.

## Packaging
Build a release .app (Swift Package or Xcode project, your call; prefer what builds from the command line), then create `MboxViewer.dmg` with hdiutil containing the app and an Applications symlink. The DMG is unsigned (ad-hoc sign with `codesign -s -`). Add a short README with the Gatekeeper note: right-click the app, choose Open.

## Done when
The app builds, opens the test mbox, shows 21,181 messages (or reports the exact parse-failure count), search and label filter work, one message exports as a valid .eml, and the DMG mounts and contains the app. Report what you verified and what you did not.
