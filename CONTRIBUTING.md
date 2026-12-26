# Contributing to Mboxer

Thanks for helping. Mboxer is a native macOS app in Swift and SwiftUI, built as a Swift package: there is no Xcode
project, and everything builds from the command line.

## Build and run

```sh
swift build                 # debug build
swift test                  # unit tests (MboxCore and the mbox CLI)
./build.sh                  # dist/Mboxer.app and dist/Mboxer.dmg (release, universal, ad-hoc signed)
scripts/snap.sh             # light and dark snapshots of every page in .build/shots
tools/grid-lint.sh          # spacing on the 4 pt grid
```

Requirements:

- Xcode 27.1 or later, the version CI uses: Xcode 26.6 does not compile the code. The package is in Swift 5 language mode
  and sets no default actor isolation (`Package.swift`), so write `@MainActor` yourself. The app itself runs on macOS 14 and later.
- `python3` and a network connection the first time `build.sh` runs: it installs `dmgbuild` into `.build`.
- For `scripts/snap.sh`, a logged-in screen, and Screen Recording permission for your terminal (System Settings › Privacy &
  Security). Without the permission the snapshots miss Liquid Glass and web content (HTML emails).

Before opening a pull request:

- `swift test` passes and `tools/grid-lint.sh` prints PASS.
- After a UI change, run `scripts/snap.sh` and look at the light and dark PNGs.
- Follow `design/DESIGN-SYSTEM.md`: spacing from `Space`, motion from `Motion`, colours from `Palette`.
- Every string people see goes through localization (below).
- Never commit a real mailbox. Test fixtures in `Tests/Fixtures` are made up.

## Translating

Each language is one file: `Resources/Localization/<language>.lproj/Localizable.strings`.
English is the source: `en.lproj` is generated from the code and must not be edited by hand.

### Add a language

1. Copy `Resources/Localization/it.lproj` to `Resources/Localization/<code>.lproj`, where `<code>` is the language's
   ISO code (`de`, `fr`, `es`, `pt-BR`, `zh-Hans`, …).
2. In `Localizable.strings`, replace each right-hand side with your translation:

   ```
   "Open Mailbox…" = "Postfach öffnen…";
   ```

   - Keep every placeholder: `%@` (a word or name), `%lld` (a number), `%%` (a percent sign).
   - Keep `^[…](inflect: true)` around a number and its noun: macOS picks the singular or plural form
     (`^[%lld message](inflect: true)` reads "1 message", "3 messages"). Translate the words inside the brackets.
   - Keep `…` (one character), keyboard symbols (⌘ ⌥ ⇧ ⌃) and `“ ”` quotes as your language writes them.
3. Check it: `tools/strings.sh` lists missing, stale and mismatched strings, and prints `PASS <code>.lproj` when the
   file is complete.
4. Build and look at it: `MBOXER_LANGUAGE=<code> scripts/snap.sh` writes snapshots in your language to
   `.build/shots`. Long words can overflow buttons; prefer a shorter word over a cut-off one.
5. Open a pull request with the new folder.

Mboxer follows the Mac's language order (System Settings › General › Language & Region). People can also pick a
language for Mboxer alone in Settings › General › Language.

### Update a language

When the code changes, `tools/strings.sh` regenerates `en.lproj` and lists what each language is missing. Add the
new lines to your file; delete the ones it reports as no longer used.

### For developers: making a string translatable

- SwiftUI literals are translatable as they are: `Text("Open")`, `Button("Save")`, `.help("…")`, `Label("…", …)`.
- A `String` that reaches the screen is made with `String(localized: "…")`, or arrives through a parameter typed
  `String.LocalizationValue` (as `Shortcut`, `Theme`, and `SettingLabel` do).
- Counts use `String(inflecting: "^[\(n) file](inflect: true)")`, never `n == 1 ? "" : "s"`.
- Whole sentences only: never build a sentence from translated pieces, since word order differs between languages.
- Text that is data (mail headers, label names from Gmail, file names) and prompts sent to Apple Intelligence
  stay as they are.

## Releases

Work lands on `develop`; merging `develop` into `main` releases it. The version is the last one with its patch number
raised (1.1.0, 1.1.1, …). For a bigger step, raise `VERSION` in `build.sh` in the same merge. Merges that only touch
documentation, tests, tools, skills or workflows release nothing. `.github/workflows/release.yml` builds the unsigned (ad-hoc signed) `Mboxer.dmg` and
attaches it to a GitHub release with `appcast.xml`, the feed installed copies read to find the update. `packaging/homebrew/README.md` says how to update the Homebrew cask.

The build has no access to the keys. Publishing waits for your approval on the run's page: download the `Mboxer` artifact there and
try the DMG first. If no machine was free, use "Re-run failed jobs".

The app ships without its local symbols. To read a crash log, take `Mboxer-symbols.zip` from the same release and run
`atos -arch arm64 -o Mboxer -l <load address> <address>`.

Updates are signed with an EdDSA key. `build.sh` holds the public half (`SPARKLE_PUBLIC_KEY`); the private half is the
`SPARKLE_PRIVATE_KEY` secret of the `release` environment (only `main` and `v*` tags can use it), with a backup outside GitHub. Never lose or change it: installed copies accept
only updates signed with it, and without a Developer ID there is no way to move them to a new key.
