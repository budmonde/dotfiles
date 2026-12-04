import hashlib
import json
import os
import platform
import re
import shlex
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
from pathlib import Path


repo_root = Path(os.environ.get("DOTBOT_INSTALL_REPO_ROOT", Path(__file__).resolve().parents[2]))
sys.path.insert(0, str(repo_root / "install/lib"))

from lifecycle.python.core import InstallerError, capture, diagnostic, main
from lifecycle.python.keyring import linux_keyring_command, linux_keyring_library_dirs, linux_keyring_prefix


RELEASE_BASE = "https://github.com/git-ecosystem/git-credential-manager/releases/download"
EXECUTABLE = "git-credential-manager"
PAYLOAD_FILES = (EXECUTABLE, "libmsalruntime.so", "libSkiaSharp.so", "libHarfBuzzSharp.so", "NOTICE")
GIT_INCLUDE = "config.credential"
MANAGED_HEADER = "# Managed by dotfiles 04-keyring.\n"


def git_values(key, *options):
    result = capture(["git", "config", *options, "--get-all", key])
    return result.stdout.splitlines() if result.returncode == 0 else []


def helper_command(executable, library_dirs):
    invoke = "exec " + shlex.quote(str(executable))
    if library_dirs:
        libraries = shlex.quote(os.pathsep.join(library_dirs))
        invoke = 'LD_LIBRARY_PATH=' + libraries + '"${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" ' + invoke
    return "!" + invoke


def release_healthy(directory, version, env):
    if not all((directory / name).is_file() for name in PAYLOAD_FILES):
        return False
    executable = directory / EXECUTABLE
    if not os.access(executable, os.X_OK):
        return False
    try:
        result = subprocess.run(
            [str(executable), "--version"], stdin=subprocess.DEVNULL, capture_output=True,
            text=True, encoding="utf-8", errors="replace", env=env, timeout=15, check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return False
    return result.returncode == 0 and result.stdout.strip().partition("+")[0] == version


def install_release(directory, version, architecture, digest, env):
    asset = "gcm-linux-{}-{}.tar.gz".format(architecture, version)
    url = "{}/v{}/{}".format(RELEASE_BASE, version, asset)
    directory.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".install-", dir=directory.parent) as staging:
        staging_dir = Path(staging)
        archive = staging_dir / asset
        with urllib.request.urlopen(url, timeout=30) as response, archive.open("wb") as output:
            shutil.copyfileobj(response, output)
        if hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
            raise InstallerError("Git Credential Manager archive SHA-256 mismatch.")
        with tarfile.open(archive, "r:gz") as payload:
            for name in PAYLOAD_FILES:
                member = payload.getmember("./" + name)
                if not member.isfile():
                    raise InstallerError("Unexpected Git Credential Manager archive entry: {}".format(name))
                with payload.extractfile(member) as source, (staging_dir / name).open("wb") as output:
                    shutil.copyfileobj(source, output)
        (staging_dir / EXECUTABLE).chmod(0o755)
        if not release_healthy(staging_dir, version, env):
            raise InstallerError("The downloaded Git Credential Manager cannot run on this host.")
        directory.mkdir(exist_ok=True)
        for name in PAYLOAD_FILES:
            (staging_dir / name).replace(directory / name)


def write_git_include(path, command):
    with tempfile.TemporaryDirectory(prefix=".config-credential-", dir=path.parent) as staging:
        candidate = Path(staging) / "config"
        candidate.write_text(MANAGED_HEADER, encoding="utf-8")
        for key, value in (
            ("credential.helper", ""),
            ("credential.helper", command),
            ("credential.credentialStore", "secretservice"),
        ):
            result = capture(["git", "config", "--file", str(candidate), "--add", key, value])
            if result.returncode:
                raise InstallerError("Could not write the Git keyring setting {}.".format(key))
        candidate.replace(path)


def provision(operation, requested_version, release_pin):
    if requested_version:
        raise InstallerError("Select a Git Credential Manager release through the recipe pin.")
    architecture = {"x86_64": "x64", "aarch64": "arm64"}.get(platform.machine())
    if sys.platform != "linux" or architecture is None or platform.libc_ver()[0] != "glibc":
        return "unsupported"
    pin = json.loads(release_pin.read_text(encoding="utf-8"))
    version = pin["version"]
    digest = pin["sha256"][architecture]
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version) or not re.fullmatch(r"[a-f0-9]{64}", digest):
        raise InstallerError("A Git Credential Manager release version and SHA-256 are required.")

    config_home = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    config = config_home / "git" / GIT_INCLUDE
    if not shutil.which("git") or GIT_INCLUDE not in git_values(
        "include.path", "--file", str(config.with_name("config"))
    ):
        diagnostic("Apply the base recipe to install Git and deploy its keyring include before 04-keyring.")
        return "blocked"
    secret_tool, env = linux_keyring_command("secret-tool")
    if not secret_tool:
        diagnostic("Install the Linux keyring provider before configuring Git Credential Manager.")
        return "blocked"
    prefix = linux_keyring_prefix()
    library_dirs = linux_keyring_library_dirs(prefix) if Path(secret_tool) == prefix / "usr/bin/secret-tool" else []
    data_home = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share")
    directory = data_home / "dotfiles/git-credential-manager" / version
    command = helper_command(directory / EXECUTABLE, library_dirs)
    if config.is_symlink() or (config.exists() and not (
        config.is_file() and config.read_text(encoding="utf-8").startswith(MANAGED_HEADER)
    )):
        diagnostic("Preserving an existing Git keyring include at {}.".format(config))
        return "blocked"
    configured = config.is_file() and (
        git_values("credential.helper", "--file", str(config)) == ["", command]
        and git_values("credential.credentialStore", "--file", str(config)) == ["secretservice"]
    )
    installed = release_healthy(directory, version, env)
    if installed and configured:
        return "current"
    if operation == "status":
        return "drifted" if directory.exists() or config.exists() else "absent"
    if not installed:
        try:
            install_release(directory, version, architecture, digest, env)
        except (KeyError, tarfile.TarError) as error:
            raise InstallerError("Invalid Git Credential Manager release archive.") from error
    if not configured:
        write_git_include(config, command)
    return "current"


if __name__ == "__main__":
    if len(sys.argv) < 3:
        diagnostic("Expected: <release-pin.json> <status|apply|upgrade>")
        raise SystemExit(2)
    pin_path, *arguments = sys.argv[1:]
    raise SystemExit(main(
        lambda operation, version: provision(operation, version, Path(pin_path)),
        arguments,
    ))
