# dmgbuild settings for the KEFControl installer window.
# Called by scripts/release.sh: dmgbuild -s scripts/dmg-settings.py -D app=... -D background=... KEFControl out.dmg
import os.path

app = defines["app"]                      # path to KEFControl.app
appname = os.path.basename(app)

format = "UDZO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
# No hide_extensions: it sets FinderInfo on the bundle root, which breaks `codesign --verify --strict`
# (Finder hides ".app" anyway).

# Window: fixed size, no toolbar, sidebar, status bar or path bar.
background = defines["background"]        # background.png (+ background@2x.png next to it)
window_rect = ((200, 160), (660, 400))
default_view = "icon-view"
show_toolbar = False
show_sidebar = False
show_status_bar = False
show_pathbar = False
show_tab_view = False
icon_size = 112
text_size = 13
icon_locations = {
    appname: (170, 205),
    "Applications": (490, 205),
}
arrange_by = None
grid_offset = (0, 0)
grid_spacing = 100
label_pos = "bottom"
