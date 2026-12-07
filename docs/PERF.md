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
