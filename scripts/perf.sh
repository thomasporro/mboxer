#!/bin/sh
# Performance baseline of one mailbox (S-097): cold open (fresh index), cached open, then list and People scrolling.
# Usage: scripts/perf.sh <mailbox>   Release build; indexes go to a scratch folder, never the user's cache.
# Prints timings only, never message content. Paste the result into docs/PERF.md.
set -eu
cd "$(dirname "$0")/.."
FILE="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
BIN="$(CONFIG=release scripts/app-bundle.sh)"
IDX="$(mktemp -d)"
trap 'rm -rf "$IDX"' EXIT
run() { MBOXVIEWER_INDEX_DIR="$IDX" MBOXVIEWER_PERF="$1" MBOXVIEWER_FIXTURE="$FILE" "$BIN" 2>&1 | sed -n 's/^TYPETEST //p' | grep -v '^done$'; }
echo "## $(date +%F) $(git rev-parse --short HEAD), macOS $(sw_vers -productVersion), $(sysctl -n machdep.cpu.brand_string), $(basename "$FILE") ($(du -h "$FILE" | cut -f1))"
echo "### cold (no index)";  run open
echo "### cached";           run scroll
