# Architecture review, end of M18 (2026-12-08)

Small milestone: two stories touched QuickFind.swift, AppModel.swift (one parameter, one didSet line), Conversation.swift
(one argument) and Snapshot.swift. No new hot spot: the reader's Quick Find highlight lives on the `QuickFind`
sub-model (`opened`, `marks(for:)`), not on AppModel. No new FIXLOG entries.

The M17 review still stands: its top card (an Assistant sub-model for the summary and both Asks) is Worth exploring,
not Strong, so no refactor ran unattended. QuickFind.swift (~280 lines) mixes the model and its panel view; split the
view into `QuickFindPanel.swift` if it passes 300 lines.  [Speculative]
