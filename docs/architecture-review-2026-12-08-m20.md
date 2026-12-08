# Architecture check-in after M20 (2026-12-08)

M20 added themes (Theme.swift, 8 files touched), translations (38 files: every UI string) and the CLI catch-up
(Commands+More.swift). Hot spots: SettingsView.swift (702 lines), AppModel.swift (864).

## Settings pages in their own files  [Strong]

Files: Sources/Mboxer/SettingsView.swift (702 lines)
Signal: a Swift file over 600 lines; S-140 and S-141 both edited it.
Problem: one file held the Settings index and search, four pages and five tile views; a change to the theme tiles
scrolled past Privacy and About.
Proposal: SettingsView.swift keeps the page list, search, `SettingLabel`, highlight and focus helpers; SettingsGeneral
(General and its tiles), SettingsPrivacy (Reading, Privacy) and SettingsAbout hold one page each, as ShortcutsSettings
already did. The page views lose `private` (module-internal).
Benefits: locality: a page's change touches its file.
Proof of same behavior: Settings snapshots of General, Reading, Privacy and About, light and dark, before and after:
dark and the Reading and About pages byte-identical; General and Privacy light differ only by the window's active state
in the capture (traffic lights and toggles dimmed).
Plan: one commit (pure move). **Done.**

## AppModel actions  [Worth exploring]

Files: Sources/Mboxer/AppModel.swift (864 lines), AppModel+Actions.swift (410)
Signal: over 600 lines, under the 1,000 act threshold.
Problem: opening, filtering, body search and the image-text pipeline share one type; each is tested through snapshots.
Proposal: move the index pipelines (body, attachments, image text) into an `IndexPipeline` value the model owns, with
`start(file:metas:) -> AsyncStream<Progress>`.
Plan: wait until a feature needs to change the pipelines.

Considered, not recommended: a `ThemeStore` protocol (one conformer, no test adapter needed: themes are data);
moving `Localization.swift` into MboxCore (only the app shows strings).

Top recommendation: the Settings split (done).
