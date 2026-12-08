# Architecture review, end of M16 (2026-12-08)

Survey: M16 was polish; churn stayed in AppModel (13 commits touch it), PerfProbe and Snapshot. `AppModel.swift` is 840
lines (822 at M15). New: `QuickFind` (250 lines), the first feature sub-model: its own `@Observable` owned by AppModel,
so typing in ⌘K does not redraw the list and reader. No duplicate private structs.

## Ask and Summary state into sub-models, like QuickFind  [Worth exploring]

Files: Sources/MboxViewer/AppModel.swift (840 lines), Ask.swift, Summary.swift, QuickFind.swift
Signal: Swift file over 600 lines; the M15 card, now with a working pattern in the code.
Problem: `ask`, `askTask`, `summary`, `summaryTask`, the summary cache and `search(forAsk:)`/`sources(of:)` still sit on
AppModel; Quick Find reads `model.ask`, so the panel and AppModel stay coupled.
Proposal: `final class AskModel` (ask, task, `askQuestion(_:about:)`) owned by QuickFind; `final class SummaryModel`
owned by AppModel; both take the AppModel (search, file) as a parameter, as `QuickFind.textChanged(_:)` does.
Proof of same behavior: `MBOXVIEWER_PERF=ask|summary|quickfind`, snapshot pages `summary`, `quick-find-ask`.
Plan: 1) SummaryModel; 2) AskModel under QuickFind.

## Test hooks in the app target  [Speculative]

Files: PerfProbe.swift (407 lines), Snapshot.swift (186)
Signal: test hooks in the app target; PerfProbe grew by a mode in each of S-115 and S-117.
Proposal: split PerfProbe by area (`PerfProbe+Gallery.swift`, `+AI.swift`) when it passes 600 lines.

## Top recommendation

None is Strong. Next: **Ask and Summary sub-models**, before the next AI feature. No refactor done.

Considered, not recommended: moving the reader's trust badge to SwiftUI (the HTML label/checkbox keeps it scrolling with
the card and needs no page script).
