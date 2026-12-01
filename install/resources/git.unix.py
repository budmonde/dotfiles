import ctypes
import ctypes.util
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


repo_root = Path(
    os.environ.get("DOTBOT_INSTALL_REPO_ROOT", Path(__file__).resolve().parents[2])
)
sys.path.insert(0, str(repo_root / "install/lib"))

from lifecycle.python.core import InstallerError, diagnostic, main
from lifecycle.python.core import capture


minimum_version = (2, 36, 0)


def version(binary):
    result = capture([str(binary), "--version"])
    match = re.match(r"git version (\d+)\.(\d+)\.(\d+)", result.stdout)
    if result.returncode or match is None:
        return ()
    return tuple(map(int, match.groups()))


def paths():
    data = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local/share"))
    return data / "git-install", Path.home() / ".local/bin/git"


def state():
    if platform.system() != "Linux":
        return "unsupported"
    installation, link = paths()
    if link.is_symlink() and link.resolve() == (installation / "bin/git").resolve():
        if not link.exists() or version(link) < minimum_version:
            return "drifted"
        return "current"
    candidate = str(link) if link.exists() else shutil.which("git")
    if candidate and version(candidate) >= minimum_version:
        return "current"
    if link.exists() or link.is_symlink():
        diagnostic("Refusing to replace an unmanaged {}".format(link))
        return "blocked"
    return "drifted" if candidate else "absent"


def run(arguments, cwd=None):
    result = subprocess.run(
        list(map(str, arguments)),
        cwd=cwd,
        stdin=subprocess.DEVNULL,
        stdout=sys.stderr,
        stderr=sys.stderr,
        check=False,
    )
    if result.returncode:
        raise InstallerError("Git installation failed: {}".format(arguments[0]))


def latest_version():
    result = capture([
        "curl", "-fsSL", "--max-time", "60",
        "https://api.github.com/repos/git/git/tags?per_page=100",
    ])
    tags = []
    if result.returncode == 0:
        tags = json.loads(result.stdout)
    elif shutil.which("git"):
        diagnostic("GitHub tags API unavailable; querying upstream Git refs")
        try:
            refs = subprocess.run(
                ["git", "-c", "core.fsmonitor=", "ls-remote", "--tags", "--refs",
                 "https://github.com/git/git.git", "refs/tags/v[0-9]*"],
                stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=90,
            )
        except subprocess.TimeoutExpired as error:
            raise InstallerError("Timed out querying upstream Git tags") from error
        if refs.returncode:
            raise InstallerError("Could not query upstream Git tags: {}".format(refs.stderr.strip()))
        tags = [{"name": line.split("refs/tags/")[-1]} for line in refs.stdout.splitlines()]
    versions = [
        tuple(map(int, match.groups()))
        for tag in tags
        for match in [re.fullmatch(r"v(\d+)\.(\d+)\.(\d+)", tag["name"])]
        if match
    ]
    if not versions or max(versions) < minimum_version:
        raise InstallerError("No supported stable Git tag was found")
    return ".".join(map(str, max(versions)))


def curl_probe(directory, flags):
    return subprocess.run(
        ["cc", "-x", "c", "-", "-o", str(directory / "curl-probe")] + flags,
        input="#include <curl/curl.h>\nint main(void) { return curl_global_init(0); }\n",
        capture_output=True, text=True, timeout=30,
    ).returncode == 0


def curl_build_flags(directory):
    if curl_probe(directory, ["-lcurl"]):
        return []
    library_name = ctypes.util.find_library("curl")
    if not library_name:
        raise InstallerError("Building Git requires the libcurl runtime or development package")
    library = ctypes.CDLL(library_name)
    library.curl_version.restype = ctypes.c_char_p
    match = re.match(rb"libcurl/(\d+\.\d+\.\d+)\b", library.curl_version())
    if not match:
        raise InstallerError("Could not determine the installed libcurl version")
    curl_version = match[1].decode("ascii")
    diagnostic("Staging curl {} headers for the installed runtime".format(curl_version))
    headers = directory / "curl-headers"
    headers.mkdir()
    archive = directory / "curl.tar.gz"
    run([
        "curl", "-fsSL", "--max-time", "300",
        "https://github.com/curl/curl/archive/refs/tags/curl-{}.tar.gz".format(curl_version.replace(".", "_")),
        "-o", archive,
    ])
    run(["tar", "-xzf", archive, "--strip-components=1", "-C", headers])
    include = "-I{}".format(headers / "include")
    link = library_name if os.path.isabs(library_name) else "-l:{}".format(library_name)
    if not curl_probe(directory, [include, link]):
        raise InstallerError("Could not compile and link against the installed libcurl; install its development package")
    return ["CURL_CFLAGS={}".format(include), "CURL_LIBCURL={}".format(link)]


