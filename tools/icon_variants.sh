#!/bin/zsh
# Renders the Dock icon colours people pick in Settings › General (AppIcon.swift) from Icon/AppIcon.icon:
# only the background colour changes (light and dark alike). Each becomes Resources/AppIconVariants/AppIcon-<id>.heic,
# 512 px with Apple's Dock margin (the art at 412 px, 824/1024). NSApp.applicationIconImage shows a flat picture,
# so the glass is baked in here. build.sh runs this when the .icon changed; keep the ids in step with AppIcon.all.
set -euo pipefail
here=${0:A:h}
repo=${here:h}
src="$repo/Icon/AppIcon.icon"
out="$repo/Resources/AppIconVariants"
ictool="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
[[ -x "$ictool" ]] || { echo "ictool not found. Install Xcode 26 or later."; exit 1; }
base=$(sed -n 's/.*"automatic-gradient" : "\(srgb:[^"]*\)".*/\1/p' "$src/icon.json" | head -1)
[[ -n "$base" ]] || { echo "icon.json has no automatic-gradient fill to recolour"; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
rm -rf "$out"; mkdir -p "$out"

variants=(
  indigo   0.36000,0.30000,0.86000
  blue     0.12000,0.48000,0.96000
  teal     0.04000,0.60000,0.66000
  green    0.20000,0.64000,0.32000
  orange   0.96000,0.50000,0.10000
  red      0.88000,0.20000,0.24000
  pink     0.90000,0.28000,0.56000
  graphite 0.40000,0.42000,0.46000
)
for id rgb in $variants; do
  ( icon="$work/$id/AppIcon.icon"
    mkdir -p "$work/$id"; cp -R "$src" "$icon"
    sed -i '' "s/$base/srgb:$rgb,1.00000/g" "$icon/icon.json"
    png="$work/$id/icon.png"
    "$ictool" "$icon" --export-image --output-file "$png" --platform macOS \
      --rendition Default --width 412 --height 412 --scale 1 >/dev/null
    sips --padToHeightWidth 512 512 "$png" >/dev/null
    sips -s format heic "$png" --out "$out/AppIcon-$id.heic" >/dev/null ) &
done
wait
n=$(ls "$out" | wc -l | tr -d ' ')
[[ $n == $(( ${#variants} / 2 )) ]] || { echo "rendered $n of $(( ${#variants} / 2 )) pictures"; exit 1; }
echo "wrote $n pictures to Resources/AppIconVariants"
