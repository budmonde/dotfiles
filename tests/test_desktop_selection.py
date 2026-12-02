import sys
import unittest
from pathlib import Path
from unittest.mock import patch

from install.select import host

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "install/lib"))
from recipe_resolver import resolve_fragments


class DesktopSelectionTests(unittest.TestCase):
    def test_only_native_ubuntu_gnome_graphical_sessions_apply(self):
        for operating_system, runtime, distro, session, desktop, display, expected in (
            ("linux", "native", "ubuntu", "x11", "ubuntu:GNOME", "DISPLAY", True),
            ("linux", "native", "'ubuntu'", "wayland", "GNOME", "WAYLAND_DISPLAY", True),
            ("linux", "native", "ubuntu", "x11", "GNOME", "", False),
            ("linux", "native", "ubuntu", "tty", "GNOME", "DISPLAY", False),
            ("linux", "native", "ubuntu", "x11", "KDE", "DISPLAY", False),
            ("linux", "native", "debian", "x11", "GNOME", "DISPLAY", False),
            ("linux", "wsl", "ubuntu", "x11", "GNOME", "DISPLAY", False),
            ("macos", "native", "ubuntu", "x11", "GNOME", "DISPLAY", False),
        ):
            with self.subTest(system=operating_system, runtime=runtime, distro=distro,
                              session=session, desktop=desktop, display=display):
                env = {"XDG_SESSION_TYPE": session, "XDG_CURRENT_DESKTOP": desktop}
                if display:
                    env[display] = "fixture display"
                with patch.dict(host.os.environ, env, clear=True), patch.object(
                    host, "operating_system", return_value=operating_system
                ), patch.object(host, "unix_runtime", return_value=runtime), patch.object(
                    host.Path, "read_text", return_value=f"ID={distro}\n"
                ):
                    self.assertEqual(host.ubuntu_gnome_session(), expected)

    def test_selector_pairs_install_and_test_and_leaves_other_hosts_unmanaged(self):
        directory = ROOT / "recipes/50-desktop"
        for signal in ("yes", "no"):
            with self.subTest(signal=signal), patch("recipe_resolver._probe", return_value=signal):
                fragments = resolve_fragments(ROOT, directory, "unix")
                if signal == "yes":
                    self.assertEqual(fragments.install, ["recipes/50-desktop/unix/ubuntu-gnome.conf.yaml"])
                    self.assertEqual(fragments.test, ["recipes/50-desktop/unix/ubuntu-gnome.test.conf.yaml"])
                else:
                    self.assertIsNone(fragments)
        windows = resolve_fragments(ROOT, directory, "windows")
        self.assertEqual(windows.install, ["recipes/50-desktop/windows.conf.yaml"])
        self.assertEqual(windows.test, ["recipes/50-desktop/windows.test.conf.yaml"])
