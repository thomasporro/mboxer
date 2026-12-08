#!/bin/sh
# Builds the debug app into a small bundle and prints its executable path (used by snap.sh and perf.sh).
# macOS 27 gives a bare executable linked against its SDK no windows, so run it from an app bundle
# (own bundle id: these runs read fresh-install defaults, never the user's).
# The link records the deployment target as the SDK version, and macOS then draws the old pre-Liquid Glass look,
# so record the real SDK (as build.sh does). CONFIG=release builds the release binary.
set -eu
cd "$(dirname "$0")/.."
CONFIG="${CONFIG:-debug}"
swift build -c "$CONFIG" --product MboxViewer >/dev/null
BIN="$(swift build -c "$CONFIG" --show-bin-path)/MboxViewer"
APP=.build/snap-$CONFIG/MboxViewer.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
vtool -set-build-version macos 14.0 "$(xcrun --sdk macosx --show-sdk-version)" -replace -output "$APP/Contents/MacOS/MboxViewer" "$BIN"
cp Resources/Assets.car Resources/AppIcon.icns Resources/AppIconVariants/*.heic "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>MboxViewer</string>
<key>CFBundleIdentifier</key><string>local.mboxviewer.snapshot</string>
<key>CFBundleExecutable</key><string>MboxViewer</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIconName</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.1</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSHumanReadableCopyright</key><string>© 2026 Thomas Porro</string>
</dict></plist>
PLIST
codesign --force --sign - "$APP" 2>/dev/null
echo "$PWD/$APP/Contents/MacOS/MboxViewer"
