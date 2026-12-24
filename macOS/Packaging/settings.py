from pathlib import Path

app = Path(defines["app"])
format = "UDZO"
files = [str(app), (defines["licenses"], ".licenses")]
symlinks = {"Applications": "/Applications"}
icon = str(app / "Contents/Resources/AppIcon.icns")
background = defines["background"]
window_rect = ((250, 200), (640, 400))
icon_locations = {"DockerUI.app": (166, 183), "Applications": (474, 183)}
icon_size = 128
text_size = 14
default_view = "icon-view"
show_toolbar = False
show_status_bar = False
show_pathbar = False
show_sidebar = False
