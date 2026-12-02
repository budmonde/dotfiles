import importlib.util
import shlex
import unittest
from pathlib import Path
from unittest.mock import patch

try:
    from gi.repository import Gio, GLib
except ImportError:
    Gio = GLib = None

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location(
    "gnome_hotkeys", ROOT / "install/resources/gnome-hotkeys.unix.py"
)
hotkeys = importlib.util.module_from_spec(spec)
spec.loader.exec_module(hotkeys)
EXISTING = "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/fixture/"


@unittest.skipIf(Gio is None, "GNOME Python bindings are not installed")
class GnomeHotkeyTests(unittest.TestCase):
    def setUp(self):
        source = Gio.SettingsSchemaSource.get_default()
        if source is None or any(
            source.lookup(name, True) is None for name in (hotkeys.INPUT, hotkeys.MEDIA, hotkeys.CUSTOM)
        ):
            self.skipTest("GNOME settings schemas are not installed")
        backend = Gio.memory_settings_backend_new()

        def settings(gio, schema, path=None):
            return gio.Settings.new_full(source.lookup(schema, True), backend, path)

        replacement = patch.object(hotkeys, "gsettings", side_effect=settings)
        replacement.start()
        self.addCleanup(replacement.stop)
        self.inputs = settings(Gio, hotkeys.INPUT)
        self.media = settings(Gio, hotkeys.MEDIA)
        self.custom = settings(Gio, hotkeys.CUSTOM, EXISTING)

    def test_replaces_conflicting_caps_options_and_preserves_other_settings(self):
        original_options = [
            "grp:caps_toggle", "grp:alt_caps_toggle", "compose:ralt", "caps:super", "grp_led:caps",
        ]
        self.inputs.set_strv("xkb-options", original_options)
        self.media.set_strv("terminal", ["<Super>Return"])
        self.media.set_strv("hibernate", ["<Super>Pause"])
        self.custom.set_string("binding", "<Super>F6")
        self.custom.set_string("command", "example-app")
        self.media.set_strv("custom-keybindings", [EXISTING])

        self.assertEqual(hotkeys.configure(Gio, GLib, "status", False), "drifted")
        self.assertEqual(self.inputs.get_strv("xkb-options"), original_options)
        self.assertEqual(self.media.get_strv("custom-keybindings"), [EXISTING])
        self.assertEqual(hotkeys.configure(Gio, GLib, "apply", False), "current")
        self.assertEqual(
            self.inputs.get_strv("xkb-options"),
            ["compose:ralt", "grp_led:caps", "caps:escape_shifted_capslock"],
        )
        self.assertEqual(self.media.get_strv("terminal"), ["<Super>Return", "<Primary><Alt>t"])
        self.assertEqual(self.media.get_strv("hibernate"), ["<Super>Pause"])
        self.assertEqual(self.media.get_strv("custom-keybindings"), [EXISTING, hotkeys.HELP_PATH])
        self.assertEqual(self.custom.get_string("command"), "example-app")
        help_binding = hotkeys.gsettings(Gio, hotkeys.CUSTOM, hotkeys.HELP_PATH)
        self.assertEqual(help_binding.get_string("binding"), "<Super>slash")
        command = shlex.split(help_binding.get_string("command"))
        self.assertEqual(command[0], "zenity")
        self.assertNotIn("Hibernate", " ".join(command))
        self.assertEqual(hotkeys.configure(Gio, GLib, "status", False), "current")
        self.assertEqual(hotkeys.configure(Gio, GLib, "apply", False), "current")
        self.assertEqual(self.media.get_strv("custom-keybindings"), [EXISTING, hotkeys.HELP_PATH])

    def test_configures_hibernation_only_when_available(self):
        self.media.set_strv("hibernate", ["<Super>Pause"])
        self.assertEqual(hotkeys.configure(Gio, GLib, "apply", True), "current")
        self.assertEqual(
            self.media.get_strv("hibernate"), ["<Super>Pause", "<Primary><Alt>Pause"]
        )
        help_binding = hotkeys.gsettings(Gio, hotkeys.CUSTOM, hotkeys.HELP_PATH)
        self.assertIn("Ctrl+Alt+Pause: Hibernate", help_binding.get_string("command"))

    def test_custom_shortcut_conflict_leaves_user_settings_untouched(self):
        self.custom.set_string("binding", "<Alt><Control>t")
        self.custom.set_string("command", "example-app")
        self.media.set_strv("custom-keybindings", [EXISTING])
        with self.assertRaisesRegex(hotkeys.InstallerError, "already uses"):
            hotkeys.configure(Gio, GLib, "apply", False)
        self.assertEqual(self.media.get_strv("custom-keybindings"), [EXISTING])
        self.assertEqual(self.custom.get_string("command"), "example-app")
        self.assertNotIn(hotkeys.CAPS_OPTION, self.inputs.get_strv("xkb-options"))
