#!/bin/sh
# Builds Mboxer.app (release, universal arm64 + x86_64, ad-hoc signed) and Mboxer.dmg in ./dist.
# Not signed with a Developer ID and not notarized: the ad-hoc signature only lets Apple Silicon run it
# (README › Install says how to open it the first time). VERSION=1.0.0 ./build.sh sets the version.
set -eu
[ $# -eq 0 ] || { echo "build.sh takes no options (got: $*). Debug build: swift build. Version: VERSION=1.2.3 ./build.sh" >&2; exit 2; }
cd "$(dirname "$0")"
# The next release, unless it is out already (scripts/next-version.sh). Raise it here to start 1.2 or 2.0.
VERSION="${VERSION:-1.1.0}"
# Public half of the key that signs updates (CONTRIBUTING.md › Releases). Empty builds an app without updates.
SPARKLE_PUBLIC_KEY="${SPARKLE_PUBLIC_KEY-72lOLZ/LUdaR3GBttAOznhhW9fNPAM0znLNOavrvb/k=}"
# Build number YYMMDDBB: the day of HEAD's commit (UTC) and its place among that day's commits, so a commit always
# gets the same number and every later commit a bigger one.
DAY="$(TZ=UTC git log -1 --date=format-local:%y%m%d --format=%cd)"
BB="$(TZ=UTC git log --date=format-local:%y%m%d --format=%cd | grep -c "^$DAY\$")"
[ "$BB" -le 99 ] || { echo "More than 99 commits on $DAY: the build number YYMMDDBB overflows"; exit 1; }
BUILD="$(printf '%s%02d' "$DAY" "$BB")"

ARCHS="--arch arm64 --arch x86_64"
swift build -c release $ARCHS --product Mboxer
swift build -c release $ARCHS --product mbox
swift build -c release $ARCHS --product MboxQuickLook
BIN="$(swift build -c release $ARCHS --show-bin-path)/Mboxer"
CLI="$(swift build -c release $ARCHS --show-bin-path)/mbox"
QL="$(swift build -c release $ARCHS --show-bin-path)/MboxQuickLook"
# The universal (xcbuild) link records the deployment target as the SDK version, which makes macOS 26+
# draw the old pre-Liquid Glass look. Record the real SDK version.
vtool -set-build-version macos 14.0 "$(xcrun --sdk macosx --show-sdk-version)" -replace -output "$BIN" "$BIN"

DIST=dist
APP=$DIST/Mboxer.app
rm -rf "$APP" "$DIST/Mboxer.dmg" "$DIST/symbols" "$DIST/Mboxer-symbols.zip"
# The app ships without its local symbols, about 12 MB. These copies keep them, to read a crash log (CONTRIBUTING.md › Releases).
mkdir -p "$DIST/symbols"
cp "$BIN" "$CLI" "$QL" "$DIST/symbols/"
ditto -c -k "$DIST/symbols" "$DIST/Mboxer-symbols.zip"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN" "$APP/Contents/MacOS/Mboxer"
# The `mbox` command line for agents (README, Command line); scripts/install-cli.sh puts it on PATH.
cp "$CLI" "$APP/Contents/Helpers/mbox"
# Sparkle, already ad-hoc signed; its license must travel with it.
ditto "$(dirname "$BIN")/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
cp THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"
# The icon: Icon/AppIcon.icon -> Resources/Assets.car (Liquid Glass) + AppIcon.icns + colour variants, rebuilt when it changed.
if [ ! -f Resources/Assets.car ] || [ -n "$(find Icon/AppIcon.icon -newer Resources/Assets.car | head -1)" ]; then
  tools/make_icon.sh
  tools/icon_variants.sh
fi
# Dock icon colours from Settings (AppIcon.swift).
cp -X Resources/Assets.car Resources/AppIcon.icns Resources/AppIconVariants/*.heic "$APP/Contents/Resources/"
# Translations (CONTRIBUTING.md › Translating): one <lang>.lproj per language.
cp -R Resources/Localization/*.lproj "$APP/Contents/Resources/"
# Quick Look preview extension (S-061): Space on an .mbox in Finder.
APPEX="$APP/Contents/PlugIns/MboxQuickLook.appex"
mkdir -p "$APPEX/Contents/MacOS"
cp "$QL" "$APPEX/Contents/MacOS/MboxQuickLook"
cp Resources/QuickLook/Info.plist "$APPEX/Contents/Info.plist"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Mboxer</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleDisplayName</key><string>Mboxer</string>
    <key>CFBundleIdentifier</key><string>local.mboxer</string>
    <key>CFBundleExecutable</key><string>Mboxer</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIconName</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>© 2026 Thomas Porro</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>Mailbox</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Default</string>
            <key>LSItemContentTypes</key><array><string>local.mboxer.mbox</string><string>com.apple.mail.mbox</string></array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key><string>Google Takeout Archive</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>LSItemContentTypes</key><array><string>public.zip-archive</string><string>org.gnu.gnu-zip-archive</string><string>org.gnu.gnu-zip-tar-archive</string></array>
        </dict>
    </array>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key><string>local.mboxer.open</string>
            <key>CFBundleURLSchemes</key><array><string>mboxer</string></array>
        </dict>
    </array>
    <key>UTImportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeIdentifier</key><string>local.mboxer.mbox</string>
            <key>UTTypeDescription</key><string>Mailbox</string>
            <key>UTTypeConformsTo</key><array><string>public.data</string></array>
            <key>UTTypeTagSpecification</key>
            <dict><key>public.filename-extension</key><array><string>mbox</string></array></dict>
        </dict>
    </array>
</dict>
</plist>
PLIST
for plist in "$APP/Contents/Info.plist" "$APPEX/Contents/Info.plist"; do
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $BUILD" "$plist"
done
# Which build this is (S-129): Settings › About shows the date and commit.
/usr/libexec/PlistBuddy -c "Add :MBVBuildDate string $(date +%Y-%m-%d)" -c "Add :MBVCommit string $(git rev-parse --short HEAD)$(git diff --quiet HEAD || echo '+')" "$APP/Contents/Info.plist"
# Updates (S-156): each GitHub release carries its own appcast.xml, so "latest" is the feed. Sparkle never installs unasked.
if [ -n "$SPARKLE_PUBLIC_KEY" ]; then
  /usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string $SPARKLE_PUBLIC_KEY" \
    -c "Add :SUFeedURL string https://github.com/thomasporro/mboxer/releases/latest/download/appcast.xml" \
    -c "Add :SUVerifyUpdateBeforeExtraction bool true" -c "Add :SUAllowsAutomaticUpdates bool false" "$APP/Contents/Info.plist"
fi
strip -x "$APP/Contents/MacOS/Mboxer" "$APP/Contents/Helpers/mbox" "$APPEX/Contents/MacOS/MboxQuickLook"   # before signing
codesign --force --sign - "$APP/Contents/Helpers/mbox"
codesign --force --sign - --entitlements Resources/QuickLook/MboxQuickLook.entitlements "$APPEX"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"

# The DMG window: background with an arrow, the app and Applications side by side (packaging/dmg).
# dmgbuild writes Finder's layout into the image directly, so it needs no Finder (CI too).
DMGBUILD=.build/dmgbuild/bin/dmgbuild
[ -x "$DMGBUILD" ] || { python3 -m venv .build/dmgbuild && .build/dmgbuild/bin/pip install -q dmgbuild==2.0.0; }
"$DMGBUILD" -s packaging/dmg/settings.py -D app="$APP" Mboxer "$DIST/Mboxer.dmg"
# The Dock draws the bundle's icon before the app can set its colour (AppIcon.swift), so a fresh bundle flashes
# indigo. Put this Mac's picked colour on dist's bundle now, after the DMG, which keeps the default.
ICON="$(defaults read local.mboxer appIcon 2>/dev/null || true)"
if [ -n "$ICON" ] && [ -f "$APP/Contents/Resources/AppIcon-$ICON.heic" ]; then
  osascript -l JavaScript -e "ObjC.import('AppKit'); \$.NSWorkspace.sharedWorkspace.setIconForFileOptions(\$.NSImage.alloc.initWithContentsOfFile('$PWD/$APP/Contents/Resources/AppIcon-$ICON.heic'), '$PWD/$APP', 0)" >/dev/null
fi
echo "Built $DIST/Mboxer.dmg"
