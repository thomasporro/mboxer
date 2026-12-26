# Performance

Measured with `scripts/perf.sh <mailbox>` (S-097): release build, indexes in a scratch folder, timings only.
Each M15 story adds a row here; compare against the baseline before calling a story done.
Mailbox: the 3.9 GB Gmail Takeout (21,181 messages). Mac: Apple M4 Pro, macOS 27.2.

How to read it:
- "list shown" runs from the open call to the list on screen; cold = no index, so the whole file is scanned.
- "stall" is how late the main thread answers a ping every 5 ms (budget: no stall over 100 ms).
- Cold timings swing with the disk cache (5.3–11.6 s seen for the scan); compare cached numbers and stalls first.
- The tiling window manager sizes the window (1278 × 1409 pt in these runs); runs with a hidden window under-report
  scroll stalls, so keep the window visible.

## Budgets (M1/M4)
| What | Budget |
| --- | --- |
| Main-thread stall | ≤ 100 ms anywhere |
| Search results after the last key | ≤ 300 ms (S-005) |
| Cold scan | ≤ 5 s |
| Cached index load | ≤ 0.05 s (S-028) |
| Memory | does not grow with attachment size (S-030) |

## Baseline 2026-12-07 (5fa9c27)
| Measure | Cold | Cached | Budget | Over? |
| --- | --- | --- | --- | --- |
| List shown | 5.5–11.8 s | 0.46 s | 5 s / — | cold: yes, swings with disk cache |
| Message text index (.body) | 3.9–4.2 s, 100 MB | 0.2 s | — | |
| Attachment text index (.atts) | 4.2 s, 19 MB | 0.0 s | — | |
| Message index (.index) | 10.7 MB | | — | |
| Stall while opening and indexing | 208–229 ms | 1 ms | 100 ms | **yes** (S-111) |
| Memory after indexing | 317–768 MB, peak 717–1040 MB | 143–208 MB | — | |
| Scroll list a page per frame (1,300 pages) | | max 77 ms, p95 55 ms | 100 ms; p95 16 ms | **p95 yes** (S-111) |
| Open People (1,485 people) | | 295–346 ms | 100 ms | **yes** (S-111) |
| People: select, scroll 60 pages, sort | | 41–62, 48–53, 50–101 ms | 100 ms | borderline |

## S-111 probe fixes 2026-12-07
Perf mode now opens the mailbox 2 s after launch (launch work was counted as opening) and skips the welcome window;
the list scroll is a fast trackpad flick (40 pt every 8 ms, 5,000 pt/s) instead of a full page per frame.

| Measure | Result | Budget | Note |
| --- | --- | --- | --- |
| Scroll list, flick 20,000 pt | max 0–1 ms | 100 ms, p95 16 ms | meets; a page per frame (not a real gesture) gave p95 55 ms |
| Stall right after the list first shows | 222–241 ms, then 126 ms | 100 ms | **over**: first layout of the main window |
| Open People | 153–165 ms | 100 ms | **over**: pane swap rebuilds hosting views; Swift Charts ~38 ms |
| People sort by name | 78–107 ms | 100 ms | borderline |

Where the open stall goes (`sample` of the main thread, cached open): almost all in AppKit/SwiftUI layout —
`NSHostingView.layout`, size constraints, the sidebar's `OutlineListCoordinator.diffRows` with automatic row heights,
`NSTableRowData` row heights. Our view bodies are under 5 % of it. The tiling window manager's Accessibility queries
(`_XCopyAttributeValue`, menu `_simulateOpening`) also run on the main thread during the same frames.
Next to try: fixed sidebar row heights (no automatic heights), keeping the People pane mounted after first use,
and drawing the per-year chart without Swift Charts.

## S-098 Takeout archives 2026-12-07
The 3.9 GB mailbox zipped as a Takeout (`zip -fz`, 2.29 GB, deflate).
| Measure | Result | Target |
| --- | --- | --- |
| Unpack (once) | 16.7 s with a 1 MB copy per block; 14.3 s reading mapped slices (273 MB/s out) | ≥ 300 MB/s: close, not met |
| Memory while unpacking | peak 59–62 MB | under +100 MB: met |
| Then indexing | 12.3 s (cold disk cache), same as a plain .mbox | |
| Second open of the .zip | 0.34 s to the list (cached) | cached open: met |

