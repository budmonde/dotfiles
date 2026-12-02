import argparse
import os
import platform
import shutil
import subprocess
import sys
from pathlib import Path


def operating_system():
    if sys.platform.startswith("linux"):
        return "linux"
    return {"darwin": "macos", "win32": "windows"}.get(sys.platform, sys.platform)


def unix_runtime():
    if sys.platform.startswith("linux") and (
        os.environ.get("WSL_INTEROP")
        or os.environ.get("WSL_DISTRO_NAME")
        or "microsoft" in platform.release().lower()
    ):
        return "wsl"
    return "native"


def ubuntu_gnome_session():
    if operating_system() != "linux" or unix_runtime() != "native":
        return False
    desktop = os.environ.get("XDG_CURRENT_DESKTOP", "").lower().split(":")
    session = os.environ.get("XDG_SESSION_TYPE")
    display_variable = {"x11": "DISPLAY", "wayland": "WAYLAND_DISPLAY"}.get(session)
    if "gnome" not in desktop or not display_variable or not os.environ.get(display_variable):
        return False
    try:
        release = Path("/etc/os-release").read_text(encoding="utf-8")
    except (OSError, UnicodeError):
        return False
    for line in release.splitlines():
        key, _, value = line.partition("=")
        if key == "ID":
            return value.strip().strip("\"'") == "ubuntu"
    return False


def noninteractive_sudo_available():
    if not shutil.which("sudo"):
        return False
    try:
        return subprocess.run(
            ["sudo", "-n", "true"],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=5,
            check=False,
        ).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def main():
    parser = argparse.ArgumentParser(description="Report a host fact for recipe selection.")
    parser.add_argument("fact", choices=["os", "noninteractive-sudo", "ubuntu-gnome-session", "unix-runtime"])
    fact = parser.parse_args().fact
    if fact == "os":
        value = operating_system()
    elif fact == "unix-runtime":
        value = unix_runtime()
    elif fact == "ubuntu-gnome-session":
        value = "yes" if ubuntu_gnome_session() else "no"
    else:
        value = "available" if noninteractive_sudo_available() else "unavailable"
    print(value)


if __name__ == "__main__":
    main()
