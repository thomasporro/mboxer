# Fix log

## Crash when a search matches nothing (table view)
Symptom: typing a query with no results in the compact (table) list crashed: "No ObservableObject of type AppModel found".
Cause: `ThreadBadge` read `@EnvironmentObject` inside `Table` cells; cells torn down when rows vanish render without the environment.
Fix: `ThreadBadge` takes the count as a plain value.
Rule: Never use `@EnvironmentObject` inside Table/List cell content; pass values in.

## Right-click Export exported the wrong messages
Symptom: right-clicking an unselected row and choosing Export saved the selected rows instead.
Cause: the context menu titled itself from the clicked ids but called `exportSelected()`, which read `selection`.
Fix: `exportSelected(_ rows:)` takes the clicked ids.
Rule: Context-menu actions act on the ids the menu was built for, never on the selection.

## Opening a second mailbox while the first indexed could show the first
Symptom: open A, then B before A finished: whichever scan ended last filled the window; A's progress kept updating.
Cause: `open()` never cancelled or tagged the running scan.
Fix: each open gets a CancelFlag; close()/open() cancel the old one, the scan stops at the next 16 MB, stale results are dropped, and a cancelled scan is never cached.
Rule: Every background result checks it still belongs to the current request before touching state.
