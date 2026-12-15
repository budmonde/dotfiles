import contextlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "install/lib"))
from lifecycle.python import core, uv



class UvEnvironmentTests(unittest.TestCase):
    def test_overrides_reach_probes_install_and_upgrade_without_changing_parent(self):
        for installed, operation, mutation in (
            (False, "status", None),
            (False, "apply", "install"),
            (True, "apply", None),
            (True, "upgrade", "upgrade"),
        ):
            with self.subTest(installed=installed, operation=operation):
                state = {"installed": installed}
                calls = []

                def capture(arguments, *, env):
                    calls.append(arguments)
                    self.assertEqual(env["UV_PYTHON"], ">=3.12")
                    self.assertEqual(env["UV_DEFAULT_INDEX"], "https://packages.example.com/simple")
                    self.assertEqual(env["DOTFILES_UV_TEST_INHERITED"], "inherited")
                    if arguments[1:3] in (["tool", "install"], ["tool", "upgrade"]):
                        state["installed"] = True
                    output = "example-package v1.0.0\n" if state["installed"] and arguments[1:3] == ["tool", "list"] else ""
                    return subprocess.CompletedProcess(arguments, 0, output, "")

                inherited = {"DOTFILES_UV_TEST_INHERITED": "inherited", "UV_PYTHON": "3.10"}
                overrides = {"UV_PYTHON": ">=3.12", "UV_DEFAULT_INDEX": "https://packages.example.com/simple"}
                with mock.patch.dict(os.environ, inherited), mock.patch.object(
                    uv.shutil, "which", side_effect=lambda name: name if name == "uv" or state["installed"] else None
                ), mock.patch.object(uv, "capture", side_effect=capture):
                    original = dict(os.environ)
                    result = uv.tool("example-package", "example", operation=operation, env=overrides)
                    self.assertEqual(dict(os.environ), original)
                self.assertEqual(result, "current" if installed or mutation else "absent")
                self.assertEqual(overrides["UV_PYTHON"], ">=3.12")
                mutations = [call[2] for call in calls if call[1:3] in (["tool", "install"], ["tool", "upgrade"])]
                self.assertEqual(mutations, [mutation] if mutation else [])

    def test_capture_applies_environment_to_a_real_child_only(self):
        environment = {**os.environ, "DOTFILES_UV_TEST_CHILD": "child=value"}
        original = os.environ.get("DOTFILES_UV_TEST_CHILD")
        result = core.capture(
            [sys.executable, "-c", "import os,json; print(json.dumps(os.environ['DOTFILES_UV_TEST_CHILD']))"],
            env=environment,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), "child=value")
        self.assertEqual(os.environ.get("DOTFILES_UV_TEST_CHILD"), original)


class UvSourceAndBootstrapTests(unittest.TestCase):
    def test_source_upgrade_refreshes_git_and_preserves_requirement(self):
        source = "git+https://example.com/team/example.git@main"
        with mock.patch.object(uv, "_uv_executable", return_value="uv"), mock.patch.object(
            uv, "_uv_tool_state", side_effect=["current", "current"]
        ), mock.patch.object(uv, "_uv_tool_installed_version", return_value="1.0.0"), mock.patch.object(
            uv, "capture", return_value=subprocess.CompletedProcess([], 0, "", "")
        ) as capture:
            self.assertEqual(uv.tool("example", "example", operation="upgrade", source=source), "current")
        command = capture.call_args.args[0]
        self.assertIn("--upgrade", command)
        self.assertEqual(command[command.index("--refresh-package") + 1], "example")
        self.assertEqual(command[command.index("--from") + 1], source)

    def test_exact_source_pin_does_not_upgrade_when_current(self):
        with mock.patch.object(uv, "_uv_executable", return_value="uv"), mock.patch.object(
            uv, "_uv_tool_state", return_value="current"
        ), mock.patch.object(uv, "capture") as capture:
            self.assertEqual(uv.tool("example", "example", operation="upgrade", requested_version="1.2.3", source="git+https://example.com/team/example.git@v1.2.3"), "current")
        capture.assert_not_called()

    def test_finds_new_uv_install_without_parent_path_refresh(self):
        with tempfile.TemporaryDirectory() as directory, mock.patch.object(uv.shutil, "which", return_value=None), mock.patch.object(uv.Path, "home", return_value=Path(directory)):
            binary = Path(directory) / ".local/bin" / ("uv.exe" if os.name == "nt" else "uv")
            binary.parent.mkdir(parents=True)
            binary.touch()
            self.assertEqual(uv._uv_executable(), str(binary))

    @unittest.skipUnless(os.name == "nt", "WinGet bootstrap is Windows-only")
    def test_finds_new_winget_uv_link(self):
        with tempfile.TemporaryDirectory() as directory, mock.patch.object(uv.shutil, "which", return_value=None), mock.patch.object(uv.Path, "home", return_value=Path(directory) / "home"), mock.patch.dict(os.environ, {"LOCALAPPDATA": directory}):
            binary = Path(directory) / "Microsoft/WinGet/Links/uv.exe"
            binary.parent.mkdir(parents=True)
            binary.touch()
            self.assertEqual(uv._uv_executable(), str(binary))


