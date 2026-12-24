# The window you see after opening Caffeine.dmg. Read by dmgbuild; see make-dmg.sh.
files = ["Caffeine.app"]
symlinks = {"Applications": "/Applications"}
icon = "Resources/AppIcon.icns"
background = "Installer/background.png"      # dmgbuild picks up background@2x.png by itself
window_rect = ((200, 200), (600, 380))
default_view = "icon-view"
icon_size = 120
text_size = 13
icon_locations = {"Caffeine.app": (150, 190), "Applications": (450, 190)}
format = "UDZO"

# dmgbuild 1.6.5 also stores the background as a bookmark, which makes macOS 26 show none. Version 1.6.7 stopped
# doing that but needs a newer Python than Apple ships, so skip the bookmark here.
import dmgbuild.core
dmgbuild.core.Bookmark.for_file = lambda path: None
