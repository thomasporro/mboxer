# dmgbuild settings for Mboxer.dmg (build.sh passes -D app=<path to Mboxer.app>).
# Icon centres must match the arrow in background.swift. Paths are from the repo root, where build.sh runs.
import os

app = defines["app"]  # noqa: F821

files = [app]
symlinks = {"Applications": "/Applications"}
icon = "Resources/AppIcon.icns"
background = "packaging/dmg/background.png"  # background@2x.png is picked up for Retina

format = "ULMO"  # LZMA, a quarter smaller than zlib
window_rect = ((200, 140), (640, 400))
icon_size = 128
text_size = 13
icon_locations = {os.path.basename(app): (160, 170), "Applications": (480, 170)}
