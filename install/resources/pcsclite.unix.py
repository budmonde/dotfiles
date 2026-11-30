import argparse
import ctypes
import hashlib
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.request
from pathlib import Path


repo_root = Path(os.environ.get("DOTBOT_INSTALL_REPO_ROOT", Path(__file__).resolve().parents[2]))
sys.path.insert(0, str(repo_root / "install/lib"))

from lifecycle.python.core import InstallerError, diagnostic, main


def loadable(path):
    try:
        ctypes.CDLL(str(path))
    except OSError:
        return False
    return True


def install(operation, requested_version, checksum):
    if not re.fullmatch(r"[0-9][A-Za-z0-9.+~:-]*", requested_version) or not re.fullmatch(r"[0-9a-f]{64}", checksum):
        raise InstallerError("An exact package version and SHA-256 are required.")
    if sys.platform != "linux" or platform.machine() != "x86_64":
        return "unsupported"
    libc, version = platform.libc_ver()
    if libc != "glibc" or tuple(map(int, version.split(".")[:2])) < (2, 34):
        diagnostic("The Ubuntu library requires Linux amd64 with glibc >= 2.34.")
        return "unsupported"

    data_home = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share")
    managed_root = data_home / "dotfiles/pcsclite"
    library = managed_root / requested_version / "libpcsclite.so.1"
    link = Path.home() / ".local/lib/libpcsclite.so.1"

    if link.exists() or link.is_symlink():
        owned = link.is_symlink() and link.resolve().is_relative_to(managed_root.resolve())
        if not owned:
            diagnostic("Preserving the externally managed library at {}.".format(link))
            return "unsupported" if loadable(link) else "blocked"
        state = "current" if link.resolve() == library.resolve() and loadable(library) else "drifted"
    else:
        state = "absent"
    if operation == "status" or state == "current":
        return state
    if not shutil.which("dpkg-deb"):
        diagnostic("dpkg-deb is required to extract the userspace library.")
        return "blocked"

    managed_root.mkdir(parents=True, exist_ok=True)
    try:
        with tempfile.TemporaryDirectory(dir=managed_root, prefix=".install-") as directory:
            staging = Path(directory)
            content = None
            for mirror in ("https://mirrors.kernel.org/ubuntu", "https://ftp.osuosl.org/pub/ubuntu"):
                url = mirror + "/pool/main/p/pcsc-lite/libpcsclite1_{}_amd64.deb".format(requested_version)
                diagnostic("Downloading {}".format(url))
                try:
                    with urllib.request.urlopen(url, timeout=20) as response:
                        content = response.read()
                    break
                except OSError as error:
                    diagnostic("{}: {}".format(mirror, error))
            if content is None:
                raise InstallerError("Unable to download libpcsclite1 from the Ubuntu mirrors.")
            if hashlib.sha256(content).hexdigest() != checksum:
                raise InstallerError("libpcsclite1 package SHA-256 mismatch.")
            package = staging / "library.deb"
            package.write_bytes(content)
            payload = staging / "payload"
            subprocess.run(["dpkg-deb", "-x", str(package), str(payload)],
                           stdin=subprocess.DEVNULL, stdout=sys.stderr, check=True)
            candidate = payload / "usr/lib/x86_64-linux-gnu/libpcsclite.so.1"
            if not loadable(candidate):
                raise InstallerError("The downloaded library cannot load on this host.")
            staged_library = staging / "libpcsclite.so.1"
            shutil.copy2(candidate, staged_library)
            library.parent.mkdir(parents=True, exist_ok=True)
            link.parent.mkdir(parents=True, exist_ok=True)
            with tempfile.TemporaryDirectory(dir=link.parent, prefix=".pcsclite-") as link_directory:
                staged_link = Path(link_directory) / "link"
                staged_link.symlink_to(library)
                staged_library.replace(library)
                staged_link.replace(link)
    except subprocess.CalledProcessError as error:
        raise InstallerError("Unable to provision libpcsclite1: {}".format(error)) from error
    if link.resolve() != library.resolve() or not loadable(link):
        raise InstallerError("The installed userspace library failed verification.")
    return "current"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Provision a checksum-pinned userspace PC/SC library.")
    parser.add_argument("--version", required=True, help="Ubuntu libpcsclite1 package version")
    parser.add_argument("--sha256", required=True, help="Ubuntu package SHA-256")
    parser.add_argument("operation", choices=("status", "apply", "upgrade"))
    arguments = parser.parse_args()
    raise SystemExit(main(
        lambda operation, version: install(operation, version, arguments.sha256),
        [arguments.operation, arguments.version],
    ))
