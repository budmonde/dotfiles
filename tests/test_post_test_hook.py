import contextlib
import io
import os
from pathlib import Path
import subprocess
import sys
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
             contextlib.redirect_stderr(output):
            status = orchestrate.run_test(ROOT, [], list(arguments))
        return status, run.call_args_list, output.getvalue()

    def test_disabled_by_default(self):
        status, calls, output = self.invoke(hook=None)
        self.assertEqual(status, 0)
        self.assertEqual(len(calls), 1)
        self.assertEqual(output, "")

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
            (("--invalid",), 2), ((), -15),
        ):
            with self.subTest(arguments=arguments, test_status=test_status):
                status, calls, output = self.invoke(arguments=arguments, test_status=test_status)
                self.assertEqual(status, test_status)
                self.assertEqual(len(calls), 1)
                self.assertEqual(output, "")


if __name__ == "__main__":
    unittest.main()
