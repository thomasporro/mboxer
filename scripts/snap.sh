#!/bin/sh
# Snapshots of every page (light and dark) from the fixture mailbox. Usage: scripts/snap.sh [pages]  e.g. scripts/snap.sh list,reader
# FIXTURE=<path> uses another fixture, e.g. FIXTURE=Tests/Fixtures/Thunderbird/Inbox scripts/snap.sh list
set -eu
cd "$(dirname "$0")/.."
OUT="${SNAP_DIR:-/tmp/MboxViewer-shots}"
swift build --product MboxViewer >/dev/null
caffeinate -u -t 2
MBOXVIEWER_SNAPSHOT="$OUT" MBOXVIEWER_SNAPSHOT_PAGES="${1:-}" "$(swift build --show-bin-path)/MboxViewer" "$(cd "$(dirname "${FIXTURE:-Tests/Fixtures/sample.mbox}")" && pwd)/$(basename "${FIXTURE:-Tests/Fixtures/sample.mbox}")" 2>&1 | grep SNAPSHOT
