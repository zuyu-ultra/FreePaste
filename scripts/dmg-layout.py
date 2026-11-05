#!/usr/bin/env python3
"""Write a Finder layout directly; no GUI automation or packaging-time downloads."""
import pathlib
import sys

VENDOR = pathlib.Path(__file__).resolve().parent / "vendor"
sys.path[:0] = [str(VENDOR / "ds_store-1.3.3-py3-none-any.whl"),
               str(VENDOR / "mac_alias-2.2.3-py3-none-any.whl")]
from ds_store import DSStore
from mac_alias import Alias

mount = pathlib.Path(sys.argv[1]).resolve()
background = mount / ".background" / "installer.png"
with DSStore.open(str(mount / ".DS_Store"), "w+") as store:
    store["."]["bwsp"] = {
        "ShowStatusBar": False, "ShowTabView": False, "ShowToolbar": False,
        "ShowPathbar": False, "ShowSidebar": False,
        "ContainerShowSidebar": False, "PreviewPaneVisibility": False, "SidebarWidth": 0,
        "WindowBounds": "{{240, 180}, {720, 480}}",
    }
    store["."]["icvp"] = {
        "viewOptionsVersion": 1, "backgroundType": 2,
        "backgroundImageAlias": Alias.for_file(str(background)).to_bytes(),
        "backgroundColorRed": 0.965, "backgroundColorGreen": 0.965,
        "backgroundColorBlue": 0.978, "iconSize": 112.0,
        "textSize": 13.0, "gridSpacing": 100.0,
        "gridOffsetX": 0.0, "gridOffsetY": 0.0,
        "scrollPositionX": 0.0, "scrollPositionY": 0.0,
        "labelOnBottom": True, "showIconPreview": True,
        "showItemInfo": False, "arrangeBy": "none",
    }
    store["."]["vSrn"] = ("long", 1)
    store["."]["icvl"] = ("type", b"icnv")
    # vstl is Finder's "Always open in icon view" preference. icvl alone
    # can inherit a containing window's list view and hide the install guide.
    store["."]["vstl"] = ("type", b"icnv")
    store["FreePaste.app"]["Iloc"] = (190, 262)
    store["Applications"]["Iloc"] = (530, 262)

# Read back the fields that determine install usability before shipping the image.
with DSStore.open(str(mount / ".DS_Store"), "r") as store:
    assert store["FreePaste.app"]["Iloc"] == (190, 262)
    assert store["Applications"]["Iloc"] == (530, 262)
    assert store["."]["icvp"]["backgroundImageAlias"]
    assert store["."]["vstl"] == (b"type", b"icnv")
