---
name: mbox
description: Read the user's email archives (.mbox, Gmail Takeout, Apple Mail, Thunderbird, Maildir) from the shell with `mbox`, the Mboxer command line: search, read messages and threads, attachment text (OCR for photos and scans), every attachment, sender checks, counts, people, invitations, export, saved searches. Use when the user asks about old mail or names Mboxer.
---

# mbox

`mbox` reads mailboxes; it never changes them. Output is cut to save tokens: tab-separated rows, short dates,
quoted history and signatures cut, long links as `[n host]`. A note in `[ ]` says how to get more.

## Rules

- Mailbox: the one last opened in Mboxer, else `$MBOX`; another with `--box <path|name>` (names: `mbox boxes`).
  A Google Takeout `.zip`/`.tgz` works too: it is unpacked once (shared with the app).
- Ids are numbers from `search`. They stay valid while the file is unchanged.
- Read the least: `search` or `count` first, `show` only the ids you need (several at once: `mbox show 12 15`).
- Exit 0 ok, 1 error, 2 usage, 3 not found; the message says what to run next.
- `saved rm` and `indexes rm` only report until `--yes`: ask the user first. `export`, `save` and `open` write or show; say what you did.
- Never paste whole emails back to the user unless asked; summarize.

## Commands

| Command | Does |
| --- | --- |
| `mbox search <query> [--limit 20] [--offset N] [--threads] [--cols id,date,from,subject,snippet]` | Find |
| `mbox count <query>` / `mbox stats <query> --by year\|month\|sender\|domain\|to\|label` | Numbers only |
| `mbox show <ids> [--max 3000] [--from N] [--quotes] [--links full]` | Read messages |
| `mbox thread <id> [--limit 10]` | Read a conversation, oldest first |
| `mbox atts <id>` / `mbox att <id> <n>` | List attachments / read one (pdf, docx, txt, csv, html, ics, eml; photos and scans by OCR) |
| `mbox files [query] [--kind photo\|document\|other]` | Every attachment in the mailbox, newest first, each file once (`--repeats` for all) |
| `mbox trust <id>` | Was the sender verified on arrival (DMARC, DKIM, SPF), and the servers it passed |
| `mbox links <id>` | Full URLs for the `[n host]` marks |
| `mbox people <name>` / `mbox labels` / `mbox info` / `mbox events <query>` | Who, labels, summary, invitations |
| `mbox save <id> --to DIR` / `mbox export <ids>\|--query Q --to DIR\|file.mbox` | Write files (never overwrites) |
| `mbox saved list\|add\|rename\|rm\|run` | The app's saved searches |
| `mbox open <id> [--query Q]` | Show it to the user in the Mboxer window |
| `mbox indexes` / `mbox indexes rm <path> --yes` | Indexes kept on this Mac / delete one (the mailbox stays, but not a copy Mboxer unpacked from an archive or made from a Maildir: run it without `--yes` first) |

Query (Gmail syntax): words, `"phrase"`, `-word`, `OR`, `from:` `to:` `subject:` `label:` `in:sent` `is:unread`
`has:attachment` `filename:pdf` `list:offers.amazon.it` (mailing list; `mbox stats --by list`, `--by domain`, `--by app` rank them) `type:pdf` (also `document`, `spreadsheet`, `presentation`, `text`) `larger:5M` `after:2024/01/31` `before:` `newer_than:7d` `older_than:1y`
`person:"Mario Rossi"` (every address of that person, as `mbox people` groups them).

Everything else: `mbox help`, `mbox help <command>`. `--json` gives one JSON object (more tokens; use for scripts).
