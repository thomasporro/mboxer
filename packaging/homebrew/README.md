# Homebrew

Mboxer installs with Homebrew from its own tap, `thomasporro/homebrew-tap`:

```sh
brew install --cask thomasporro/tap/mboxer
```

This installs `Mboxer.app` in /Applications and links the `mbox` command line. The app is not signed with a Developer
ID or notarized, so the cask clears the download quarantine after installing (see its caveats). If Homebrew refuses
the tap as untrusted, run `brew trust thomasporro/tap` once.

## The tap (set up)

- Public repository [`thomasporro/homebrew-tap`](https://github.com/thomasporro/homebrew-tap) (the `homebrew-` prefix is what
  `brew tap` looks for). Each release commits `Casks/mboxer.rb` there.
- It has a write deploy key, "mboxer release environment"; the private half is the `TAP_DEPLOY_KEY` secret of this repository's `release` environment.
  To replace it: `ssh-keygen -t ed25519 -N "" -f k`, `gh repo deploy-key add k.pub --repo thomasporro/homebrew-tap
  --allow-write`, `gh secret set TAP_DEPLOY_KEY --env release < k`, delete the old key, then `k` and `k.pub`. Without the secret,
  releases still work; you copy the cask by hand.

## Release a version

Merge to `main` (CONTRIBUTING.md › Releases). `.github/workflows/release.yml` then tests, builds `Mboxer.dmg`, attaches the
dmg, its SHA-256, the update feed and a filled-in `mboxer.rb` to the GitHub release, and, with `TAP_DEPLOY_KEY`, commits that cask to the tap.

By hand instead: `VERSION=1.0.0 ./build.sh`, upload `dist/Mboxer.dmg` to a release named `v1.0.0`, then set `version` and
`sha256` (`shasum -a 256 dist/Mboxer.dmg`) in the tap's `Casks/mboxer.rb`.

## Check the cask locally

```sh
brew style packaging/homebrew/Casks/mboxer.rb
```

To try a full install before a release, put a copy whose `url` is `file:///…/dist/Mboxer.dmg` and whose `sha256` is
the local dmg's into a scratch tap (`brew tap-new --no-git you/test`, `brew trust you/test`), install with
`--appdir` pointing at a scratch folder, check `mbox --version`, then `brew uninstall --cask` and `brew untap`.