## S-099 Text in photos and scans 2026-12-07
Vision `VNRecognizeTextRequest` (accurate), images ≥ 200 px downsampled to 2,048 px, scanned PDFs up to 20 pages.
| Measure | Result | Target |
| --- | --- | --- |
| Whole 3.9 GB mailbox, 6 workers | 196 s, `.ocr` 1.6 MB | background, resumable |
| Whole mailbox, 3 workers (kept) | 203 s: same pace, Vision is bound by the Neural Engine, not the CPU | |
| Memory while it runs | 377–791 MB, peak 965–1,115 MB (idle after open: 145–200 MB) | +300 MB: **over** (Vision models plus decoded attachments) |
| Main-thread stall while it runs | one of 129 ms in 200 s | 100 ms: one miss |
| Typing "fattura" while it runs | results 247–352 ms; per-key stalls as without it, except clearing the search: 280–458 ms vs 250–262 ms | 300 ms: as before |
| Stopped halfway, reopened | continues from the last 32 messages (unit test) | |
Already over budget before S-099 (S-111): the 7th key (~150–190 ms) and clearing the search (~255 ms) stall without image text too.

## S-100 and S-101 Attachments gallery 2026-12-07
1,833 files after removing repeats (619 photos). `MBOXVIEWER_PERF=gallery`, window 1280×800, two runs each.
| Measure | Result | Target |
| --- | --- | --- |
| Gallery index, first build | 3.6 s, `.gallery` 0.3 MB | background |
| Gallery index, cached | 0.10–0.14 s, stall max 38–74 ms | |
| First thumbnail | 55–76 ms | 300 ms: met |
| Flick the whole grid (146,280 pt) | stall max 8–14 ms, p95 1–2 ms, none over 16 ms | 100 ms / p95 16 ms: met |
| Memory after the whole grid | +130–210 MB over the list (noise ±35 MB); a second pass levels off | +200 MB: met on most runs |
| Save all 619 photos | 1.1 s, stall max 0 ms, memory +3–13 MB | flat: met |
What moved memory (from +210–230 MB): caching `CGImage` instead of `NSImage` (NSImage kept a drawn copy per cell,
about −50 MB) and a 24 MB cache instead of 64 MB. Without any thumbnails the grid costs +10 MB; parsing and decoding
alone +35 MB. No gain from: an autorelease pool (kept, it is cheap), `malloc_zone_pressure_relief`, CGPDF instead of
PDFKit, `kCGImageSourceShouldCache: false`, 3 instead of 6 decodes at once (kept 3), hiding off-screen cells. The rest
is malloc high water and SwiftUI keeping rendered layers of cells LazyVGrid has created.

## S-102 One person, many addresses 2026-12-07
`MBOXVIEWER_PEOPLE_TEST=1`, two runs.
| Measure | Result | Target |
| --- | --- | --- |
| People index | 330–334 ms, of which grouping 4 ms (1,485 addresses into 1,393 people) | grouping under +10 %: met (+1.2 %) |
| Open People | one stall of 129 ms | 100 ms: **over**, same first-layout cost as before (S-111) |
| Select 20 rows / scroll 60 pages / sort by name | stall max 35 / 42 / 75 ms | 100 ms: met |

## S-103 Fix a wrong grouping 2026-12-07
`MBOXVIEWER_PEOPLE_TEST=1` (self-check: split, merge, then undo each restores the grouping it started from).
| Measure | Result | Target |
| --- | --- | --- |
| Regroup after a fix | 4 ms (no messages read) | no rebuild: met |
| Split / merge / undo on screen | stall max 82–114 ms | 100 ms: **borderline** |
The stall is AppKit work, not the fix: about 40 ms laying out the window and 25 ms rebuilding the visible rows after
`reloadData`, the same as clicking a sort column (68–75 ms). Next to try, with S-111: reload only the changed rows.

## S-104 `person:` 2026-12-07
`MBOXVIEWER_TYPE_TEST`, one key every ~100 ms.
| Query | Results after the last key | Worst per-key stall (excluding clearing) | Clearing the search |
| --- | --- | --- | --- |
| `person:mario` | 317 ms (62 rows), threads 256 ms | 154 ms at the 12th key, others ≤ 58 ms | 211–219 ms |
| `@mario` (before) | 284 ms, threads 238 ms | 155 ms at the 6th key | 310–328 ms |
Expanding the name to addresses scans 1,393 people per query: under 1 ms.

