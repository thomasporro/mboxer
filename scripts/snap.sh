#!/bin/sh
# Snapshots of every page (light and dark) from the fixture mailbox. Usage: scripts/snap.sh [pages]  e.g. scripts/snap.sh list,reader
# MBOXER_LANGUAGE=it snaps in that language (default English, whatever the Mac's language); MBOXER_THEME=nord in a theme.
# FIXTURE=<path> uses another fixture, e.g. FIXTURE=Tests/Fixtures/Thunderbird/Inbox scripts/snap.sh list
# scripts/snap.sh export,delete-index (only when named, in English) checks these actions, their panels and alerts: no pictures, a line
# each, FAIL when wrong (ActionChecks.swift).
set -eu
cd "$(dirname "$0")/.."
# Pictures and index stay in this checkout: copies do not overwrite each other, and Settings never shows your own mailboxes.
OUT="${SNAP_DIR:-$PWD/.build/shots}"
export MBOXER_INDEX_DIR="${MBOXER_INDEX_DIR:-$PWD/.build/shots-index}"
BIN="$(scripts/app-bundle.sh)"
echo "SNAPSHOT macOS $(sw_vers -productVersion), SDK $(xcrun --sdk macosx --show-sdk-version), window capture by screencapture"
caffeinate -u -t 2
MBOXER_SNAPSHOT="$OUT" MBOXER_SNAPSHOT_PAGES="${1:-}" MBOXER_FIXTURE="$(cd "$(dirname "${FIXTURE:-Tests/Fixtures/sample.mbox}")" && pwd)/$(basename "${FIXTURE:-Tests/Fixtures/sample.mbox}")" "$BIN" -AppleLanguages "(${MBOXER_LANGUAGE:-en})" 2>&1 | grep SNAPSHOT
