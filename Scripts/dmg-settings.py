import os

application = os.path.abspath(defines["app"])
files = [application]
symlinks = {"Applications": "/Applications"}
format = "UDZO"
filesystem = "HFS+"
size = "120M"
background = os.path.abspath("Resources/DMG-background.png")
icon = os.path.abspath("Resources/ProCue.icns")
window_rect = ((180, 160), (720, 440))
icon_locations = {"ProCue.app": (180, 210), "Applications": (540, 210)}
icon_size = 128
text_size = 14
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
include_icon_view_settings = True
include_list_view_settings = False
arrange_by = None
