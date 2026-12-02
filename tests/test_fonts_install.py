import importlib.util
import os
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock


ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("font_installer", ROOT / "install/resources/fonts.unix.py")
INSTALLER = importlib.util.module_from_spec(spec)
spec.loader.exec_module(INSTALLER)


class FontInstallerTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.data = Path(directory.name)
        self.bundle = INSTALLER.BUNDLES[0]
        self.destination = self.data / "fonts/dotfiles" / self.bundle.name
        self.discovered = False
        self.fail_refresh = False
        for patch in (
            mock.patch.dict(os.environ, XDG_DATA_HOME=str(self.data)),
            mock.patch.object(INSTALLER.sys, "platform", "linux"),
            mock.patch.object(INSTALLER, "BUNDLES", (self.bundle,)),
            mock.patch.object(INSTALLER.shutil, "which", return_value="/usr/bin/fontconfig"),
            mock.patch.object(INSTALLER, "capture", side_effect=self.fontconfig),
            mock.patch.object(INSTALLER, "diagnostic"),
        ):
            patch.start()
            self.addCleanup(patch.stop)

    def fontconfig(self, command):
        tool = command[0]
        if tool == "fc-cache":
            if self.fail_refresh:
                return subprocess.CompletedProcess(command, 1, "", "cache failure")
            self.discovered = True
        elif tool == "fc-scan" or tool == "fc-list" and self.discovered:
            return subprocess.CompletedProcess(command, 0, "Cascadia Code NF\n", "")
        return subprocess.CompletedProcess(command, 0, "", "")

    def download(self, bundle, archive):
        self.assertEqual(bundle, self.bundle)
        with zipfile.ZipFile(archive, "w") as package:
            package.writestr("ttf/CascadiaCodeNF.ttf", b"fixture font bytes")

    def test_retries_failed_cache_refresh_without_downloading_again(self):
        self.fail_refresh = True
        with mock.patch.object(INSTALLER, "download_bundle", side_effect=self.download) as download:
            with self.assertRaisesRegex(INSTALLER.InstallerError, "refresh the font cache"):
                INSTALLER.fonts("apply", "")
            self.assertEqual(INSTALLER.fonts("status", ""), "absent")
            self.fail_refresh = False
            self.assertEqual(INSTALLER.fonts("apply", ""), "current")
            self.assertEqual(INSTALLER.fonts("status", ""), "current")
            download.assert_called_once()

    def test_leaves_existing_unowned_directory_untouched(self):
        self.destination.mkdir(parents=True)
        unmanaged = self.destination / "unrelated"
        unmanaged.write_bytes(b"keep")
        with mock.patch.object(INSTALLER, "download_bundle") as download:
            with self.assertRaisesRegex(INSTALLER.InstallerError, "not managed by Dotfiles"):
                INSTALLER.fonts("apply", "")
            download.assert_not_called()
        self.assertEqual(unmanaged.read_bytes(), b"keep")

    def test_leaves_altered_bundle_untouched(self):
        self.fail_refresh = True
        with mock.patch.object(INSTALLER, "download_bundle", side_effect=self.download) as download:
            with self.assertRaisesRegex(INSTALLER.InstallerError, "refresh the font cache"):
                INSTALLER.fonts("apply", "")
            installed = self.destination / "CascadiaCodeNF.ttf"
            installed.write_bytes(b"user changed")
            self.fail_refresh = False
            with self.assertRaisesRegex(INSTALLER.InstallerError, "bundle has changed"):
                INSTALLER.fonts("apply", "")
            download.assert_called_once()
        self.assertEqual(installed.read_bytes(), b"user changed")


if __name__ == "__main__":
    unittest.main()
