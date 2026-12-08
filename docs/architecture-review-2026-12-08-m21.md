# Architecture check-in after M21 (2026-12-08)

M21 touched the scanner (Mbox.swift), workspace restore, People, row snippets and text in photos. New: `mbox` doubles
as the app's text-in-photos helper (`ImageTextHelper.swift`). Hot spots: AppModel.swift (893 lines), Settings ›
Privacy (four switches now drive image text). No duplicate private structs; no new fix-log area repeats.

## Reading text in photos, in one call  [Strong]

Files: Sources/Mboxer/AppModel.swift (893 lines, `startImageText`), Sources/MboxCore/ImageTextHelper.swift
Signal: pure logic inside a `@MainActor` store; the file is past 600 lines and M21 grew it.
Problem: `startImageText` decides helper or in-process, runs it, dedupes progress and loads the result, inside a
detached closure in the app model. The test covers the helper alone; the choice and the fallback are only reached
through snapshots.
Proposal: one MboxCore call that hides the choice:

```swift
extension ImageTextHelper {
    /// Reads the `.images` index: in the helper at `helper` (its memory goes when it quits), else in this process.
    public static func read(_ f: MboxFile, _ metas: [MessageMeta], photos: Bool, scans: Bool, helper: URL?,
                            progress: @escaping @Sendable (Double) -> Void,
                            isCancelled: @escaping @Sendable () -> Bool) -> BodyIndex?
}
```

Benefits: locality (the model keeps only load-saved, progress and finish); both paths testable in MboxCore without the
app target.
Proof of same behavior: ImageTextTests (helper writes the index; photos/scans filter), the full suite, the gallery
snapshot's "image text started" check.
Plan: one commit.

## Re-reading after a Settings change  [Worth exploring]

Files: Sources/Mboxer/SettingsPrivacy.swift (`rereadImageText`, the old image-text switch's own stop/delete)
Problem: the view runs stop, delete, start across every open model; Workspace owns the models.
Proposal: `Workspace.rereadImageText()`; the view calls it and refreshes its sizes.
Plan: wait until a second caller (a menu command, the CLI) needs it.

## One place for the image-text choices  [Speculative]

Photos and scans are read from UserDefaults in the app and passed to the helper as arguments; Read every language is
read by MboxCore from `local.mboxer` preferences directly, so `mbox` follows it. A `ImageTextChoice` value read in one
place would unify them, but both paths are one line each and tested.

Considered, not recommended: splitting AppModel by MARK section now (893 lines, under the 1,000 act threshold; the
first card already moves the newest logic out); a protocol for the helper (one adapter; the real `mbox` binary works in
tests).

Top recommendation: Reading text in photos, in one call (Strong, done in this check-in).
