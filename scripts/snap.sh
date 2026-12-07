#!/bin/sh
# Snapshots of every page (light and dark) from the fixture mailbox. Usage: scripts/snap.sh [pages]  e.g. scripts/snap.sh list,reader
# FIXTURE=<path> uses another fixture, e.g. FIXTURE=Tests/Fixtures/Thunderbird/Inbox scripts/snap.sh list
set -eu
cd "$(dirname "$0")/.."
OUT="${SNAP_DIR:-/tmp/MboxViewer-shots}"
swift build --product MboxViewer >/dev/null
BIN="$(swift build --show-bin-path)/MboxViewer"
# The link records the deployment target as the SDK version, and macOS then draws the old pre-Liquid Glass look.
# Record the real SDK (as build.sh does) so snapshots show what the user sees on this macOS.
# macOS 27 gives a bare executable linked against its SDK no windows, so run it from a small app bundle
# (own bundle id: snapshots read fresh-install defaults, never the user's).
APP=.build/snap/MboxViewer.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
vtool -set-build-version macos 14.0 "$(xcrun --sdk macosx --show-sdk-version)" -replace -output "$APP/Contents/MacOS/MboxViewer" "$BIN"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>MboxViewer</string>
<key>CFBundleIdentifier</key><string>local.mboxviewer.snapshot</string>
<key>CFBundleExecutable</key><string>MboxViewer</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.1</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP" 2>/dev/null
BIN="$APP/Contents/MacOS/MboxViewer"
echo "SNAPSHOT macOS $(sw_vers -productVersion), SDK $(xcrun --sdk macosx --show-sdk-version), window capture by screencapture"
caffeinate -u -t 2
MBOXVIEWER_SNAPSHOT="$OUT" MBOXVIEWER_SNAPSHOT_PAGES="${1:-}" MBOXVIEWER_FIXTURE="$(cd "$(dirname "${FIXTURE:-Tests/Fixtures/sample.mbox}")" && pwd)/$(basename "${FIXTURE:-Tests/Fixtures/sample.mbox}")" "$BIN" 2>&1 | grep SNAPSHOT