## S-105 and S-106 Sender checks and route 2026-12-07
Parsed from the headers of the emails shown in the reader only; no index or list change.
| Measure | Result | Target |
| --- | --- | --- |
| Verdict and route per email | 0.23 ms (debug, unit test) | no visible cost: met |

## S-108 Summarise on this Mac 2026-12-07
`MBOXVIEWER_PERF=summary`: 10 conversations of the 3.9 GB mailbox, spread over sizes; numbers only are logged.
| Conversation | First words | End | Memory (idle after open 157 MB) | Stall max |
| --- | --- | --- | --- | --- |
| 3 emails, 72k chars (trimmed) | 1.70 s | 2.11 s | 207 → 231 MB | 107 ms (first reader load) |
| 3–5 emails, 2–18k chars (7 threads) | 0.99–1.57 s | 1.42–3.29 s | 227 → 259 MB | ≤ 13 ms |
| 8 emails, 42k chars | 1.96 s | 3.96 s | 259 → 260 MB | 12 ms |
| 40 emails, 112k chars (in parts, then merged) | **20.99 s** | 23.46 s | 259 → 261 MB | 13 ms |
Target 2 s to first words: met for 9 of 10. All finished, no refusals; changing the selection closes a running summary.
Next to try for long threads: show the newest part's summary first while older parts run.

## S-109 Ask the archive 2026-12-07
`MBOXVIEWER_PERF=ask`: 10 generic questions (English and Italian). Logged: the search each became, how many emails it
found, times. Answers and emails are not logged; checking them against a hand search is left to the user.
| Measure | Result | Target |
| --- | --- | --- |
| Question → filter | 0.8–1.9 s | |
| The search itself (person:, words, dates, body index) | 38–199 ms | S-005 300 ms: met |
| To the end of the answer | 1.9–4.5 s | |
| Questions that found emails | 10 of 10 (first prompt: 4 of 10, dates invented for "last"; fixed in the prompt and by relaxing) | |
| Refusals | 0 of 10 | |
| Main-thread stall | one of 175–224 ms on the first model use of a session, then ≤ 6 ms | 100 ms: **over once** |
The first-use stall (S-108 too) is Core Animation waiting on the window server (`CA::Context::synchronize`) while the system
loads the model, not app code; sessions already run off the main actor.

## S-115 Arrow keys in the gallery, snappier click (2026-12-08, 3.9 GB mailbox, release)
| Measure | Result | Budget |
| --- | --- | --- |
| Click to selection ring | was the double-click interval (0.5 s default) before every single click; now on mouse-up | 16 ms |
| → ×20 with Quick Look open | moved 20 files, preview followed each, stall max 35 ms | 100 ms |
| First thumbnail / flick | 117 ms (was 55–76, one run) / stall max 45 ms, p95 1 ms | 100 ms: first thumbnail over in this run |
Cause of the slow click: a `.onTapGesture(count: 2)` stacked on a single tap made SwiftUI hold every click until the double-click
time passed. One tap gesture now reads `clickCount`.

## S-117 Quick Find (⌘K) (2026-12-08, 3.9 GB mailbox, release, `MBOXVIEWER_PERF=quickfind`)
| Measure | Result | Budget |
| --- | --- | --- |
| 8 newest matches, 10 common words | median 44 ms, max 253 ms ("password"), plus 120 ms typing pause | 300 ms after the last key: median 164 ms, worst 373 ms **over once** |
| Main-thread stall while searching | ≤ 7 ms | 100 ms |
| Stall while idle after opening | 178 ms, not Quick Find (open work, S-111) | |

## S-123 Quick Find's words as filters (2026-12-08, unit test, release)
| Measure | Result | Budget |
| --- | --- | --- |
| `SearchIntent.parse` with 5,000 people | under 5 ms per keystroke (a name-word set built once with People) | 5 ms |

## S-124 Check senders online (2026-12-08, 3.9 GB mailbox, release, `MBOXVIEWER_PERF=online`, 40 newest emails)
| Measure | Result | Budget |
| --- | --- | --- |
| Signatures checked again | 35 of 35 signed emails valid, 5 unsigned; DMARC policy found for 40 | real mail verifies |
| Per email (DNS + DKIM) | median 2–4 ms, max 10–270 ms (first lookups) | 3 s timeout |
| Main-thread stall during checks | 0 ms | 100 ms |

