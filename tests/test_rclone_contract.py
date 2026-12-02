import os
import platform
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
RELEASE_ARCH = {"x86_64": "amd64", "aarch64": "arm64", "arm64": "arm64"}.get(platform.machine())


@unittest.skipUnless(
    platform.system() == "Linux" and RELEASE_ARCH and shutil.which("unzip"),
    "The rclone release fixture requires Linux x86_64 or ARM64 and unzip",
)
class RcloneContractTests(unittest.TestCase):
    def test_apply_installs_managed_copy_with_host_binary_on_path(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            host_bin = home / "host-bin"
            host_bin.mkdir()
            host = host_bin / "rclone"
            host.write_text('#!/bin/sh\nprintf "rclone v1.67.0\\n"\n')
            host.chmod(0o755)
            archive = home / "release.zip"
            release_name = f"rclone-v1.70.0-linux-{RELEASE_ARCH}"
            release = zipfile.ZipInfo(f"{release_name}/rclone")
            release.create_system = 3
            release.external_attr = 0o100755 << 16
            with zipfile.ZipFile(archive, "w") as output:
                output.writestr(release, '#!/bin/sh\nprintf "rclone v1.70.0\\n"\n')

            curl = host_bin / "curl"
            curl.write_text("""#!/bin/sh
printf '%s\\n' "$2" >> "$DOWNLOAD_LOG"
case "$2" in
    https://api.github.com/repos/rclone/rclone/releases/latest)
        exit 22
        ;;
    https://downloads.rclone.org/version.txt)
        printf 'rclone v1.70.0\\n'
        ;;
    https://github.com/rclone/rclone/releases/download/v1.70.0/"$FIXTURE_RELEASE".zip)
        cp "$RELEASE_ARCHIVE" "$4"
        ;;
    *) exit 1 ;;
esac
""")
            curl.chmod(0o755)
            managed_bin = home / ".local/bin"
            log = home / "downloads.log"
            env = {
                "HOME": str(home),
                "PATH": os.pathsep.join((str(managed_bin), str(host_bin), os.defpath)),
                "DOTBOT_INSTALL_REPO_ROOT": str(ROOT),
                "DOWNLOAD_LOG": str(log),
                "RELEASE_ARCHIVE": str(archive),
                "FIXTURE_RELEASE": release_name,
                "TMPDIR": str(home),
            }
            installer = ["bash", str(ROOT / "install/resources/rclone.sh")]
            check = [
                sys.executable, str(ROOT / "envtest/envtest.py"), "--root", str(ROOT),
                "-c", str(ROOT / "recipes/00-base/test.conf.yaml"), "--check", "rclone",
            ]

            def run(*command):
                return subprocess.run(command, env=env, capture_output=True, text=True)

            status = run(*installer, "status")
            self.assertEqual((status.returncode, status.stdout), (0, "absent\n"), status.stderr)
            self.assertFalse(log.exists())
            rejected = run(*check)
            self.assertEqual(rejected.returncode, 1, rejected.stdout + rejected.stderr)
            self.assertIn("PATH: rclone", rejected.stdout)

            installed = run(*installer, "apply")
            self.assertEqual((installed.returncode, installed.stdout), (0, "current\n"), installed.stderr)
            self.assertEqual(run("rclone", "version").stdout, "rclone v1.70.0\n")
            self.assertEqual(run(str(host), "version").stdout, "rclone v1.67.0\n")
            verified = run(*check)
            self.assertEqual(verified.returncode, 0, verified.stdout + verified.stderr)

            repeated = run(*installer, "apply")
            self.assertEqual((repeated.returncode, repeated.stdout), (0, "current\n"), repeated.stderr)
            self.assertEqual(len(log.read_text().splitlines()), 3)

            installed_binary = managed_bin / "rclone"
            installed_binary.write_text("#!/bin/sh\nexit 1\n")
            self.assertEqual(run(*installer, "status").stdout, "drifted\n")
            self.assertEqual(run(*check).returncode, 1)
            repaired = run(*installer, "apply")
            self.assertEqual((repaired.returncode, repaired.stdout), (0, "current\n"), repaired.stderr)
            self.assertEqual(run("rclone", "version").stdout, "rclone v1.70.0\n")
