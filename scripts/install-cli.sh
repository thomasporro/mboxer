#!/bin/sh
# Puts the `mbox` command line on PATH: links ~/.local/bin/mbox to the copy inside Mboxer.app, so it always
# matches the installed app. Usage: scripts/install-cli.sh [path/to/Mboxer.app]
set -eu
app=${1:-}
if [ -z "$app" ]; then
  for candidate in /Applications/Mboxer.app "$HOME/Applications/Mboxer.app" "$(dirname "$0")/../dist/Mboxer.app"; do
    if [ -x "$candidate/Contents/Helpers/mbox" ]; then app=$candidate; break; fi
  done
fi
[ -n "$app" ] && [ -x "$app/Contents/Helpers/mbox" ] || { echo "Mboxer.app with Contents/Helpers/mbox not found. Run ./build.sh, or pass the app's path"; exit 1; }
app=$(cd "$app" && pwd)
mkdir -p "$HOME/.local/bin"
ln -sf "$app/Contents/Helpers/mbox" "$HOME/.local/bin/mbox"
echo "linked ~/.local/bin/mbox -> $app/Contents/Helpers/mbox"
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) echo "add ~/.local/bin to PATH in ~/.zshrc: export PATH=\"\$HOME/.local/bin:\$PATH\"";; esac