## S-125 Quick Find with conversations grouped (2026-12-08, 3.9 GB mailbox, release, `MBOXVIEWER_PERF=quickfind MBOXVIEWER_THREADS=1`)
| Measure | Result | Budget |
| --- | --- | --- |
| 8 conversations, 10 common words | median 38 ms, max 206 ms, plus 120 ms typing pause (same as one row per email) | 300 ms after the last key |
| Main-thread stall while searching | ≤ 4 ms | 100 ms |

## M20 loop 2026-12-08 (3.9 GB mailbox, release, M4 Pro; an antivirus scan held one core throughout)
`scripts/perf.sh` and `MBOXER_TYPE_TEST=fattura` after themes, translations and S-142.

| Measure | Result | Budget | Note |
| --- | --- | --- | --- |
| List shown, cold / cached | 11.1 s / 0.34 s | 5 s / — | cold still over; swings with the disk cache and the scanner |
| Stall after the list first shows | 136–154 ms in perf.sh; 27 ms max when sampled with the window already placed | 100 ms | the perf.sh spike lines up with the tiling window manager moving the new window; `sample` of a placed window shows no layout stall over 27 ms |
| Open People (1,393 people) | stall max 43 ms | 100 ms | **met** (was 153–165 ms) |
| People select / scroll 60 pages / sort by name | 26 / 12 / 18 ms | 100 ms | met |
| People split, merge, undo | 43–46 ms | 100 ms | **met** (was 82–114 ms) |
| Scroll list, flick 20,000 pt | max 8 ms, p95 5 ms | 100 ms, p95 16 ms | met |
| Typing "fattura" and deleting it | per-key stall max 39 ms (messages), 37 ms (conversations); results 175–179 ms after the last key | 100 ms / 300 ms | **met** (the 7th key and clearing were 150–255 ms) |
| Text in photos, 2,500 messages (`mboxcheck --bench-ocr 2500`) | peak 682 MB with a pool per message, 770 MB without; 409 vs 457 MB after | +300 MB | better, still over: Vision keeps its models (~400 MB) loaded |

Change kept: `BodyIndex.build` wraps each message in `autoreleasepool`, so a worker no longer holds every decoded
photo and PDF page of its batch until the batch ends.

## S-144 cold open 2026-12-08 (3.9 GB mailbox, release, M4 Pro)
Truly cold runs: `scripts/perf.sh` on a fresh APFS clone of the mailbox (`cp -c`: a new file, so none of it is in the
disk cache, with no `sudo purge`). Warm scan: `mboxcheck --bench` "scan (no cache)", which also checks the rescan equals
the saved index.

| Measure | Before | After | Budget |
| --- | --- | --- | --- |
| List shown, truly cold (5 runs after, 2 before) | 10.3 s | 3.97–5.19 s, median 4.13 s | 5 s: **met** (one run 0.19 s over) |
| Scan, warm disk cache | 4.3–5.2 s | 1.9–2.6 s | — |
| ‣ finding message starts (one thread → all cores) | 3.3 s | 0.6 s | — |
| ‣ headers and attachment names (two passes → one) | 1.8 s | 1.55 s | — |
| List shown, cached | 0.34–0.46 s | 0.33–0.47 s | unchanged path |
| Stall while indexing | | max 29–32 ms | 100 ms |
| Memory peak, cold | 565 MB (M20) | 574–590 MB | — |

Tried and dropped: 4,096-message chunks for the header pass (no gain); `madvise(MADV_WILLNEED)` on the map (within
noise, and it would prefetch past RAM on a mailbox larger than memory).

## S-148 text in photos 2026-12-08 (`mboxcheck --bench-ocr 2500`, release, M4 Pro)
| Measure | Before | After | Budget |
| --- | --- | --- | --- |
| Peak footprint (start 32–45 MB) | 702 MB | 484 MB | start + 300 MB: **not met** (+439 MB) |
| Footprint after | 399 MB | 234–353 MB | — |
| Time | 144.7 s | 123.6 s | within 10 %: met (14 % faster) |
| Text recognised (.ocr size) | 1,234,475 B | 1,231,870 B | same |

Changes: Vision reads the Mac's preferred languages plus English instead of detecting each image's language (detection
loaded a model per language met); a PDF is checked for text page by page, stopping at the first with text, instead of
taking `pdf.string` (a 17 MB PDF spiked the footprint to 701 MB); each scanned page is freed before the next.
Tried: 1 worker instead of 3 (same peak, 14 % slower: Vision runs on the Neural Engine anyway).
What's left is Vision's own models, 230–350 MB resident once loaded, with no public call to free them. Meeting +300 MB
needs the recognition in a helper process that quits after each run.

