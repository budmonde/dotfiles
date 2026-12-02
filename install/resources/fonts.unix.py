import fnmatch
import hashlib
import json
import os
import re
import shutil
import sys
import tempfile
import urllib.request
import zipfile
from pathlib import Path, PurePosixPath
from typing import NamedTuple, Tuple

repo_root = Path(os.environ.get("DOTBOT_INSTALL_REPO_ROOT", Path(__file__).resolve().parents[2]))
sys.path.insert(0, str(repo_root / "install/lib"))

from lifecycle.python.core import InstallerError, capture, diagnostic, main


class FontBundle(NamedTuple):
    name: str
    repository: str
    asset: str
    members: str
    families: Tuple[str, ...]


BUNDLES = (
    FontBundle(
        "cascadia-nf", "microsoft/cascadia-code", "CascadiaCode-*.zip",
        r"ttf/Cascadia(?:Code|Mono)NF(?:Italic)?\.ttf", ("Cascadia Code NF",),
    ),
    FontBundle(
        "libertinus", "alerque/libertinus", "Libertinus-*.zip",
        r"Libertinus-[^/]+/static/OTF/Libertinus[^/]+\.otf",
        ("Libertinus Serif", "Libertinus Sans", "Libertinus Mono", "Libertinus Math"),
    ),
)


MANIFEST = ".dotfiles-fonts.json"


def families(command):
    result = capture(command)
    if result.returncode:
        raise InstallerError("Could not read font families with {}.".format(command[0]))
    return {name.strip() for line in result.stdout.splitlines() for name in line.split(",")}


def download_bundle(bundle, archive):
    api = "https://api.github.com/repos/{}/releases/latest".format(bundle.repository)
    with urllib.request.urlopen(api, timeout=30) as response:
        release = json.load(response)
    downloads = [
        asset["browser_download_url"] for asset in release["assets"]
        if fnmatch.fnmatchcase(asset["name"], bundle.asset)
    ]
    origin = "https://github.com/{}/releases/download/".format(bundle.repository)
    if len(downloads) != 1 or not downloads[0].startswith(origin):
        raise InstallerError("Could not identify the upstream font archive for {}.".format(bundle.name))
    with urllib.request.urlopen(downloads[0], timeout=60) as response, archive.open("wb") as output:
        shutil.copyfileobj(response, output)


def file_digests(directory):
    digests = {}
    for path in directory.iterdir():
        if path.is_symlink() or not path.is_file():
            raise InstallerError("Unexpected entry in managed font directory: {}.".format(path))
        if path.name != MANIFEST:
            digests[path.name] = hashlib.sha256(path.read_bytes()).hexdigest()
    return digests


def verify_managed_bundle(bundle, destination):
    manifest = destination / MANIFEST
    if destination.is_symlink() or manifest.is_symlink() or not manifest.is_file():
        raise InstallerError("Font directory is not managed by Dotfiles: {}.".format(destination))
    try:
        recorded = json.loads(manifest.read_text(encoding="utf-8"))
    except ValueError as error:
        raise InstallerError("Could not read the font bundle manifest: {}.".format(manifest)) from error
    actual = file_digests(destination)
    if not actual or recorded != {"bundle": bundle.name, "files": actual}:
        raise InstallerError("Managed font bundle has changed: {}.".format(destination))


def install_bundle(bundle, destination):
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".dotfiles-fonts-", dir=destination.parent) as temporary:
        temporary = Path(temporary)
        archive = temporary / "bundle.zip"
        staged = temporary / "fonts"
        staged.mkdir()
        diagnostic("Downloading {} fonts.".format(bundle.name))
        download_bundle(bundle, archive)
        available = set()
        try:
            with zipfile.ZipFile(archive) as package:
                for member in package.infolist():
                    if not re.fullmatch(bundle.members, member.filename):
                        continue
                    font = staged / PurePosixPath(member.filename).name
                    with package.open(member) as source, font.open("xb") as output:
                        shutil.copyfileobj(source, output)
                    available.update(families(["fc-scan", "--format", "%{family}\n", str(font)]))
        except zipfile.BadZipFile as error:
            raise InstallerError("Invalid archive for {} fonts.".format(bundle.name)) from error
        if not available.issuperset(bundle.families):
            raise InstallerError("Upstream archive is missing the expected {} families.".format(bundle.name))
        (staged / MANIFEST).write_text(
            json.dumps({"bundle": bundle.name, "files": file_digests(staged)}) + "\n", encoding="utf-8"
        )
        staged.rename(destination)


def ensure_bundle(bundle, destination):
    if destination.exists() or destination.is_symlink():
        verify_managed_bundle(bundle, destination)
    else:
        install_bundle(bundle, destination)
    if capture(["fc-cache", "-f", str(destination)]).returncode:
        raise InstallerError("Could not refresh the font cache for {}.".format(destination))


def fonts(operation, requested_version):
    if requested_version:
        raise InstallerError("Font bundles do not accept a requested version.")
    if sys.platform != "linux":
        return "unsupported"
    if not shutil.which("fc-list"):
        diagnostic("Fontconfig is required to check the installed fonts.")
        return "blocked"
    installed = families(["fc-list", "--format", "%{family}\n"])
    missing = [bundle for bundle in BUNDLES if not installed.issuperset(bundle.families)]
    if not missing:
        return "current"
    if operation == "status":
        diagnostic("Missing font bundles: {}.".format(", ".join(bundle.name for bundle in missing)))
        return "absent" if len(missing) == len(BUNDLES) else "drifted"
    if not all(shutil.which(tool) for tool in ("fc-scan", "fc-cache")):
        diagnostic("Fontconfig is required to install the font bundles.")
        return "blocked"
    data_home = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share")
    for bundle in missing:
        ensure_bundle(bundle, data_home / "fonts/dotfiles" / bundle.name)
    installed = families(["fc-list", "--format", "%{family}\n"])
    if not all(installed.issuperset(bundle.families) for bundle in BUNDLES):
        diagnostic("Fontconfig could not discover the installed fonts.")
        return "blocked"
    return "current"


if __name__ == "__main__":
    raise SystemExit(main(fonts))
