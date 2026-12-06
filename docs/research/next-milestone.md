# Next milestone: gaps against the best mail-archive viewers

Research for MboxViewer. Done 2026-12-06.
[V] verified in a source, [K] from knowledge, [U] unverified, test first.
Question: how can we improve the app after M1–M12? Decision it informs: the stories of M13.
Out of scope (brief, Dropped): sending, accounts and sync, PST export.
Reddit, G2 and SourceForge refused automated fetches; opinions come from Hacker News, App Store, MacUpdate,
Apple and Mozilla forums, the Thunderbird add-on site and GitHub issues.

## Findings
- Exporting a subset is standard: eneam's Mbox Viewer, Mbox Viewer Pro, Mail Archiver X and MailSteward write
  search results or selections to a new mbox, CSV, HTML or text [V](https://github.com/eneam/mboxviewer)
  [V](https://appsumo.com/products/mbox-viewer-pro/) [V](https://mailsteward.com/manual/). We save .eml and PDF in
  the app; one .mbox only from the CLI (`Sources/MboxCLI/Commands+Act.swift:10`); no CSV [V repo].
- Duplicates are the most repeated Takeout complaint: Apple Mail flattens labels and per-label exports duplicate mail
  [V](https://discussions.apple.com/thread/254848477). eneam, Mbox Viewer Pro, MailSteward and Aid4Mail dedupe by
  Message-ID or by headers and body [V](https://mailsteward.com/manual/). We have no dedupe [V repo]; whether a folder
  holding a Takeout and an Apple Mail export shows the same email twice is [U].
- Search inside attachments: MailStore Home `acontent:` [V](https://help.mailstore.com/en/home/Accessing_the_Archive),
  MailSteward attachment text [V](https://mailsteward.com/manual/), eneam searches attachment text [V](https://github.com/eneam/mboxviewer).
  We search bodies (`BodyIndex`) but not attachments; PDF text extraction already exists in the CLI (`Sources/MboxCLI/Text.swift`) [V repo].
- Raw source: MailSteward and eneam show raw headers and source [V](https://mailsteward.com/manual/). We have none [V repo].
- Statistics and people: MailMate's Statistics layout counts any header with drill-down [V](https://manual.mailmate-app.com/view);
  ePADD graphs correspondents [V](https://digitalhumanities.stanford.edu/epadd-new-platform-conducting-dh-research-email-correspondence);
  the App Store MBOX Viewer has a Contacts view [V](https://apps.apple.com/app/id6758815371). We browse by year only.
- Local tags and notes: MailSteward, MailMate, Mail Archiver X, Aid4Mail have them [V](https://manual.mailmate-app.com/organize).
  We have none; they would live in a sidecar so the archive stays untouched.
- Agents: Mail Archiver X ships an MCP server [V](https://manual.mothsoftware.com/introduction/howtouse/howtouse.html). We already have one
  (`Sources/MboxCLI/MCP.swift`), no gap.
- Every app is judged on big files: progress, cancel, no crash (eneam issues #60, #11, #1, #68
  [V](https://github.com/eneam/mboxviewer/issues)); slow search drives people from MailSteward, Apple Mail and Thunderbird
  [V](https://mailsteward.macupdate.com) [V](https://discussions.apple.com/thread/254655835). We cover this (M1, M4); behaviour on 10 GB+ is [U].
- Encoding of non-ASCII subjects and attachment names breaks Emailchemy and eneam [V](https://discussions.apple.com/thread/7534304)
  (eneam #29, #4, #34). Ours on Chinese and accented file names is [U].

## Likes and dislikes
| App | People like | People dislike | Sources |
| --- | --- | --- | --- |
| Mbox Viewer (eneam, Win, free) | Free, portable; opens Takeout and Thunderbird; files over 4 GB | Big files hang with no cancel; PDF print and attachment export broken (#66, top issue); cluttered Gmail labels; encoding of accents and CJK names | [github](https://github.com/eneam/mboxviewer/issues) |
| Mbox Viewer Pro ($25) | Gmail-style operators, filter chips; export to mbox/CSV/PDF; merge with dedupe; repair | No reviews found | [appsumo](https://appsumo.com/products/mbox-viewer-pro/) |
| MBOX Viewer (App Store) | Opens without import; Gmail labels; Contacts view | No reviews found | [app store](https://apps.apple.com/app/id6758815371) |
| Mail Archiver X ($50) | Many sources, tabs, PDF templates, MCP server | No reviews found | [manual](https://manual.mothsoftware.com/introduction/howtouse/howtouse.html) |
| MailSteward ($50/$100) | Stable on 8 GB; keeps raw source; fast support | Search takes "a minute or two"; dated; Pro MySQL needs care | [macupdate](https://mailsteward.macupdate.com), [mpu](https://talk.macpowerusers.com/t/email-archive-software/24210) |
| MailStore Home (Win, free) | Fast indexed search on 190,000 mails; portable | Windows only; restore slow and fragile; no NAS | [hn](https://news.ycombinator.com/item?id=39769110), [ghacks](https://www.ghacks.net/2019/04/10/email-backup-software-mailstore-home-12-0-released/) |
| Aid4Mail (Win, $60+) | Fast, many formats, good filters, extracts addresses | Online licence check; costly; hard to learn; no Mac | [tinyapps](https://tinyapps.org/docs/aid4mail/) |
| Emailchemy ($30) | Reads old formats reliably; writes mbox, EML, CSV | Converter only, no reader; dated wizard; mangles non-ASCII | [tidbits](https://tidbits.com/2011/09/06/converting-email-from-eudora-why-i-no-longer-live-at-the-p-o/), [apple](https://discussions.apple.com/thread/7534304) |
| ePADD (free) | Merged identities, correspondent graphs, entity search | Java, archivist tool [K] | [stanford](https://digitalhumanities.stanford.edu/epadd-new-platform-conducting-dh-research-email-correspondence) |
| Thunderbird + ImportExportTools NG | Free, works, named export | Updates break the add-on; import hidden; stalls at 5%; sort hangs; "search useless" | [addons](https://addons.thunderbird.net/en-US/thunderbird/addon/importexporttools-ng/reviews/), [hn](https://news.ycombinator.com/item?id=27319385) |
| Apple Mail (import) | Free, built in, Spotlight search after import | Imports take hours; labels collapse into one box; duplicates; search up to a minute; archive mixed with live mail | [apple](https://discussions.apple.com/thread/254655835), [devonthink](https://discourse.devontechnologies.com/t/slow-mail-import-of-large-mailboxes-from-apple-mail-gmail-or-how-do-you-do-it/47346) |
| MailMate | Search power, keyboard, any-header search, statistics view | Plain grey UI; steep learning | [macworld](https://www.macworld.com/article/2020211/review-mailmate-1-5-is-no-frills-all-business-when-it-comes-to-email.html) |

Patterns. Must have (repeat across apps): open without import, fast search on big files, Gmail labels as folders,
export for sharing. All shipped. Our chance to do better: duplicates, getting a subset out as one file, searching
attachment text, and encodings that never break.

## Feature matrix
| Feature | eneam | MV Pro | MailSteward | MailMate | MailStore | Ours | M13? |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Export selection or search as .mbox | Y | Y | Y | ? | – | CLI only | yes |
| Export list as CSV | Y | Y | Y | – | – | – | yes |
| Hide duplicates across mailboxes | Y | Y | Y | – | – | – | yes |
| Search inside attachments | Y | ? | Y | – | Y | – | yes |
| Raw source and all headers | Y | ? | Y | Y [K] | ? | – | yes |
| People view: top senders, mail per year | – | – | report | Y | – | year only | yes |
| Local tags and notes (sidecar) | – | – | Y | Y | – | – | later, brief change |
| Wildcards, any-header search | – | Y | SQL | Y | Y | partial | later |
| Repair a damaged mbox | – | Y | – | – | – | one bad email skipped (S-064) | no |
| Password lock, portable | – | – | – | – | Y | – | no |
| Bulk save attachments | Y | Y | Y | ? | – | Y | done |
| `size:` and `has:attachment` | ? | Y | – | Y | – | Y | done |
| MCP for agents | – | – | – | – | – | Y | done |

## Decisions
1. Export a selection, a search or a label as one .mbox, and the list as CSV, from the app, because four leaders do it
   and sharing a subset is a repeated wish [V](https://news.ycombinator.com/item?id=39762768). Reuse the CLI's mbox writer.
2. Hide duplicates when a folder holds overlapping mailboxes, keyed by Message-ID with a header fallback, because duplicates
   are the top Takeout complaint [V](https://discussions.apple.com/thread/254848477). Planned test: open a folder with
   the Takeout file and an Apple Mail export of the same label; count before and after.
3. Search inside attachment text (PDF, plain text, HTML), indexed like `BodyIndex`, because MailSteward, MailStore and eneam do
   [V](https://help.mailstore.com/en/home/Accessing_the_Archive). Planned test: index time and size on the 3.9 GB mailbox stay
   within M4's budget.
4. Show a message's raw source (View › Message › Raw Source, ⌥⌘U as in Mail), because archivists check headers
   [V](https://mailsteward.com/manual/).
5. A People view: top correspondents with counts and a per-year bar, click to filter, because MailMate, ePADD and the App Store
   viewer have one [V](https://manual.mailmate-app.com/view) and the people picker already holds the data.
6. Test encodings: a fixture with accented, Chinese and RFC 2231 attachment names and subjects, because encoding breaks
   two competitors [V](https://discussions.apple.com/thread/7534304). Planned test: unit fixture plus a snapshot.
7. Accepted gaps: tags and notes (changes the read-only brief; ask the user), repair, password lock, portable, wildcards.

## Open questions
- [U] Do duplicates show today in a folder of overlapping exports? Test as in decision 2.
- [U] Does a 10 GB+ Takeout open, search and scroll within M1's budgets? Test on a generated file.
- [U] Are non-ASCII attachment names and subjects decoded right everywhere? Test as in decision 6.
- Tags and notes: does the user want writable data beside a read-only archive?
