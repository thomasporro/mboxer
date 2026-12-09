# Homebrew

Mboxer installs with Homebrew from its own tap, `thomasporro/homebrew-tap`:

```sh
brew install --cask thomasporro/tap/mboxer
```

This installs `Mboxer.app` in /Applications and links the `mbox` command line. The app is not signed with a Developer
ID or notarized, so the cask clears the download quarantine after installing (see its caveats). If Homebrew refuses
the tap as untrusted, run `brew trust thomasporro/tap` once.

## Publish the tap (once)

1. Create the public repository `thomasporro/homebrew-tap` (the `homebrew-` prefix is what `brew tap` looks for).
2. Copy `Casks/mboxer.rb` from this folder into its `Casks/` folder and push.
3. In this repository's Settings › Secrets › Actions, add `TAP_TOKEN`: a fine-grained token with Contents: read and
   write on `thomasporro/homebrew-tap` only. Without it, releases still work; you copy the cask by hand.

## Release a version

```sh
git tag v1.0.0 && git push origin v1.0.0
```

`.github/workflows/release.yml` then tests, builds `Mboxer.dmg` with `VERSION=1.0.0 ./build.sh`, attaches the dmg, its
SHA-256 and a filled-in `mboxer.rb` to the GitHub release, and, with `TAP_TOKEN`, commits that cask to the tap.

By hand instead: `VERSION=1.0.0 ./build.sh`, upload `dist/Mboxer.dmg` to a release named `v1.0.0`, then set `version` and
`sha256` (`shasum -a 256 dist/Mboxer.dmg`) in the tap's `Casks/mboxer.rb`.

## Check the cask locally

```sh
brew style packaging/homebrew/Casks/mboxer.rb
```

To try a full install before a release, put a copy whose `url` is `file:///…/dist/Mboxer.dmg` and whose `sha256` is
the local dmg's into a scratch tap (`brew tap-new --no-git you/test`, `brew trust you/test`), install with
`--appdir` pointing at a scratch folder, check `mbox --version`, then `brew uninstall --cask` and `brew untap`.
