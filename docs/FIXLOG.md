# Fix log

## Crash when a search matches nothing (table view)
Symptom: typing a query with no results in the compact (table) list crashed: "No ObservableObject of type AppModel found".
Cause: `ThreadBadge` read `@EnvironmentObject` inside `Table` cells; cells torn down when rows vanish render without the environment.
Fix: `ThreadBadge` takes the count as a plain value.
Rule: Never use `@EnvironmentObject` inside Table/List cell content; pass values in.
