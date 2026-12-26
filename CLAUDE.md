# Mboxer

Native macOS app, a Swift package without an Xcode project. How it fits together: `ARCHITECTURE.md`. Rules for code,
strings and releases: `CONTRIBUTING.md`.

```sh
swift build && swift test         # debug build, unit tests
tools/grid-lint.sh                # must print PASS
tools/strings.sh                  # after changing text people see; then translate it.lproj
scripts/snap.sh list,reader       # light and dark PNGs of these pages (all without a list) in .build/shots
./build.sh                        # dist/Mboxer.app and the DMG; takes no options, installs nothing
```

- Branch from `develop` and open pull requests to `develop`. `main` is what ships: never merge or push to it unless asked.
- After a change people can see, run `scripts/snap.sh` and look at the PNGs. It runs behind the user's windows without taking
  focus (`TestRun.swift`), and needs a logged-in screen (and Screen Recording permission, or HTML emails are missing). When the user wants to try the app, run `./build.sh` and give the path.
- Indexes live in `~/Library/Application Support/Mboxer`. Set `MBOXER_INDEX_DIR` to a scratch folder when you run the app,
  `mbox` or `scripts/snap.sh` to test something.
- Never interrupt the user while testing: do not `open` Mboxer or quit their running copy unless they ask, and never call
  `NSApp.activate()` in snapshot code; use `TestRun.show`.
- Test with `Tests/Fixtures`. Never commit a real mailbox, or quote one.
- A fixed bug gets a test, and an entry in `docs/FIXLOG.md`.

Design rules: `design/DESIGN-SYSTEM.md`. Use its tokens; never raw spacing or durations.

Read mailboxes from the shell with `mbox` (the agent CLI, `Sources/MboxCLI`). See `.agents/skills/mbox/SKILL.md`.

The other skills are generic. Where they say something else, use this:

| Skill says | Here |
|---|---|
| `./build.sh --debug` | `swift build` |
| `./build.sh --open` | `./build.sh`, then `open dist/Mboxer.app` |
| `tools/snap.sh`, `tools/selftest.sh` | `scripts/snap.sh`, `swift test` |
| `APP_SNAPSHOT`, `APP_SNAPSHOT_PAGES` | `scripts/snap.sh <pages>` |
| Swift 6 mode, main actor by default | Swift 5 mode, no default isolation (`Package.swift`): write `@MainActor` yourself |
