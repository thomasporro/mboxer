# Architecture review 2026-12-09 (M23 check-in: S-152 … S-155)

Zip contents in Attachments, Maildir folders, the Statistics page, the saved-search "…" button. S-155 (Shortcuts)
is blocked on the build, not the code. No file crossed 1,000 lines; AppModel.swift is 916 (+24 this milestone).
S-153 and S-154 each touched 17–18 files, but most were fixtures, strings and docs: the Swift changes were one new
core file each (`Maildir.swift`, `MailStats.swift`) plus one-line hooks. The new logic is pure, lives in MboxCore,
and has tests (`MailboxSourceTests`, `MailStatsTests`, `GalleryTests`).

## Per-mailbox state in one value  [Worth exploring]

Files: Sources/Mboxer/AppModel.swift (916 lines)
Signal: approaching 1,000 lines; `reset()` is one 600-character line that clears 25 properties by hand, and every
feature that adds state must remember to add it there (Statistics added `statsTask?.cancel(); stats = nil`).
Problem: forgetting one property leaks the last mailbox's data into the next one. Nothing checks it.
Proposal:
```swift
struct MailboxState {           // everything that belongs to the open mailbox
    var messages: [MessageMeta] = [], filtered: [MessageMeta] = []
    var gallery = GalleryState(), stats: MailStats? = nil, people = People(), …
}
@Observable final class AppModel { var box = MailboxState(); func reset() { tasks.cancelAll(); box = .init() } }
```
Benefits: locality (new state can't be forgotten in reset); `GalleryState` (see the M22 card) falls out of it.
Cost: every `model.messages` becomes `model.box.messages` in ~15 views, and Observation then tracks the whole
struct per view unless the views read leaf properties; needs a perf check on the 200k-email mailbox.
Proof of same behavior: `swift test`, full snapshot pass, `tools/selftest.sh`, PerfProbe open/search timings.
Plan: (1) `GalleryState` value, (2) `MailboxState` wrapping the rest, (3) `reset()` to one assignment.
Do it when AppModel passes 1,000 lines or a bug comes from a property missed in `reset()`.

## One header, three files  [Speculative]

S-154 added `List-Id` and `X-Mailer` to `MessageMeta`: parse in `Mbox.swift`, persist in `IndexStore.swift`
(with a magic bump), search in `Query.swift`. That is three steps of one pipeline, each in its own module, and the
index version bump is the step people forget; it's covered by the IndexStore round-trip test. A generic header
table would hide the binary layout and make the index slower to decode. Keep as is.

## Top recommendation

None this milestone. The code is fine: the new features landed as small pure modules with tests, and the only
pressure point (AppModel size, hand-written `reset()`) is below its trigger. The M22 "Attachments state" card is
folded into "Per-mailbox state in one value" above.

Considered, not recommended: moving the Statistics stats task out of AppModel (12 lines, follows the gallery's
pattern); a shared row type for People and Statistics (different shapes: NSTableView vs. bar rows); an Xcode project
for S-155 (a build change, tracked in the story, not a code-structure problem).