def publish_link(binary, link):
    link.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".git-link-", dir=link.parent) as directory:
        replacement = Path(directory) / "git"
        replacement.symlink_to(binary)
        replacement.replace(link)


def activate_git(payload, installation, link):
    lock = installation.with_name(installation.name + ".install.lock")
    lock.mkdir()
    try:
        if installation.is_symlink() or installation.exists() and not installation.is_dir():
            raise InstallerError("Refusing to replace {}".format(installation))
        recovery = Path(tempfile.mkdtemp(prefix=".git-recovery-", dir=installation.parent))
        previous = recovery / "previous"
        replacement_placed = False
        try:
            if installation.exists():
                installation.rename(previous)
            payload.rename(installation)
            replacement_placed = True
            helper = capture([str(installation / "bin/git"), "--exec-path"])
            if helper.returncode or not (Path(helper.stdout.strip()) / "git-remote-https").is_file():
                raise InstallerError("The installed Git HTTPS helper is missing")
            publish_link(installation / "bin/git", link)
        except BaseException:
            try:
                if replacement_placed:
                    installation.rename(payload)
                if previous.exists():
                    if installation.exists() or installation.is_symlink():
                        raise InstallerError("Git installation path is occupied: {}".format(installation))
                    previous.rename(installation)
            except (OSError, InstallerError) as error:
                raise InstallerError("Git rollback failed. Recovery files are in {}".format(recovery)) from error
            recovery.rmdir()
            raise
        shutil.rmtree(recovery)
    finally:
        lock.rmdir()


def install():
    installation, link = paths()
    if link.exists() or link.is_symlink():
        if not link.is_symlink() or link.resolve() != (installation / "bin/git").resolve():
            raise InstallerError("Refusing to replace an unmanaged {}".format(link))
    if installation.is_symlink() or installation.exists() and not installation.is_dir():
        raise InstallerError("Refusing to replace {}".format(installation))
    missing = [tool for tool in ("cc", "make", "curl", "tar", "perl") if not shutil.which(tool)]
    if missing:
        diagnostic("Building Git requires: {}".format(", ".join(missing)))
        return "blocked"
    target = latest_version()
    diagnostic("Building Git {} locally; requires curl, OpenSSL, zlib and expat development libraries".format(target))
    installation.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".git-build-", dir=installation.parent) as directory:
        temporary = Path(directory)
        curl_flags = curl_build_flags(temporary)
        archive = temporary / "git.tar.gz"
        run([
            "curl", "-fsSL", "--max-time", "300",
            "https://github.com/git/git/archive/refs/tags/v{}.tar.gz".format(target),
            "-o", archive,
        ])
        run(["tar", "-xzf", archive, "-C", temporary])
        source = temporary / "git-{}".format(target)
        arguments = [
            "make", "-j2", "prefix={}".format(installation),
            "NO_GETTEXT=YesPlease", "NO_TCLTK=YesPlease", "NO_RUST=YesPlease",
        ] + curl_flags
        run(arguments + ["all"], cwd=source)
        staging = temporary / "staging"
        run(arguments + ["DESTDIR={}".format(staging), "install"], cwd=source)
        payload = staging / installation.relative_to(installation.anchor)
        if version(payload / "bin/git") != tuple(map(int, target.split("."))):
            raise InstallerError("The staged Git binary did not report the expected version")
        activate_git(payload, installation, link)
    return state()


def handle(operation, requested_version):
    if requested_version:
        raise InstallerError("The Git installer does not accept an exact version")
    observed = state()
    if operation == "status" or observed in {"unsupported", "blocked"}:
        return observed
    if operation == "apply" and observed == "current":
        return observed
    return install()


if __name__ == "__main__":
    raise SystemExit(main(handle))
