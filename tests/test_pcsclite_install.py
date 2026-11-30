import hashlib
import importlib.util
import io
import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock


ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("pcsclite_installer", ROOT / "install/resources/pcsclite.unix.py")
INSTALLER = importlib.util.module_from_spec(spec)
spec.loader.exec_module(INSTALLER)


class PcscliteInstallerTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.home = Path(self.directory.name)
        self.data = self.home / "data"
        self.link = self.home / ".local/lib/libpcsclite.so.1"
        self.package = b"verified package fixture"
        self.checksum = hashlib.sha256(self.package).hexdigest()
        for patch in (
            mock.patch.dict(os.environ, HOME=str(self.home), XDG_DATA_HOME=str(self.data)),
            mock.patch.object(INSTALLER.sys, "platform", "linux"),
            mock.patch.object(INSTALLER.platform, "machine", return_value="x86_64"),
            mock.patch.object(INSTALLER.platform, "libc_ver", return_value=("glibc", "2.39")),
            mock.patch.object(INSTALLER.shutil, "which", return_value="/usr/bin/dpkg-deb"),
            mock.patch.object(INSTALLER, "loadable", side_effect=lambda path: Path(path).is_file()),
        ):
            patch.start()
            self.addCleanup(patch.stop)

    def extract(self, command, **_):
        self.assertEqual(command[:2], ["dpkg-deb", "-x"])
        self.assertEqual(Path(command[2]).read_bytes(), self.package)
        library = Path(command[3]) / "usr/lib/x86_64-linux-gnu/libpcsclite.so.1"
        library.parent.mkdir(parents=True)
        library.write_bytes(b"library fixture")
        return subprocess.CompletedProcess(command, 0)

    def apply(self, version="2.0.3-1build1", checksum=None, operation="apply"):
        return INSTALLER.install(operation, version, checksum or self.checksum)

    def test_absent_status_is_read_only(self):
        with mock.patch.object(INSTALLER.urllib.request, "urlopen") as download:
            self.assertEqual(self.apply(operation="status"), "absent")
            download.assert_not_called()
        self.assertEqual(list(self.home.iterdir()), [])

    def test_apply_publishes_loadable_link_and_repeat_is_offline(self):
        with mock.patch.object(INSTALLER.urllib.request, "urlopen", return_value=io.BytesIO(self.package)) as download, \
             mock.patch.object(INSTALLER.subprocess, "run", side_effect=self.extract):
            self.assertEqual(self.apply(), "current")
            self.assertTrue(self.link.is_symlink())
            self.assertEqual(self.link.read_bytes(), b"library fixture")
            self.assertEqual(self.apply(), "current")
            self.assertEqual(self.apply(operation="upgrade"), "current")
            self.assertEqual(self.apply(operation="status"), "current")
            self.assertEqual(download.call_count, 1)

    def test_checksum_failure_preserves_previous_installation(self):
        with mock.patch.object(INSTALLER.urllib.request, "urlopen", return_value=io.BytesIO(self.package)), \
             mock.patch.object(INSTALLER.subprocess, "run", side_effect=self.extract):
            self.apply()
        previous = self.link.readlink()
        with mock.patch.object(INSTALLER.urllib.request, "urlopen", return_value=io.BytesIO(b"wrong package")), \
             mock.patch.object(INSTALLER.subprocess, "run") as extract:
            with self.assertRaisesRegex(INSTALLER.InstallerError, "SHA-256 mismatch"):
                self.apply(version="2.0.4-1")
            extract.assert_not_called()
        self.assertEqual(self.link.readlink(), previous)
        self.assertEqual(self.link.read_bytes(), b"library fixture")

    def test_transport_failure_uses_second_mirror(self):
        with mock.patch.object(INSTALLER.urllib.request, "urlopen", side_effect=[
            ConnectionResetError("connection reset"), io.BytesIO(self.package),
        ]) as download, mock.patch.object(INSTALLER.subprocess, "run", side_effect=self.extract):
            self.assertEqual(self.apply(), "current")
            self.assertEqual(download.call_count, 2)
            self.assertTrue(self.link.is_file())

    def test_unowned_library_is_preserved(self):
        self.link.parent.mkdir(parents=True)
        self.link.write_bytes(b"another manager's library")
        with mock.patch.object(INSTALLER.urllib.request, "urlopen") as download:
            self.assertEqual(self.apply(), "unsupported")
            download.assert_not_called()
        self.assertEqual(self.link.read_bytes(), b"another manager's library")

    def test_failed_candidate_does_not_publish(self):
        with mock.patch.object(INSTALLER.urllib.request, "urlopen", return_value=io.BytesIO(self.package)), \
             mock.patch.object(INSTALLER.subprocess, "run", side_effect=self.extract), \
             mock.patch.object(INSTALLER, "loadable", return_value=False):
            with self.assertRaisesRegex(INSTALLER.InstallerError, "cannot load"):
                self.apply()
        self.assertFalse(self.link.is_symlink())
        self.assertEqual(list((self.data / "dotfiles/pcsclite").iterdir()), [])

    def test_unsupported_runtime_does_not_download(self):
        with mock.patch.object(INSTALLER.platform, "libc_ver", return_value=("glibc", "2.31")), \
             mock.patch.object(INSTALLER.urllib.request, "urlopen") as download:
            self.assertEqual(self.apply(), "unsupported")
            download.assert_not_called()


if __name__ == "__main__":
    unittest.main()
