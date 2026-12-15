import argparse
import os
import re
import shutil
import sys
from pathlib import Path
from typing import Mapping, Optional

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from lifecycle.python import core
from lifecycle.python.core import InstallerError, capture, report


def tool(
    package: str,
    executable: str,
    *,
    operation: str,
    requested_version: str = "",
    source: str = "",
    env: Optional[Mapping[str, str]] = None,
) -> str:
    environment = {**os.environ, **env} if env is not None else None
    uv = _uv_executable()
    if uv is None:
        return "blocked"

    state = _uv_tool_state(
        uv,
        package,
        executable,
        requested_version,
        source=source,
        env=environment,
    )
    if operation == "status" or state == "unsupported":
        return state
    if state == "current" and (operation == "apply" or requested_version):
        return state
    installed_version = _uv_tool_installed_version(uv, package, env=environment)
    if operation == "upgrade" and state == "current" and not source:
        arguments = [uv, "tool", "upgrade", package]
    else:
        target = (
            "{}=={}".format(package, requested_version)
            if requested_version and not source
            else package
        )
        arguments = [uv, "tool", "install"]
        if installed_version is not None:
            arguments.append("--force")
        if source:
            if operation == "upgrade":
                arguments.extend(["--upgrade", "--refresh-package", package])
            arguments.extend(["--from", source])
        arguments.append(target)

    result = capture(arguments, env=environment)
    report(result)
    if result.returncode != 0:
        raise InstallerError("uv failed to install {}".format(package))

    final_state = _uv_tool_state(
        uv,
        package,
        executable,
        requested_version,
        source=source,
        env=environment,
    )
    if final_state != "current":
        raise InstallerError("{} remains {} after installation".format(package, final_state))
    return final_state


def _uv_executable() -> Optional[str]:
    executable = shutil.which("uv")
    if executable:
        return executable
    candidates = [Path.home() / ".local/bin" / ("uv.exe" if os.name == "nt" else "uv")]
    if os.name == "nt" and os.environ.get("LOCALAPPDATA"):
        candidates.append(Path(os.environ["LOCALAPPDATA"]) / "Microsoft/WinGet/Links/uv.exe")
    return next((str(path) for path in candidates if path.is_file()), None)


def _uv_tool_installed_version(
    uv: str, package: str, *, env: Optional[Mapping[str, str]] = None,
) -> Optional[str]:
    result = capture([uv, "tool", "list"], env=env)
    if result.returncode != 0:
        report(result)
        raise InstallerError("uv could not list managed tools")
    match = re.search(
        r"(?m)^{} v([^\s]+)".format(re.escape(package)), result.stdout
    )
    return match.group(1) if match else None


def _uv_tool_installed_requirement(
    uv: str, package: str, *, env: Optional[Mapping[str, str]] = None,
) -> Optional[str]:
    result = capture([uv, "tool", "list", "--show-version-specifiers"], env=env)
    if result.returncode != 0:
        report(result)
        raise InstallerError("uv could not list managed tool requirements")
    match = re.search(
        r"(?m)^{} v[^\s]+ \[required:\s*(.*?)\]\s*$".format(
            re.escape(package)
        ),
        result.stdout,
    )
    return match.group(1).strip() if match else None


def _uv_tool_state(
    uv: str,
    package: str,
    executable: str,
    requested_version: str = "",
    *,
    source: str = "",
    env: Optional[Mapping[str, str]] = None,
) -> str:
    installed_version = _uv_tool_installed_version(uv, package, env=env)
    executable_path = shutil.which(executable)
    if installed_version is None:
        return "unsupported" if executable_path else "absent"
    if executable_path is None or capture([executable_path, "--help"], env=env).returncode != 0:
        return "drifted"
    if requested_version and installed_version != requested_version:
        return "drifted"
    if source and _uv_tool_installed_requirement(uv, package, env=env) != source:
        return "drifted"
    return "current"


def environment_override(value):
    name, separator, setting = value.partition("=")
    if not separator or not name or "\x00" in value:
        raise argparse.ArgumentTypeError("--env requires a nonempty NAME followed by =VALUE")
    return name, setting


def main(arguments):
    parser = argparse.ArgumentParser(description="Manage an isolated Python tool with uv.")
    parser.add_argument("package", help="Python package name")
    parser.add_argument("--executable", help="command to verify (defaults to the package name)")
    parser.add_argument("--source", default="", help="uv --from requirement, including any Git revision")
    parser.add_argument("--version", default="", help="exact package version to install")
    parser.add_argument(
        "--env", action="append", type=environment_override, default=[], metavar="NAME=VALUE",
        help="override a child-process environment variable; repeatable, last value wins; do not pass secrets",
    )
    parser.add_argument("operation", choices=("status", "apply", "upgrade"))
    options = parser.parse_args(arguments)

    def install(operation, requested_version):
        return tool(
            options.package, options.executable or options.package,
            operation=operation, requested_version=requested_version, source=options.source,
            env=dict(options.env) if options.env else None,
        )

    protocol_arguments = [options.operation]
    if options.version:
        protocol_arguments.append(options.version)
    return core.main(install, protocol_arguments)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
