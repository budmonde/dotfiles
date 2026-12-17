import contextlib
import io
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock


ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import orchestrate


class PostTestHookTests(unittest.TestCase):
    def invoke(self, test_status=0, hook_status=0, arguments=(), hook="/path with spaces/publish", error=None):
        environment = {"PATH": os.defpath, "DOTFILES_MACHINE_ID": "workstation", "ENVTEST_LOG_DIRECTORY": "/logs"}
        if hook is not None:
            environment["DOTFILES_TEST_POST_HOOK"] = hook
        results = [subprocess.CompletedProcess([], test_status)]
        if hook is not None:
            results.append(error or subprocess.CompletedProcess([], hook_status))
        output = io.StringIO()
        with mock.patch.object(orchestrate, "initialize_envtest"), mock.patch.object(
            orchestrate, "recipe_environment", return_value=environment,
        ), mock.patch.object(orchestrate.subprocess, "run", side_effect=results) as run, \
             contextlib.redirect_stderr(output), contextlib.redirect_stdout(io.StringIO()):
            status = orchestrate.run_test(ROOT, [("00-base", ["base.yaml"])], list(arguments))
        return status, run.call_args_list, output.getvalue()

    def test_disabled_by_default(self):
        status, calls, output = self.invoke(hook=None)
        self.assertEqual(status, 0)
        self.assertEqual(len(calls), 1)
        self.assertEqual(output, "")

    def test_plan_and_recipe_use_the_same_suites_with_one_hook_per_run(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            (root / ".install-recipes").write_text("00-base\n10-dev\n", encoding="utf-8")
            for name in ("00-base", "10-dev"):
                recipe = root / "recipes" / name
                recipe.mkdir(parents=True)
                (recipe / "before.conf.yaml").touch()
                (recipe / "test.conf.yaml").touch()
            dev_dir = root / "recipes" / "10-dev"
            (dev_dir / "windows.test.conf.yaml").touch()

            def run(command, **kwargs):
                status = 1 if "00-base" in command else 0
                return subprocess.CompletedProcess(command, status)

            def invoke(*arguments):
                environment = {"PATH": os.defpath, "DOTFILES_TEST_POST_HOOK": "publish"}
                with mock.patch.object(orchestrate, "initialize_envtest"), mock.patch.object(
                    orchestrate, "recipe_environment", return_value=environment,
                ), mock.patch.object(orchestrate.subprocess, "run", side_effect=run) as runner, \
                     contextlib.redirect_stdout(io.StringIO()):
                    status = orchestrate.main(["test", *arguments], root, "windows")
                return status, runner.call_args_list

            status, plan = invoke()
            self.assertEqual(status, 1)
            self.assertEqual(len(plan), 3)
            self.assertIn("00-base", plan[0].args[0])
            self.assertEqual(plan[-1].args[0], ["publish"])
            self.assertEqual(plan[-1].kwargs["env"]["DOTFILES_TEST_EXIT_CODE"], "1")
            status, single = invoke("--recipe", "dev")
            self.assertEqual(status, 0)
            self.assertEqual(len(single), 2)
            dev = single[0].args[0]
            self.assertEqual(plan[1].args[0], dev)
            self.assertEqual(dev[dev.index("--repository"):], [
                "--repository", "dotfiles", "--suite", "10-dev",
                "--config", str(dev_dir / "test.conf.yaml"),
                "--config", str(dev_dir / "windows.test.conf.yaml"),
            ])
            _, partial = invoke("--check", "git", "--check", "make")
            self.assertEqual(len(partial), 1)
            self.assertEqual(partial[0].args[0].count("--config"), 3)
            self.assertNotIn("--suite", partial[0].args[0])

    def test_manual_report_names_cannot_override_recipe_identity(self):
        for option in ("--suite=default", "--repository=other"):
            with self.subTest(option=option), self.assertRaises(orchestrate.RecipeError):
                self.invoke(arguments=[option])

    def test_full_suite_hook_receives_context_on_success_and_failure(self):
        for test_status in (0, 1):
            with self.subTest(test_status=test_status):
                status, calls, output = self.invoke(test_status=test_status)
                self.assertEqual(status, test_status)
                self.assertEqual(len(calls), 2)
                self.assertEqual(calls[1].args[0], ["/path with spaces/publish"])
                self.assertEqual(calls[1].kwargs["cwd"], str(ROOT))
                environment = calls[1].kwargs["env"]
                self.assertEqual(environment["ENVTEST_MACHINE_ID"], "workstation")
                self.assertEqual(environment["ENVTEST_LOG_DIRECTORY"], "/logs")
                self.assertEqual(environment["DOTFILES_TEST_EXIT_CODE"], str(test_status))
                self.assertNotIn("DOTFILES_TEST_EXIT_CODE", calls[0].kwargs["env"])
                self.assertEqual(output, "")

    def test_hook_failure_does_not_replace_test_status(self):
        for test_status in (0, 1):
            for error in (None, FileNotFoundError("missing hook")):
                with self.subTest(test_status=test_status, error=error):
                    status, calls, output = self.invoke(test_status=test_status, hook_status=7, error=error)
                    self.assertEqual(status, test_status)
                    self.assertEqual(len(calls), 2)
                    self.assertIn("warning:", output)

    def test_targeted_listing_and_invalid_invocations_skip_hook(self):
        for arguments, test_status in (
            (("--check", "git"), 0), (("--check=git",), 1),
            (("--list-checks",), 0), (("--help",), 0), (("-h",), 0),
            (("--version",), 0), (("--invalid",), 2), ((), -15),
        ):
            with self.subTest(arguments=arguments, test_status=test_status):
                status, calls, output = self.invoke(arguments=arguments, test_status=test_status)
                self.assertEqual(status, test_status)
                self.assertEqual(len(calls), 1)
                self.assertEqual(output, "")


if __name__ == "__main__":
    unittest.main()
