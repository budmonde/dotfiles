import ast
import json
import os
import shutil
import sys
from pathlib import Path

repo_root = Path(os.environ.get("DOTBOT_INSTALL_REPO_ROOT", Path(__file__).resolve().parents[2]))
sys.path.insert(0, str(repo_root / "install/lib"))

from lifecycle.python.core import InstallerError, capture, diagnostic, main


PROFILES = "org.gnome.Terminal.ProfilesList"
PROFILE_SCHEMA = "org.gnome.Terminal.Legacy.Profile"
PROFILE_ID = "c70dc147-817e-4f0a-baf6-b61d52f68534"
PROFILE = "{}:/org/gnome/terminal/legacy/profiles:/:{}/".format(PROFILE_SCHEMA, PROFILE_ID)
NAME = "Dotfiles"
BASE_COLORS = ("black", "red", "green", "yellow", "blue", "purple", "cyan", "white")


def gsettings(*arguments):
    result = capture(["gsettings", *arguments])
    if result.returncode:
        raise InstallerError("GNOME Terminal settings are unavailable: {}".format(result.stderr.strip()))
    return result.stdout.strip()


def value_literal(value):
    return "true" if value is True else "false" if value is False else repr(value)


def appearance(keys):
    settings = json.loads((repo_root / "config/terminal/settings.json").read_text(encoding="utf-8"))
    defaults = settings["profiles"]["defaults"]
    ubuntu = next(profile for profile in settings["profiles"]["list"] if profile["name"] == "Ubuntu")
    scheme = next(scheme for scheme in settings["schemes"] if scheme["name"] == ubuntu["colorScheme"])
    font = defaults["font"]
    selected = {
        "visible-name": NAME,
        "use-system-font": False,
        "font": "{} {}".format(font["face"], font["size"]),
        "use-theme-colors": False,
        "foreground-color": scheme["foreground"],
        "background-color": scheme["background"],
        "palette": [scheme[color] for color in BASE_COLORS] + [
            scheme["bright" + color.capitalize()] for color in BASE_COLORS
        ],
        "cursor-shape": "block",
        "cursor-colors-set": True,
        "cursor-background-color": scheme["cursorColor"],
        "cursor-foreground-color": scheme["background"],
        "highlight-colors-set": True,
        "highlight-background-color": scheme["selectionBackground"],
        "highlight-foreground-color": scheme["foreground"],
    }
    transparency = {
        "use-theme-transparency": False,
        "use-transparent-background": defaults["opacity"] < 100,
        "background-transparency-percent": 100 - defaults["opacity"],
    }
    selected.update({key: value for key, value in transparency.items() if key in keys})
    return {key: value_literal(value) for key, value in selected.items()}


def profile_ids():
    return ast.literal_eval(gsettings("get", PROFILES, "list").removeprefix("@as "))


def terminal_profile(operation, requested_version):
    if requested_version:
        raise InstallerError("GNOME Terminal settings do not accept a requested version.")
    if sys.platform != "linux":
        return "unsupported"
    if not shutil.which("gsettings") or PROFILE_SCHEMA not in gsettings("list-relocatable-schemas").splitlines():
        diagnostic("Install GNOME Terminal before applying the Dotfiles profile.")
        return "blocked"
    if not os.environ.get("DBUS_SESSION_BUS_ADDRESS"):
        diagnostic("Run desktop setup from the GNOME graphical login session.")
        return "blocked"

    settings = appearance(set(gsettings("list-keys", PROFILE).splitlines()))
    profiles = profile_ids()
    name = gsettings("get", PROFILE, "visible-name")
    if PROFILE_ID in profiles and name != value_literal(NAME):
        diagnostic("The reserved GNOME Terminal profile ID is in use by another profile.")
        return "blocked"

    changes = [(PROFILE, key, value) for key, value in settings.items() if gsettings("get", PROFILE, key) != value]
    if PROFILE_ID not in profiles:
        changes.append((PROFILES, "list", value_literal(profiles + [PROFILE_ID])))
    if gsettings("get", PROFILES, "default") != value_literal(PROFILE_ID):
        changes.append((PROFILES, "default", value_literal(PROFILE_ID)))
    if not changes:
        return "current"
    if operation == "status":
        return "drifted" if PROFILE_ID in profiles else "absent"

    for schema, key, _ in changes:
        if gsettings("writable", schema, key) != "true":
            diagnostic("GNOME Terminal setting {} is locked.".format(key))
            return "blocked"
    for schema, key, value in changes:
        gsettings("set", schema, key, value)
    if any(gsettings("get", schema, key) != value for schema, key, value in changes):
        diagnostic("GNOME Terminal did not save the Dotfiles profile.")
        return "blocked"
    return "current"


if __name__ == "__main__":
    raise SystemExit(main(terminal_profile))
