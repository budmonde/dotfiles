import importlib.util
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

    def test_removes_retired_bindings_and_preserves_other_settings(self):
        original_options = [
            "grp:caps_toggle", "grp:alt_caps_toggle", "compose:ralt", "caps:super", "grp_led:caps",
        ]
        self.inputs.set_strv("xkb-options", original_options)
        terminal = ["<Super>Return", "<Alt><Control>t", "<Primary><Alt>t"]
        self.media.set_strv("terminal", terminal)
        self.media.set_strv("hibernate", ["<Super>Pause"])
        self.custom.set_string("binding", "<Super>F6")
        self.custom.set_string("command", "example-app")
        legacy_help = hotkeys.gsettings(Gio, hotkeys.CUSTOM, hotkeys.HELP_PATH)
        legacy_help.set_string("name", hotkeys.HELP_NAME)
        legacy_help.set_string("binding", "<Super>slash")
        legacy_help.set_string("command", "zenity --info")
        self.media.set_strv("custom-keybindings", [EXISTING, hotkeys.HELP_PATH])

        self.assertEqual(hotkeys.configure(Gio, GLib, "status", False), "drifted")
        self.assertEqual(self.inputs.get_strv("xkb-options"), original_options)
        self.assertEqual(self.media.get_strv("terminal"), terminal)
        self.assertEqual(self.media.get_strv("custom-keybindings"), [EXISTING, hotkeys.HELP_PATH])
        self.assertEqual(hotkeys.configure(Gio, GLib, "apply", False), "current")
        self.assertEqual(
            self.inputs.get_strv("xkb-options"),
            ["compose:ralt", "grp_led:caps", "caps:escape_shifted_capslock"],
        )
        self.assertEqual(self.media.get_strv("terminal"), ["<Super>Return"])
        self.assertEqual(self.media.get_strv("hibernate"), ["<Super>Pause"])
        self.assertEqual(self.media.get_strv("custom-keybindings"), [EXISTING])
        self.assertEqual(self.custom.get_string("command"), "example-app")
        for key in ("name", "binding", "command"):
            self.assertIsNone(legacy_help.get_user_value(key))
        self.assertEqual(hotkeys.configure(Gio, GLib, "status", False), "current")
        self.assertEqual(hotkeys.configure(Gio, GLib, "apply", False), "current")
        self.assertEqual(self.media.get_strv("custom-keybindings"), [EXISTING])

    def test_configures_hibernation_only_when_available(self):
        self.media.set_strv("terminal", ["<Primary><Alt>t"])
        self.media.set_strv("custom-keybindings", [])
        self.media.set_strv("hibernate", ["<Super>Pause"])
        self.assertEqual(hotkeys.configure(Gio, GLib, "apply", True), "current")
        self.assertEqual(
            self.media.get_strv("hibernate"), ["<Super>Pause", "<Primary><Alt>Pause"]
        )
        self.assertEqual(self.media.get_strv("terminal"), [])
        self.assertEqual(self.media.get_strv("custom-keybindings"), [])

    def test_custom_shortcut_conflict_leaves_user_settings_untouched(self):
        self.custom.set_string("binding", "<Alt><Control>Pause")
        self.custom.set_string("command", "example-app")
        self.media.set_strv("custom-keybindings", [EXISTING])
        with self.assertRaisesRegex(hotkeys.InstallerError, "already uses"):
            hotkeys.configure(Gio, GLib, "apply", True)
        self.assertEqual(self.media.get_strv("custom-keybindings"), [EXISTING])
        self.assertEqual(self.custom.get_string("command"), "example-app")
        self.assertNotIn(hotkeys.CAPS_OPTION, self.inputs.get_strv("xkb-options"))

    def test_preserves_user_bindings_with_the_retired_accelerators(self):
        self.custom.set_string("binding", "<Alt><Control>t")
        help_slot = hotkeys.gsettings(Gio, hotkeys.CUSTOM, hotkeys.HELP_PATH)
        help_slot.set_string("name", "User shortcut")
        help_slot.set_string("binding", "<Super>slash")
        self.media.set_strv("custom-keybindings", [EXISTING, hotkeys.HELP_PATH])

        self.assertEqual(hotkeys.configure(Gio, GLib, "apply", True), "current")
        self.assertEqual(self.media.get_strv("custom-keybindings"), [EXISTING, hotkeys.HELP_PATH])
        self.assertEqual(self.custom.get_string("binding"), "<Alt><Control>t")
        self.assertEqual(help_slot.get_string("binding"), "<Super>slash")

    def test_clears_an_owned_help_entry_that_is_already_detached(self):
        self.assertEqual(hotkeys.configure(Gio, GLib, "apply", False), "current")
        legacy_help = hotkeys.gsettings(Gio, hotkeys.CUSTOM, hotkeys.HELP_PATH)
        legacy_help.set_string("name", hotkeys.HELP_NAME)
        legacy_help.set_string("command", "zenity --info")

        self.assertEqual(hotkeys.configure(Gio, GLib, "status", False), "drifted")
        self.assertEqual(hotkeys.configure(Gio, GLib, "apply", False), "current")
        self.assertIsNone(legacy_help.get_user_value("command"))
        self.assertIsNone(legacy_help.get_user_value("name"))