### Helper process (same day, `--bench-ocr 2500 --helper .build/release/mbox`)
Both at utility priority, as the app runs it (the bench's in-process default runs higher: 124 s, peak 438 MB, 240 MB after).
| Measure | In the app's process | In `mbox _read-images` | Budget |
| --- | --- | --- | --- |
| App's peak footprint (start 32 MB) | 528 MB | 33 MB | start + 300 MB: met |
| App's footprint after | 375 MB | 33 MB | — |
| Reader's peak footprint | 528 MB | 445–517 MB, freed at exit | Vision's floor |
| Time | 131.5 s | 132.5 s | within 10 % of M20 (144.7 s): met |
| Text recognised (.ocr size) | 1,231,923 B | 1,231,850 B | same |

The helper's first Vision call compiles the text model for the Neural Engine (`e5rt_e5_compiler_compile`): 0–27 s per
run depending on the system cache; in the app that was paid once per launch. Seen once: two readers at once (a test and
this bench) hung Vision on a semaphore; the app restarts a helper silent for 5 minutes, resuming where it stopped.

## Full sweep 2026-12-22 (3.9 GB mailbox, release, M4 Pro)
Old and new builds run in turn on a Mac in normal use (Teams, browser), so times swing with load; ranges are all runs.
Every index file (`.index`, `.body`, `.atts`) is byte-identical between the two builds.

| Measure | Before | After | Budget |
| --- | --- | --- | --- |
| List shown, truly cold | 6.3–11.4 s | 4.1–6.7 s | 5 s: met when the Mac is quiet |
| Message and attachment text searchable, from a cold open | 20.2–45.5 s | 9.8–25.9 s | — |
| Message text index alone (`mboxcheck --body-index`) | 7.8–8.3 s | 2.5–3.9 s | — |
| List shown, cached (last runs, one after the other) | 0.32–0.48 s | 0.27 s | 0.25 s (S-111): just over |
| First layout after the list shows | 145–274 ms in some runs | 146 ms in some runs | 100 ms: **over**, AppKit's (S-111) |
| Header folding / sort by date / sort by sender | 164–288 / 86–105 / 346–410 ms | 62–77 / 3–4 / 17–18 ms | — |
| `mbox search fattura` | 0.30–0.61 s, 1.5 s CPU | 0.21–0.41 s, 0.65 s CPU | — |
| Parse the 20 largest emails for display (479 MB) | 1.9–2.1 s | 1.3 s | — |
| Quick Find, 10 words | median 41 ms, max 244 ms | median 33 ms, max 153 ms | 300 ms: met |
| Typing "fattura": results / worst stall | 195–206 / 36 ms | 178–191 / 35 ms | 300 / 100 ms: met |
| Memory peak, cold | 461–521 MB | 555 MB | within the 423–590 MB seen across runs: not improved |

What was slow: `Data.range(of: ">From ")` on every message was half of indexing; then `memmem` was 90 % of the rest. `find`
runs `memchr` for a byte base64 never holds, so attachments (most of the file) are passed over. `MboxSearch.normalize` folds
ASCII words itself and sends only other words through ICU.
Tried and dropped: batches of 512, 1,024 and 2,048 messages (no faster in the app); sorting subjects by rank (2x faster, but
localized comparison contradicts itself on a few subjects, and 30 rows changed place).
Checked, nothing to win: unpacking a Takeout .zip (240–320 MB/s, 85 % inside Apple's single-stream decoder); no timers when idle.
`swift build --product Mboxer` leaves `mboxcheck` and `mbox` old: run `swift build -c release` before comparing them.

### The stall after opening, profiled (S-111, same day)
Every cached open pays one layout of about 150 ms. "List shown" reads 0.13 s when the layout runs after it (then it logs as a
stall) and 0.29 s when it runs before; the list is on screen about 0.29 s after the open call either way (6 runs).
Main thread, `sample` at 1 ms, mean of 2 opens (parts overlap): `layoutIfNeeded` 149 ms, of which the toolbar 61 ms and automatic row
heights 26 ms; the rest is SwiftUI sizing the panes. No app code stands out.
So fixed row heights, the next idea above, would save 26 ms at most and still miss 100 ms: not done. Getting under needs a
simpler toolbar or panes that appear one after the other, both visible changes.
