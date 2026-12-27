# The disk image's window, for dmgbuild: scripts/release.sh.
import os

files = [os.environ["PEEK_APP"]]
symlinks = {"Applications": "/Applications"}
format = "UDZO"
background = os.path.join(os.getcwd(), "app/dmg/background.tiff")
window_rect = ((240, 240), (640, 400))
icon_size = 128
text_size = 13
icon_locations = {"Peek.app": (160, 190), "Applications": (480, 190)}
