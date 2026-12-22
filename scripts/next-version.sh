#!/bin/sh
# Prints the version a merge to main releases: build.sh's VERSION when it is newer than the last release (that is how
# to start 1.2 or 2.0), else the last release with its patch number one higher.
set -eu
cd "$(dirname "$0")/.."
WANT="$(sed -n 's/^VERSION="${VERSION:-\(.*\)}"$/\1/p' build.sh)"
[ -n "$WANT" ] || { echo "No VERSION in build.sh" >&2; exit 1; }
LAST="$(git tag -l 'v[0-9]*' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sed 's/^v//' | sort -V | tail -1)"
if [ "$WANT" != "$LAST" ] && [ "$(printf '%s\n%s\n' "$LAST" "$WANT" | sort -V | tail -1)" = "$WANT" ]; then
  echo "$WANT"
else
  echo "${LAST%.*}.$((${LAST##*.} + 1))"
fi
