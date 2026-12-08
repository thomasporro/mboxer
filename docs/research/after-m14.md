# After M14: what to build next

Research for MboxViewer. Done 2026-12-07.
[V] verified in a source, [K] from knowledge, [M] measured on this Mac (macOS 27.2, M4 Pro), [U] unverified, test first.
Question: M1–M14 are done; which improvements come next? Decision it informs: the stories of M15.
Builds on `next-milestone.md` (2026-12-06), whose decisions all shipped in M13. Out of scope (brief, Dropped): sending,
accounts, sync, network, PST export. Package targets macOS 14, so anything on 26+ needs `#available` and a fallback.
Reddit (login wall), MacPowerUsers and Apple Discussions pages were not fetchable; their claims come from search snippets.

## Findings
- Photos are what people want back from old mail. "Show HN: Mail Memories" (pull every family photo out of a Takeout)
  drew 103 points; a commenter wants images inside zips too [V](https://news.ycombinator.com/item?id=48762000).
  ePADD has an image gallery by year, deduped, jumping to the message (ePADD User Guide); Intella sorts images into
  photos, documents and screenshots [V](https://vound-software.com/investigator). No Mac viewer has one [K].
- OCR finishes attachment search: GoldFynch and Intella OCR scans [V](https://goldfynch.com/features); msgvault 0.26
  OCRs image attachments [V](https://github.com/kenn-io/msgvault). Vision `RecognizeDocumentsRequest` is macOS 26
  [V](https://developer.apple.com/documentation/vision/recognizedocumentsrequest.md); `VNRecognizeTextRequest` works on 14 [K].
  OCR text can go into the existing body index, so the CLI and MCP get it free [K]. Speed per page [U].
- One person, many addresses: ePADD merges identities and graphs correspondents over time (ePADD User Guide). Our
  People view counts per address, so anyone who changed address is split [K, repo: no merge code in `MboxCore`].
- Apple Mail now sorts into Primary, Transactions, Updates, Promotions
  [V](https://support.apple.com/guide/mail/automatically-sort-incoming-emails-mlhlp1190/mac) and summarises threads
  [V](https://support.apple.com/en-ca/guide/mac-help/mchlb2dbea8f/26/mac/26). Mac users now expect it [K].
- On-device LLM (Foundation Models, macOS 26): 4,096-token budget per session in the docs
  [V](https://developer.apple.com/documentation/foundationmodels/managing-the-context-window.md); `contextSize` 8,192 here,
  a 2-sentence summary of a short email took 4.9 s [M]. Needs Apple Intelligence on; guardrails may refuse some mail [K].
  "Ask the archive" works as: model turns the question into a `@Generable` filter, a `Tool` runs it on our index,
  answer cites the messages [K]. Private Cloud Compute and cloud models break the no-network rule: ruled out.
- Semantic search: `NLEmbedding` sentence vectors 512-d, 256-token cap, 6.5 ms each [M] → ~22 min and 205–410 MB for
  200k emails [K]. Quality vs keyword search [U].
- Trust and forensics is a new niche: Cloud Captains' Mbox Viewer (Chrome, Sep 2026) shows SPF/DKIM/DMARC, a Received-route
  map and hashes [V](https://chromewebstore.google.com/detail/hhlegeamlpedjpankdagfoiopoijkppj); EML Forensic Viewer on iOS
  [V](https://apps.apple.com/us/app/eml-forensic-viewer/id6754493498). MailSteward users stay because "it never failed to
  find an email", used to win a refund dispute [V](https://mailsteward.macupdate.com). We show raw source only.
- Open without unpacking: Cloud Captains opens .zip, .tar.gz, .mbox.gz and Maildir; msgvault reads Maildir
  [V](https://raw.githubusercontent.com/kenn-io/msgvault/main/docs/guides/sources.md). Takeout arrives as .zip/.tgz [K]. We read none [V repo].
- New Takeouts over time repeat old mail; people script deduped incremental imports
  [V](https://news.ycombinator.com/item?id=46384153). Our dedupe (S-073) works across a folder; whether adding a newer
  Takeout to the folder "just works" is [U].
- Our CLI/MCP still lead: Mail Archiver X 8.3's MCP cannot read mail, only archive setup, and only with Codex
  [V](https://manual.mothsoftware.com/introduction/whatsnew/whatsnew.html).
- Already shipped, no gap: find in message (S-023), remote images blocked (S-084), saved searches in the sidebar (S-052).

## Likes and dislikes
| App | People like | People dislike | Sources |
| --- | --- | --- | --- |
| MailSteward | Finds what others miss; recall trusted for disputes; personal support | Not fast; "not pretty"; imports into a database | [macupdate](https://mailsteward.macupdate.com), [nisus](https://nisus.com/forum/viewtopic.php?p=30743) |
| Mail Archiver X 8.3 | Keeps folder structure; tabs; PDF templates; S/MIME decryption; deep links | "Poky" archiving; few ratings; MCP can't read mail | [macworld](https://www.macworld.com/article/228222/mail-archiver-x-4-review-versatile-mac-email-utility-is-poky-but-indispensable.html), [whatsnew](https://manual.mothsoftware.com/introduction/whatsnew/whatsnew.html) |
| MailMate | "Jaw-dropping" search and smart mailboxes; instant on 68k; statistics view | Slows past ~1M messages; dated UI [U]; subscription [U] | [macworld](https://www.macworld.com/article/2020211/review-mailmate-1-5-is-no-frills-all-business-when-it-comes-to-email.html), [list](https://lists.freron.com/mailmate/2022-May/015396.html) |
| Apple Mail as archive | Free; opens mbox; categories and summaries | Labels lost on import; counts change; search breaks on big archives | [hn](https://news.ycombinator.com/item?id=30224125), [apple](https://discussions.apple.com/thread/256237868) |
| Mbox Viewer (Cloud Captains, Chrome) | Opens zip/gz/Maildir/PST; regex; forensic tab; tags and notes; tracker blocking | Store listing only, no reviews found | [store](https://chromewebstore.google.com/detail/hhlegeamlpedjpankdagfoiopoijkppj) |
| msgvault (OSS alpha) | Semantic search, image OCR, "related copies", who awaits a reply, MCP | Imports into its own store, not read-only; alpha | [github](https://github.com/kenn-io/msgvault) |
| Mbox Splitter Pro ($4.99) | Streaming parser past 2 GB; file-name templates; dedupe | No reviews found | [app store](https://apps.apple.com/us/app/mbox-splitter-pro-eml-viewer/id6759934717) |
| OpenEML | Opens .eml, .msg, .oft | Apple silicon only; .eml focus | [app store](https://apps.apple.com/us/app/openeml-eml-reader-viewer/id6751085601) |
| ePADD | Merged identities, correspondent graph, image gallery, entities, lexicons | Java, archivist tool [K] | ePADD User Guide |

Patterns. Must have, all shipped: open without import, fast search, labels, export, dedupe. Our chance to do better:
a photo and attachment gallery, OCR, one person per human not per address, on-device AI kept private, and proof of trust
(authentication results, "searched N of N").

## Feature matrix
| Feature | ePADD | MailMate | Apple Mail | Cloud Captains | msgvault | Ours | M15? |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Photo and attachment gallery (by year, person; save all) | Y | – | – | – | image search | bulk save only | yes |
| OCR of image and scanned-PDF attachments into search | – | – | – | – | Y | PDF text only | yes |
| Merge one person's addresses | Y | – | – | – | – | – | yes |
| Ask the archive in plain words (on device) | – | – | Y (search) | – | semantic | – | yes, gated on macOS 26 + Apple Intelligence |
| Summarise a thread (on device) | – | – | Y | – | – | – | yes, same gate |
| Categories: Primary, Updates, Promotions, Transactions | – | – | Y | – | – | Gmail CATEGORY_ labels only [U] | try first |
| Authentication: SPF/DKIM/DMARC, Received route | – | – | – | Y | – | raw source | yes |
| Open .zip / .tgz Takeout and .mbox.gz in place | – | – | – | Y | – | – | yes |
| Maildir | – | Y [K] | – | Y | Y | – | later |
| Header statistics (domains, lists, clients) | – | Y | – | – | – | – | later |
| Local tags and notes (sidecar) | Y | Y | – | Y | – | – | waiting on user (brief) |
| Semantic vector search | – | – | – | – | Y | – | prototype first |
| App Intents / Shortcuts entities | – | – | Y | – | – | Spotlight items only | later |
| PST / MSG | – | – | – | Y | Y | – | no (brief) |

## Decisions
1. Attachments gallery: every image and document across open mailboxes in a grid, filter by person, year, kind; open the
   message; Save All. Images inside zips later. Because it is the clearest unmet wish [V](https://news.ycombinator.com/item?id=48762000)
   and ePADD's top view. Reuses attachment index and bulk save.
2. OCR image attachments and image-only PDFs into the body index, `VNRecognizeTextRequest` on 14, `RecognizeDocumentsRequest`
   on 26+. Because it completes S-074 at no UI cost [V](https://developer.apple.com/documentation/vision/recognizedocumentsrequest.md).
   Planned test: OCR time per page and index growth on the 3.9 GB mailbox stay inside M4's budget.
3. One person, many addresses: merge by display name plus user-confirmed links, in People and the people picker. Because
   counts are wrong otherwise (ePADD does it). Planned test: count people before/after on the 3.9 GB mailbox.
4. On-device AI, hidden when unavailable: Summarise Conversation, and Ask (question → filter via `@Generable` → our
   index → cited answer). Because Apple Mail sets the bar [V](https://support.apple.com/en-ca/guide/mac-help/mchlb2dbea8f/26/mac/26)
   and 8K context fits a trimmed thread [M]. Planned test: 10 real questions, compare with a manual search; refusal rate.
5. Trust panel in the reader: SPF/DKIM/DMARC from `Authentication-Results`, the Received hops with times, and
   "Searched N of N messages, M unreadable" in search results. Because trust keeps MailSteward users
   [V](https://mailsteward.macupdate.com) and forensic viewers are appearing [V](https://chromewebstore.google.com/detail/hhlegeamlpedjpankdagfoiopoijkppj).
   No network: show recorded results, never re-verify.
6. Open a Takeout .zip/.tgz and .mbox.gz without unpacking first, because that is the first step every Takeout user hits [K].
   Planned test: index time on a zipped copy of the 3.9 GB file vs the plain file; random access may force a one-time
   decompress to cache [U].
7. Categories: test first whether the Takeout's `CATEGORY_*` Gmail labels already give Promotions/Updates; build a
   classifier only if they don't.
8. Accepted gaps: Maildir, header statistics, App Intents, semantic vector search (prototype first), tags and notes
   (ask the user, unchanged from last round), PST/MSG (brief).

## Open questions
- [U] OCR speed per page and index growth on the 3.9 GB mailbox.
- [U] Do the Takeout's `CATEGORY_*` labels cover Apple Mail-style categories?
- [U] Does adding a newer Takeout to a folder already dedupe cleanly (S-073)?
- [U] Can a .zip be read in place, or must it be decompressed to a cache once?
- [U] Answer quality and refusal rate of Foundation Models on real mail.
- Tags and notes beside a read-only archive: does the user want them?

## Gmail categories in the test mailbox (S-110, 2026-12-07)
Counted with `mbox count` on the 3.9 GB Takeout (21,181 emails); label names and counts only.
| Category label | Emails |
| --- | --- |
| Categoria: Aggiornamenti (updates) | 11,877 |
| Categoria: Personali (primary) | 6,449 |
| Categoria: Forum | 1,967 |
| Categoria: Promozioni | 228 |
| Categoria: Acquisti | 21 |
| Categoria: Social | 16 |
| Categoria: Viaggi | 8 |
Inbox mail without a category: 12 of 20,524 (99.9 % have one). All mail without one: 644 (sent mail, spam, trash).
Decision: Gmail's own categories are enough; no classifier. The sidebar already lists them under Categories (`category:`).
