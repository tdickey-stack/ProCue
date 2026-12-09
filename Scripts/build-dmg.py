"""Build with Apple's Python 3.9, including dmgbuild's newer Finder fix."""
import os
import sys

from dmgbuild import build_dmg
from ds_store import DSStore


mount_point = None


def remember_mount(path, _settings):
    global mount_point
    mount_point = path


def finish_layout(event):
    if event.get("type") == "operation::finished" and event.get("operation") == "dsstore::create":
        # dmgbuild 1.6.7 removed this redundant bookmark because it prevents
        # backgrounds appearing in Finder on macOS 26.2+. Keep the image alias.
        # https://github.com/dmgbuild/dmgbuild/issues/273
        with DSStore.open(os.path.join(mount_point, ".DS_Store"), "r+") as store:
            del store["."][b"pBBk"]
        with DSStore.open(os.path.join(mount_point, ".DS_Store"), "r") as store:
            if any(entry.code == b"pBBk" for entry in store):
                raise RuntimeError("Finder background compatibility fix was not applied")


build_dmg(
    sys.argv[2], "ProCue", "Scripts/dmg-settings.py",
    defines={"app": sys.argv[1]},
    settings={"create_hook": remember_mount},
    callback=finish_layout,
)
