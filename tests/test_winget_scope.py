import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
import uuid


ROOT = Path(__file__).resolve().parents[1]
POWERSHELL = shutil.which("pwsh") or shutil.which("powershell")


@unittest.skipUnless(os.name == "nt" and POWERSHELL, "Windows PowerShell resource")
class WinGetScopeTests(unittest.TestCase):
    def setUp(self):
        # Inherit user access. An elevated Python's mode-0700 temp directory
        # can deny the non-admin desktop access to the resource under test.
        temp = Path(tempfile.gettempdir()).resolve()
        root = temp / f"winget resource {uuid.uuid4()}"
        root.mkdir()
        self.assertEqual(root.resolve().parent, temp)
        self.addCleanup(shutil.rmtree, root)
        self.resource = root / "resources/winget.ps1"
        self.resource.parent.mkdir()
        shutil.copyfile(ROOT / "install/resources/winget.ps1", self.resource)
        lifecycle = root / "lib/lifecycle"
        shutil.copytree(ROOT / "install/lib/lifecycle/powershell", lifecycle / "powershell")
        # Both the caller and Explorer load this copy. Only the WinGet executable is faked.
        (lifecycle / "PowerShell.psm1").write_text(r"""
. "$PSScriptRoot/powershell/Core.ps1"
. "$PSScriptRoot/powershell/WinGet.ps1"
function Get-Command {
    [CmdletBinding()] param($Name, $CommandType)
    [pscustomobject]@{ Path = 'fake-winget' }
}
function Invoke-DotbotCapturedCommand($FilePath, $ArgumentList) {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    if ([Security.Principal.WindowsPrincipal]::new($identity).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'WinGet was called with elevation'
    }
    if ($ArgumentList -contains '--scope') { throw 'Unexpected scope override' }
    $id = $ArgumentList[2]
    if ($ArgumentList[0] -eq 'list') {
        if ($ArgumentList -contains '--version') { throw 'Invalid list option' }
        if ($id -eq 'Example.Missing' -and !$script:installed) {
            return @{ ExitCode = -1978335212; Output = 'No installed package found' }
        }
        return @{ ExitCode = 0; Output = "Example [$id]`nVersion: 1.2.3" }
    }
    if ($id -eq 'Example.Error') { return @{ ExitCode = 17; Output = 'failed upgrade' } }
    $script:installed = $true
    return @{ ExitCode = 0; Output = $ArgumentList -join ' ' }
}
""", encoding="utf-8")

    def run_resource(self, *args):
        return subprocess.run(
            [POWERSHELL, "-NoProfile", "-NonInteractive", "-File", str(self.resource), *args],
            capture_output=True, text=True, timeout=40,
        )

    def test_status_reports_present_and_absent_without_mutation(self):
        for package, state in (("Example.App", "current"), ("Example.Missing", "absent")):
            result = self.run_resource(package, "status")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.strip(), state)
            self.assertEqual(result.stderr, "")

    def test_status_reads_the_installed_version_without_mutation(self):
        for pin, state in (("1.2.3", "current"), ("1.2.30", "drifted")):
            result = self.run_resource("Example.App", "-RequestedVersion", pin, "status")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.strip(), state)
            self.assertEqual(result.stderr, "")

    def test_apply_and_upgrade_use_the_user_process_for_the_entire_operation(self):
        for package, operation, verb in (("Example.Missing", "apply", "install"),
                                         ("Example.App", "upgrade", "upgrade")):
            result = self.run_resource(package, operation)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.strip(), "current")
            self.assertIn(f"{verb} --id {package} --exact", result.stderr)

    def test_failure_preserves_diagnostics_and_fails_the_resource(self):
        result = self.run_resource("Example.Error", "upgrade")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")
        self.assertIn("failed upgrade", result.stderr)
        self.assertIn("exit code 17", result.stderr)
