# Architecture review, end of M17 (2026-12-08)

Survey: `AppModel.swift` 856 lines (over the 600 signal, under the 1,000 act line); most churned files in two days:
AppModel (32 commits touching it), ContentView, Snapshot, MboxViewerApp, Conversation. No drifted `private struct`
copies. FIXLOG gained S-119 (lists that never scrolled to a selection set in code). New pure logic went to MboxCore
with tests (`SearchIntent`, `DKIM`), the network part stayed in the app (`OnlineCheck`, `DNS`).

## Assistant sub-model for summary and both Asks  [Worth exploring]

Files: Sources/MboxViewer/AppModel.swift (856 lines), Ask.swift, Summary.swift, ConversationAsk.swift
Signal: file over 600 lines; one feature (S-122) touched 7 files.
Problem: AppModel holds `summary`, `summaries`, `summaryTask`, `ask`, `askTask`, `threadAsk`, `threadAskKey`,
`threadAskTask`; closing them on a conversation change lives in ContentView.
Proposal:
```swift
@MainActor @Observable final class Assistant {   // owned by AppModel, like QuickFind
    private(set) var summary: Summary?
    var ask = Ask(), threadAsk = Ask(), threadAskKey: Int?
    func summarise(_ items: [ConversationItem]); func ask(_ q: String, scope: [Int]?)
    func conversationChanged(to key: Int?)   // closes summary and thread Ask
}
```
Benefits: AppModel drops ~90 lines; one place decides what a conversation change clears.
Proof: snapshot pages summary, conversation-ask, quick-find-ask unchanged; `MBOXVIEWER_PERF=ask|summary` same timings.
Plan: 1) new type compiles beside AppModel; 2) move summary; 3) move both Asks; 4) ContentView calls `conversationChanged`.

## Text indexes as their own module  [Worth exploring]

Files: AppModel.swift (`startBodyIndex`, `startImageText`, three progress values, `textIndexesDone`, `bodyIndexFlag`)
Signal: S-120 needed to cut the chain in two to start OCR later.
Proposal: `TextIndexes` (@Observable) with `start(file, metas)`, `startImages()`, `stopImages()`, `progress`, and the
three indexes; AppModel asks it for hits.
Proof: PerfProbe open/scroll baselines and the gallery snapshot log "image text started: true".

## HTMLView parameter list  [Speculative]

`HTMLView` now takes 14 values applied by script without reloading (inset, zoom, avatars, highlights, hits, reveal,
online…). Each is a few lines; a `PageExtras` struct would only move them. Revisit if a fifth script-applied value lands.

Top recommendation: Assistant sub-model (Worth exploring, not Strong): left for the user; no refactor done unattended.

Considered, not recommended: moving `DNS` into MboxCore (keeps core free of network); splitting `SettingsView.swift`
(502 lines, one private view per tab, reads well).
