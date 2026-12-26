<div align="center">

<img src="docs/assets/icon.png" alt="Mboxer app icon" width="112" height="112" />

# Mboxer

**A fast, read-only mbox viewer for Mac, with an agent CLI for large email archives.**  
Gmail Takeout · Apple Mail · Thunderbird · Maildir · Standard `.mbox`

[![CI](https://github.com/thomasporro/mboxer/actions/workflows/ci.yml/badge.svg?event=pull_request)](https://github.com/thomasporro/mboxer/actions/workflows/ci.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B%20(Apple%20Silicon%20%26%20Intel)-5856D6?logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
[![License: MIT](https://img.shields.io/badge/License-MIT-34C759.svg)](LICENSE)

[Install](#install) · [Tour](#tour) · [Features](#features) · [Agent CLI & MCP](#command-line-for-agents-mbox) · [Building](#building) · [Contributing](#contributing)

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hero-dark.webp" />
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/hero-light.webp" />
  <img src="docs/assets/hero-light.webp" alt="Mboxer main window showing sidebar, left-column message list, and threaded conversation cards" width="100%" />
</picture>

</div>

<br />

Mboxer opens `.mbox` files and multi-gigabyte email archives on your Mac straight from disk, without importing them into Apple Mail or Thunderbird. It never modifies your archive, works offline, and ships with a token-efficient CLI and MCP server for AI agents.

- **Read-only & offline by default** — Your archives stay untouched. HTML scripts and remote images are blocked unless you choose to load them.
- **Built for gigabytes** — Memory-mapped scanning and an on-disk index open a cached 3.9 GB (21,000+ messages) Gmail Takeout in ~0.34 s.
- **Native macOS experience** — Built with SwiftUI and AppKit for macOS 14+, with Liquid Glass on macOS 26, Finder Quick Look previews, Spotlight indexing, and on-device Apple Intelligence.
- **Ready for AI agents** — The bundled `mbox` CLI and MCP server let Claude Code, Claude Desktop, Codex, and scripts search and read mail using minimal tokens.

---

## Install

### Homebrew (recommended)

```sh
brew install --cask thomasporro/tap/mboxer
```

This installs `Mboxer.app` into `/Applications`, links the `mbox` command line into your `PATH`, and clears macOS download quarantine automatically.

### Direct download

Download `Mboxer.dmg` from [Releases](https://github.com/thomasporro/mboxer/releases) and drag `Mboxer.app` to Applications.

> [!NOTE]
> **First launch from DMG (unsigned app):** Mboxer is free, open source, and not signed with an Apple Developer ID or notarized. The Homebrew cask clears download quarantine for you. If you installed from `Mboxer.dmg`, macOS will block the first double-click — **right-click `Mboxer.app`, choose Open, then click Open**, or run:
> ```sh
> xattr -dr com.apple.quarantine /Applications/Mboxer.app
> ```
> If macOS still blocks it, open **System Settings › Privacy & Security** and click **Open Anyway**.

### Updates

Mboxer asks once whether to check GitHub for new versions; change it in **Settings › General**, or choose **Mboxer › Check for Updates…**. Version 1.0.0 has no updater: install the next version by hand or with `brew upgrade --cask mboxer`.

---

## Tour

<table>
  <tr>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/quick-find-dark.webp" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/quick-find-light.webp" />
        <img src="docs/assets/quick-find-light.webp" alt="Quick Find overlay (⌘K)" />
      </picture>
      <br />
      <strong>Quick Find (⌘K)</strong><br />
      <sub>Instant search across messages, threads, and people — or ask Apple Intelligence on macOS 26.</sub>
    </td>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/search-dark.webp" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/search-light.webp" />
        <img src="docs/assets/search-light.webp" alt="Gmail-style search with filter chips, sidebar counts, and reader highlights" />
      </picture>
      <br />
      <strong>Gmail-Style Search &amp; Saved Searches</strong><br />
      <sub>Filter chips, per-label match badges, saved searches in the sidebar, and body highlights.</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/trust-dark.webp" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/trust-light.webp" />
        <img src="docs/assets/trust-light.webp" alt="Sender verification badges (SPF, DKIM, DMARC) and delivery route hops" />
      </picture>
      <br />
      <strong>Sender Verification &amp; Delivery Route</strong><br />
      <sub>Inspect SPF, DKIM, and DMARC verdicts, every <code>Received</code> server hop, and optional online DNS re-checks.</sub>
    </td>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/gallery-dark.webp" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/gallery-light.webp" />
        <img src="docs/assets/gallery-light.webp" alt="Attachments gallery grid with instant message preview" />
      </picture>
      <br />
      <strong>Attachments Gallery &amp; On-Device OCR</strong><br />
      <sub>Browse photos, PDFs, and files in one deduplicated grid with Quick Look, batch save, and searchable image text.</sub>
    </td>
  </tr>
  <tr>
    <td colspan="2" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/statistics-dark.webp" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/statistics-light.webp" />
        <img src="docs/assets/statistics-light.webp" alt="Statistics page with a summary card and ranked cards for top senders, recipients, domains, mailing lists, and mail apps" />
      </picture>
      <br />
      <strong>Mailbox Statistics (⇧⌘S)</strong><br />
      <sub>See who and what fills a mailbox: top senders, the people you write to, domains, mailing lists, and mail apps. Click any row to search for it.</sub>
    </td>
  </tr>
</table>

---

## Features

### Supported Archives

| Source | How to open | Metadata preserved |
| :--- | :--- | :--- |
| **Gmail Takeout (`.mbox`, `.zip`, `.tgz`)** | Double-click, drag onto the window, or **File › Open…** (`⌘O`) | `X-Gmail-Labels` (Mailboxes, Categories, coloured Labels), threads |
| **Apple Mail (`Name.mbox` folder)** | Double-click, Finder **Open With**, or drag onto the window | Source detection, read/flagged status, folders of mailboxes |
| **Thunderbird (`Inbox`, no extension)** | **File › Open…** (`⌘O`) or open a folder of mailboxes | `X-Mozilla-Status` (read, starred, deleted), Thunderbird tags |
| **Maildir (`cur`/`new` folder: mutt, Dovecot, mbsync)** | **File › Open…** (`⌘O`) or drag the folder; `.Sent`-style subfolders open as mailboxes | File-name flags (read, starred, deleted); copied once into the index folder, again when files change |
| **Standard `.mbox` & other mail apps** | Double-click, drag, or **File › Open…** (`⌘O`) | `Status:` headers; uncompacted deleted mail stays under **Deleted** |

- The first open scans the file once and saves a binary index in `~/Library/Application Support/Mboxer/Indexes`; subsequent opens of the unchanged file are near-instant.
- A background body-search index (~100 MB for a 4 GB mailbox) and attachment-text index make full-text queries instant across tens of thousands of messages.
- The last opened mailbox reopens automatically at launch, and the status bar reports any messages that failed to parse.

### Search, Quick Find & OCR

- **Search (`⌘F`)** matches sender, recipients, subject, attachment filenames, message bodies, document text (PDF, Word, RTF, CSV, plain text), and text inside photos and scanned PDFs via on-device **Vision OCR** (toggles in **Settings › Attachments**).
- **Quick Find (`⌘K`)** turns plain words into filters, lets you pick people with `@name`, jumps straight to messages or conversations, and highlights matched terms in the reader.
- **Filter chips & Search Options** — Click the quick filter chips above the list (*From*, *Any Time*, *Has attachment*, *Unread*, *Starred*, *Important*) or the `⚙︎` button for Gmail's search form.
- **Saved Searches (`⌘S`)** — Save frequent queries to the sidebar with live counts.

<details>
<summary><strong>Supported Gmail-style search operators</strong></summary>

<br />

| Operator | Example | Matches |
| :--- | :--- | :--- |
| `from:` `to:` `cc:` | `from:anna to:team` | Sender or recipient name / address |
| `person:` | `person:anna` | Every address grouped under that person |
| `subject:` | `subject:invoice` | Subject line |
| `label:` `category:` | `label:Work category:updates` | Gmail label or category |
| `in:` | `in:inbox` `in:sent` `in:trash` | Mailbox / folder |
| `is:` | `is:unread` `is:starred` `is:important` | Read, starred, or important state |
| `has:attachment` | `has:attachment` | Messages with attachments |
| `filename:` | `filename:pdf` | Attachment name or extension |
| `list:` | `list:offers.amazon.it` | Mailing list (its List-Id), as the Statistics page and `mbox stats --by list` show it |
| `type:` | `type:pdf` `type:document` `type:spreadsheet` `type:presentation` `type:text` | Document type attached |
| `larger:` `smaller:` | `larger:5M smaller:50M` | Message size |
| `after:` `before:` | `after:2024/01/31 before:2025/01/01` | Date range |
| `older_than:` `newer_than:` | `older_than:1y newer_than:7d` | Relative date (`d`, `m`, `y`) |
| `"…"` `-word` `OR` | `"kitchen quote" -draft OR final` | Exact phrase, exclusion, boolean OR |

</details>

### Reader, Conversations & Trust

- **Conversations** (**Settings › Reading › Show: Conversations**) groups Gmail threads with a message count and displays every email as an expandable glass card, with quoted history neatly folded behind `•••`.
- **Rich email rendering** — Toggle HTML or plain text, dark backgrounds for simple emails in Dark Mode, two-line list previews, and side-by-side or stacked reader layouts (**Settings › Reading**).
- **Complex mail handled natively** — Inline images and animated GIFs, forwarded messages (`message/rfc822`) as inset cards, calendar invitations (`.ics`) as event cards, Outlook `winmail.dat` (TNEF) unpacked as normal attachments, S/MIME and PGP signature badges, and encrypted-email notices.
- **Sender verification & route** — Click a sender's status badge to inspect `SPF`, `DKIM`, and `DMARC` results recorded on arrival, trace every `Received` hop with delays and TLS indicators, or optionally enable **Settings › Privacy › Check senders online** (off by default) to re-verify DKIM keys and DMARC policies via DNS.
- **Privacy controls** — Remote images are blocked until you click **Load Remote Images** (or opt in globally in **Settings › Privacy**). Optional sender pictures (Gravatar / BIMI logos) are off by default and cached locally in `~/Library/Caches/Mboxer/Avatars`.

### People, Statistics, Attachments & Export

- **People** — Lists everyone in the mailbox with sent/received counts and a per-year activity chart. Multiple email addresses for the same person are grouped automatically, with split, merge, and undo support.
- **Statistics (`⇧⌘S`)** — Open from the toolbar (or **View › Show Statistics**) for a summary of emails, people, domains, and mailing lists, plus ranked cards for *Top Senders*, *You Write To*, *Domains*, *Mailing Lists* (`List-Id`), and *Mail Apps* (`X-Mailer` / `User-Agent`). The numbers follow the current search, year, and person; click a row to search for it (`from:`, `to:`, `list:`). `mbox stats --by domain|list|app` prints the same rankings.
- **Attachments Gallery** — A deduplicated visual grid of photos, documents, and other files across the mailbox, including photos and documents packed inside `.zip` attachments (read in memory, never unpacked to disk). Navigate with arrow keys, preview with **Quick Look** (`Space`), and save one or all files.
- **Export (`⇧⌘E`)** — Export single messages, full conversations, or multi-selections as `.eml`, `.mbox`, or paginated `.pdf` files. Large exports run in the background with progress and cancel support.

### On-Device Intelligence & Native macOS

- **Apple Intelligence (macOS 26)** — Summarise long conversations or ask questions across your archive or a single thread with inline citations, running 100% on-device via `FoundationModels` (can be turned off in **Settings › General**).
- **System integrations** — Finder **Quick Look** preview extension for `.mbox` files, **Spotlight** indexing, and custom `mboxer://` deep links.
- **Themes, Dock icon & shortcuts** — Choose from 7 themes (*System*, *Paper*, *Midnight*, *Nord*, *Solarized*, *Forest*, *Rose*) in light and dark mode, pick a Dock icon colour, and remap keyboard shortcuts in **Settings › Shortcuts**.
- **Languages** — English and Italian (*Italiano*), following your Mac's language settings or overridden per-app in **Settings › General › Language**. More translations are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md#translating).

---

## Command line for agents (`mbox`)

`mbox` lets Claude Code, Claude Desktop, Codex, or shell scripts query your mailboxes in very few tokens. It shares Mboxer's cached indexes, never modifies a mailbox, and opens Gmail Takeout `.zip`/`.tgz` archives directly.

```sh
scripts/install-cli.sh                              # links ~/.local/bin/mbox (Homebrew already links it)
mbox help                                           # every command, one line each
mbox search from:anna has:attachment --limit 5      # Gmail-style search, compact TSV output
mbox show 1832                                      # headers + clean body (quotes & long links trimmed)
mbox thread 1832                                    # full conversation, oldest first
mbox files invoice --kind document                  # list attachments across the archive
mbox att 1832 1                                     # extract text from PDF, Word, text, or OCR photos
mbox trust 1832                                     # SPF/DKIM/DMARC verdict and delivery hops
mbox open 1832                                      # jump straight to that message in Mboxer.app
```

By default, `mbox` reads the mailbox last opened in the app; pass `--box <path or name>` or set `MBOX` to target another archive.

### MCP server & agent skill

- **Claude Code / Claude Desktop (MCP):**
  ```sh
  claude mcp add --scope user mbox -- /Applications/Mboxer.app/Contents/Helpers/mbox mcp
  ```
- **Agent skill:** Agents learn every `mbox` command from [`.agents/skills/mbox/SKILL.md`](.agents/skills/mbox/SKILL.md) (copy it to `~/.claude/skills/mbox/` to make it available from any folder).

<details>
<summary><strong>All <code>mbox</code> commands</strong></summary>

<br />

| Group | Commands |
| :--- | :--- |
| **Find** | `search`, `count`, `stats`, `labels`, `people`, `info`, `boxes` |
| **Read** | `show`, `thread`, `atts`, `att` (PDF/Word/text/OCR), `links`, `headers`, `raw`, `events` |
| **Inspect & Indexes** | `files`, `trust`, `indexes`, `indexes rm` |
| **Export & App** | `save`, `export` (`.eml` or `.mbox`), `saved list\|add\|rename\|rm\|run`, `open`, `mcp` |

</details>

---

## Building

Requires **Xcode 27.1 or later** (Xcode 26.6 does not compile it), and `python3` and a network connection for the DMG that `build.sh` makes. The built app runs on **macOS 14 and later** (Apple Silicon and Intel). There is no `.xcodeproj` — everything builds from the command line via Swift Package Manager.

```sh
./build.sh                                          # -> dist/Mboxer.app (universal) and dist/Mboxer.dmg
swift test                                          # unit tests (MboxCore and MboxCLI)
scripts/snap.sh                                     # light & dark window snapshots to .build/shots
tools/grid-lint.sh                                  # verify 4 pt spacing grid
tools/strings.sh                                    # check localization completeness
swift run -c release mboxcheck <file.mbox>          # fast CLI check: counts only, no bodies
swift run -c release mbox --box <file.mbox> help    # run the agent CLI without installing
```

- **Architecture:** See [ARCHITECTURE.md](ARCHITECTURE.md) for how `MboxCore`, `Mboxer`, `MboxCLI`, and `MboxQuickLook` fit together.
- **App Icon:** Source lives in [`Icon/AppIcon.icon`](Icon/AppIcon.icon) (Icon Composer format with SVG layers). `tools/make_icon.sh` compiles it to `Resources/Assets.car` and `Resources/AppIcon.icns` (`build.sh` runs it automatically when changed); `tools/icon_review.sh` renders every look into a contact sheet; `tools/icon_variants.sh` generates the Dock colour variants in `Resources/AppIconVariants`.

---

## Contributing

Bug reports, feature ideas, pull requests, and translations are all welcome:

- Build, test, snapshot, localization, and release steps: [CONTRIBUTING.md](CONTRIBUTING.md)
- Homebrew tap & cask publishing: [packaging/homebrew/README.md](packaging/homebrew/README.md)
- Security & privacy policy: [SECURITY.md](SECURITY.md)

## License

MIT — see [LICENSE](LICENSE). Bundled third-party notices: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
