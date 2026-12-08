# Architecture review, end of M15 (2026-12-07)

Survey: last 30 days of churn is AppModel, ContentView, MboxViewerApp, Conversation, Snapshot. Largest file
`AppModel.swift` 822 lines. No duplicate `private struct`s. M15 added MboxCore modules that are plain, tested
types (`Trust`, `SummaryText`, `AskFilter`, People grouping + `PeopleFixes`); app-side features stay thin.

## AppModel holds every feature's state  [Worth exploring]

Files: Sources/MboxViewer/AppModel.swift (822 lines), AppModel+Actions.swift (402)
Signal: Swift file over 600 lines (act at 1,000).
Problem: gallery, people fixes, search coverage, summary and ask state all landed on `AppModel`. Adding the
next feature means reading 800 lines to find where its state goes; every view that observes the model is
re-checked when any of these change.
Proposal: one `@Observable` sub-model per feature owned by AppModel, e.g.
`final class AskModel { var ask: Ask?; var show = false; func run(_ q: String, in box: MailBox) }`,
same for `SummaryModel`. Views read `model.askModel`.
Benefits: locality (Ask/Summary code in their own files), fewer observation triggers on the list.
Proof of same behavior: `MBOXVIEWER_PERF=summary|ask` numbers, snapshot pages `summary`, `ask`.
Plan: 1) move Summary state + methods; 2) move Ask; 3) gallery/people only if the file still passes 800.

## One search runner for CLI and Ask  [Speculative]

Files: Sources/MboxCLI/Core.swift (`Box.filter`), Sources/MboxViewer/AppModel.swift (`search(forAsk:)`, body search)
Signal: same `BodyIndex.matches` + `MessageFilter.rows` sequence in 3 places (Commands.swift:125,
AppModel.swift:569, AppModel.swift:768).
Problem: a new operator must be wired in each. Today each copy is 1–3 lines, so drift risk is small.
Proposal: `MessageFilter.run(query:, box:, body:) -> [Int]` in MboxCore.
Proof: FindTests, CLI tests, `MBOXVIEWER_PERF=ask`.
Plan: one commit, if a fourth caller appears.

## Test hooks in the app target  [Speculative]

Files: Sources/MboxViewer/PerfProbe.swift (354 lines), Snapshot.swift (169)
Signal: test hooks in the app target.
Problem: each story adds a probe mode; the file grows but is never shipped behaviour.
Proposal: split PerfProbe by mode (`PerfProbe+Gallery.swift`, `+AI.swift`) when it passes 600 lines.

## AI availability read in the menu body  [Speculative]

Files: Sources/MboxViewer/MboxViewerApp.swift
Signal: state read on every model change.
Problem: `Summarise.title` asks `SystemLanguageModel.default.availability` each time the menu body runs. Cheap
today (measured no stall), but it is system I/O in a view body.
Proposal: cache availability on `Workspace`, refresh on app activate.

## Top recommendation

None is Strong. Next to act on: **AppModel sub-models**, before the file reaches 1,000 lines or the next AI
feature lands. No refactor done in this check-in.

Considered, not recommended: protocol around FoundationModels (one adapter, canned snapshot path already
covers tests); moving People grouping out of `People` (it is the one caller, 4 ms).
