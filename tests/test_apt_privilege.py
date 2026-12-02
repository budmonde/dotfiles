import os
from pathlib import Path
import selectors
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(os.name != "nt" and shutil.which("bash"), "Requires Unix Bash")
class AptPrivilegeTests(unittest.TestCase):
    def run_lifecycle(
        self, operation, *, installed=False, sudo_ready=False, update_works=True, install_needs_terminal=False
    ):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory)
            result = subprocess.run(
                ["bash", "-c", r"""
set -euo pipefail
source "$1/install/lib/lifecycle/bash.sh"
apt-get() { return 99; }
dpkg-query() {
    if [ "$TEST_INSTALLED" = 1 ] || [ -f "$XDG_STATE_HOME/installed" ]; then
        printf 'install ok installed 1\n'
    else
        return 1
    fi
}
apt-cache() {
    if [ "$1" = policy ]; then
        printf '  Candidate: 1\n'
    fi
}
sudo() {
    # This policy grants only the actual apt-get calls. Anything else fails.
    if [ "$*" = "-n apt-get update" ]; then
        if [ "$TEST_SUDO_READY" != 1 ]; then
            printf 'denied\n' >> "$XDG_STATE_HOME/operations"
            printf 'sudo: a password is required\n' >&2
            return 1
        fi
        printf 'update\n' >> "$XDG_STATE_HOME/operations"
        if [ "$TEST_UPDATE_WORKS" != 1 ]; then
            printf 'E: Unable to fetch package indexes\n' >&2
            return 100
        fi
    elif [ "$*" = "-n apt-get install -y fixture" ]; then
        printf 'install\n' >> "$XDG_STATE_HOME/operations"
        if [ "$TEST_INSTALL_NEEDS_TERMINAL" = 1 ]; then
            printf 'sudo: a terminal is required to read the password\n' >&2
            return 1
        fi
        touch "$XDG_STATE_HOME/installed"
    else
        return 99
    fi
}
installer_apt_package fixture "$2"
""", "bash", str(ROOT), operation],
                env={
                    **os.environ,
                    "XDG_STATE_HOME": directory,
                    "TEST_INSTALLED": str(int(installed)),
                    "TEST_SUDO_READY": str(int(sudo_ready)),
                    "TEST_UPDATE_WORKS": str(int(update_works)),
                    "TEST_INSTALL_NEEDS_TERMINAL": str(int(install_needs_terminal)),
                },
                capture_output=True,
                text=True,
                timeout=10,
            )
            log = state / "operations"
            stamp = state / "dotbot-install/apt/updated"
            return result, log.read_text().splitlines() if log.exists() else [], stamp.exists()

    def test_sudo_refusal_prints_recovery_without_apt_mutation_or_stamp(self):
        for operation in ("apply", "upgrade"):
            with self.subTest(operation=operation):
                result, operations, stamp = self.run_lifecycle(operation)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(result.stdout, "")
                self.assertIn("sudo: a password is required", result.stderr)
                self.assertIn("sudo -v", result.stderr)
                self.assertEqual(operations, ["denied"])
                self.assertFalse(stamp)

    def test_status_and_current_apply_do_not_require_sudo(self):
        for installed, operation, expected in (
            (False, "status", "absent"),
            (True, "apply", "current"),
        ):
            with self.subTest(operation=operation):
                result, operations, stamp = self.run_lifecycle(operation, installed=installed)
                self.assertEqual((result.returncode, result.stdout.strip()), (0, expected))
                self.assertEqual(operations, [])
                self.assertFalse(stamp)

    def test_command_scoped_sudo_grant_installs_and_reports_final_state(self):
        result, operations, stamp = self.run_lifecycle("apply", sudo_ready=True)
        self.assertEqual((result.returncode, result.stdout), (0, "current\n"))
        self.assertEqual(operations, ["update", "install"])
        self.assertTrue(stamp)

    def test_failed_apt_update_does_not_install_or_stamp(self):
        result, operations, stamp = self.run_lifecycle(
            "apply", sudo_ready=True, update_works=False
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("E: Unable to fetch package indexes", result.stderr)
        self.assertNotIn("sudo -v", result.stderr)
        self.assertEqual(operations, ["update"])
        self.assertFalse(stamp)

    def test_sudo_terminal_error_on_install_preserves_failure_and_reports_recovery(self):
        result, operations, stamp = self.run_lifecycle(
            "apply", sudo_ready=True, install_needs_terminal=True
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")
        self.assertIn("sudo: a terminal is required to read the password", result.stderr)
        self.assertIn("sudo -v", result.stderr)
        self.assertEqual(operations, ["update", "install"])
        self.assertTrue(stamp)

    def test_direct_apt_prompt_streams_without_newline_and_preserves_command_status(self):
        prompt = "Waiting to finish fixture update: "
        with tempfile.TemporaryDirectory() as directory:
            with subprocess.Popen(
                ["bash", "-c", r"""
set -euo pipefail
source "$1/install/lib/lifecycle/bash.sh"
prompt="$2"
sudo() {
    printf '%s' "$prompt" >&2
    read -r release
    return 100
}
installer_apt_sudo update
""", "bash", str(ROOT), prompt],
                env={**os.environ, "TMPDIR": directory},
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            ) as process, selectors.DefaultSelector() as streams:
                try:
                    streams.register(process.stderr, selectors.EVENT_READ)
                    self.assertTrue(streams.select(timeout=5), "APT prompt waited for a newline")
                    self.assertEqual(process.stderr.read(len(prompt)), prompt)
                    self.assertIsNone(process.poll())
                    diagnostic, = Path(directory).iterdir()
                    self.assertEqual(diagnostic.stat().st_mode & 0o777, 0o600)
                    _, stderr = process.communicate(input="continue\n", timeout=5)
                    self.assertEqual(process.returncode, 100)
                    self.assertEqual(stderr, "")
                    self.assertEqual(list(Path(directory).iterdir()), [])
                finally:
                    if process.poll() is None:
                        process.stdin.close()
                        process.kill()
                        process.wait()
