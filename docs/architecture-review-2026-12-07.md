# Architecture review 2026-12-07 (end of M14, polish from daily use)

Hot spots (30 days): AppModel.swift (43 commits), ContentView.swift (41), MboxViewerApp.swift (27), Conversation.swift (26),
Snapshot.swift (21), Style.swift (20). No file past 600 lines: AppModel.swift 545, MIME.swift 501, ContentView.swift 442,
Mbox.swift 438. No `private struct` defined twice. 94 core tests, 14 CLI tests.

M14 added `Workspace` (one `AppModel` per open mailbox), `WelcomeView`, `SettingsView` + `SettingsRequest`, `TextSize`,
`DarkMode` (MboxCore), `IndexStore.size/delete`, `People.sorted` and the AppKit `PeopleList`.

Found during the check-in: `ARCHITECTURE.md` had been committed empty by the M13 check-in (25c46b6). Restored and updated.

## Workspace reached two ways  [Worth exploring]

Files: Workspace.swift, OpenMailboxes.swift, ContentView.swift, StateViews.swift, WelcomeView.swift, AgentLink.swift
Signal: one feature (S-087) touched more than 6 files.
Problem: views get the workspace from the environment *and* from `Workspace.shared` (menus, empty window, drop, toolbar).
A second window or a test workspace would need every `.shared` call found by hand.
Proposal: views read `@Environment(Workspace.self)` only; `.shared` stays for the app delegate, commands and `AgentLink`.
Benefits: one way in for views; a preview or snapshot can inject its own workspace.
Proof of same behavior: snapshots `mailboxes`, `empty`, `welcome`; live ⌘1/⇧⌘W check.
Plan: one commit replacing the view-side `.shared` uses.

## Opening, switching and closing mailboxes have no tests  [Worth exploring]

Files: Workspace.swift (`open`, `model(for:)`, `close`, `restore`), AppModel.swift (`open`, `switchMailbox`).
Signal: the S-057 folder flow and now S-087/S-088 are covered only by snapshots and manual runs.
Problem: rules like "reuse an empty model", "a folder opened again shows its open model", "closing the last keeps one empty
model" live in @MainActor code the MboxCore tests can't reach.
Proposal: a plain `MailboxSlots` value in MboxCore (paths per slot, current index) with `open(paths:) -> Action`,
`close(slot)`, `slot(for:)`; `Workspace` applies the actions to its models.
Benefits: the rules get unit tests; Workspace becomes a thin adapter.
Proof of same behavior: new tests at the interface, then the same live checks.
Plan: add the type with tests; move Workspace onto it.

## AppModel size  [Worth exploring, carried over]

AppModel.swift 545 + AppModel+Actions.swift 335 lines. Still under the 600-line trigger per file; "Mailbox opening out of
AppModel" from the 2026-12-05 review still applies and would pair with the card above.

## Top recommendation

None is Strong; nothing refactored unattended. If one is picked, take "Opening, switching and closing mailboxes have no
tests" first: it turns the newest untested rules into tests and shrinks AppModel at the same time.

Considered, not recommended: a generic AppKit table shared by `MessageTable` and `PeopleList` (their cells, menus and
selection differ; one shared type would be a wide interface for two callers); moving `TextSize` into MboxCore (it is
UI-only).