class UvResourceTests(unittest.TestCase):
    def test_direct_script_help_needs_no_repository_environment(self):
        environment = dict(os.environ)
        environment.pop("DOTBOT_INSTALL_REPO_ROOT", None)
        result = subprocess.run(
            [sys.executable, str(ROOT / "install/lib/lifecycle/python/uv.py"), "--help"],
            cwd=tempfile.gettempdir(), env=environment, stdin=subprocess.DEVNULL,
            capture_output=True, text=True, timeout=10,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("--source", result.stdout)
        self.assertIn("--env", result.stdout)

    def test_recipe_arguments_reach_backend_for_each_operation(self):
        for operation in ("status", "apply", "upgrade"):
            with self.subTest(operation=operation), mock.patch.object(
                uv, "tool", return_value="current"
            ) as tool, contextlib.redirect_stdout(io.StringIO()) as output:
                result = uv.main([
                    "example-package", "--executable", "example", "--version", "1.2.3",
                    "--env", "UV_PYTHON=3.10", "--env", "UV_PYTHON=>=3.12",
                    "--env", "UV_DEFAULT_INDEX=https://packages.example.com/simple?key=value",
                    operation,
                ])
                self.assertEqual(result, 0)
                self.assertEqual(output.getvalue(), "current\n")
                tool.assert_called_once_with(
                    "example-package", "example", operation=operation, requested_version="1.2.3", source="",
                    env={"UV_PYTHON": ">=3.12", "UV_DEFAULT_INDEX": "https://packages.example.com/simple?key=value"},
                )

    def test_defaults_use_inherited_environment_and_package_command(self):
        with mock.patch.object(uv, "tool", return_value="absent") as tool, contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(uv.main(["example", "status"]), 0)
        tool.assert_called_once_with("example", "example", operation="status", requested_version="", source="", env=None)

    def test_invalid_environment_arguments_fail_before_backend(self):
        for setting in ("MISSING_EQUALS", "=missing-name", "BAD\x00NAME=value"):
            with self.subTest(setting=setting), mock.patch.object(uv, "tool") as tool, contextlib.redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit) as error:
                    uv.main(["example", "--env", setting, "apply"])
                self.assertEqual(error.exception.code, 2)
                tool.assert_not_called()

    def test_git_source_and_version_are_forwarded(self):
        source = "git+https://example.com/team/example.git@v1.2.3"
        with mock.patch.object(uv, "tool", return_value="current") as tool, contextlib.redirect_stdout(io.StringIO()):
            uv.main(["example", "--source", source, "--version", "1.2.3", "status"])
        self.assertEqual(tool.call_args.kwargs["source"], source)
        self.assertEqual(tool.call_args.kwargs["requested_version"], "1.2.3")

    def test_empty_values_are_supported(self):
        with mock.patch.object(uv, "tool", return_value="current") as tool, contextlib.redirect_stdout(io.StringIO()):
            uv.main(["example", "--env", "UV_INDEX=", "status"])
        self.assertEqual(tool.call_args.kwargs["env"], {"UV_INDEX": ""})


if __name__ == "__main__":
    unittest.main()
