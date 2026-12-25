#!/bin/sh
# Collects every string the app shows from the code (the compiler lists them), rewrites
# Resources/Localization/en.lproj, and checks each other language for missing, stale or mismatched strings.
set -eu
cd "$(dirname "$0")/.."
OUT="$(mktemp -d)"   # its own folder: two copies running at once must not mix their strings
trap 'rm -rf "$OUT"' EXIT
# A separate build folder: extraction needs every file recompiled, and must not dirty the normal build.
rm -rf .build/strings/out/Intermediates.noindex   # every file must compile again to list its strings
swift build --scratch-path .build/strings --product Mboxer \
  -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$OUT" >/dev/null
swift tools/strings.swift "$OUT"
