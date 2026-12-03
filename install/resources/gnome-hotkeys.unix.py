#!/usr/bin/python3
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))
from lifecycle.python.core import InstallerError, diagnostic, main


INPUT = "org.gnome.desktop.input-sources"
MEDIA = "org.gnome.settings-daemon.plugins.media-keys"
CUSTOM = MEDIA + ".custom-keybinding"
HELP_PATH = "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/dotfiles-shortcuts/"
HELP_NAME = "Dotfiles shortcuts"
CAPS_OPTION = "caps:escape_shifted_capslock"
RETIRED_TERMINAL = "<Primary><Alt>t"
HIBERNATE = "<Primary><Alt>Pause"


def gsettings(Gio, schema_id, path=None):
    default_source = Gio.SettingsSchemaSource.get_default()
    schema = default_source.lookup(schema_id, True) if default_source else None
    if schema is None:
        raise InstallerError(f"GNOME settings schema is unavailable: {schema_id}")
    return Gio.Settings.new_full(schema, None, path)


def can_hibernate(Gio, GLib):
    try:
        connection = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)
        answer = connection.call_sync(
            "org.freedesktop.login1", "/org/freedesktop/login1",
            "org.freedesktop.login1.Manager", "CanHibernate", None,
            GLib.VariantType.new("(s)"), Gio.DBusCallFlags.NONE, 2000, None,
        )
        return answer.unpack() == ("yes",)
    except GLib.Error:
        return False


def accelerator(value):
    *modifiers, key = value.casefold().split(">")
    aliases = {"primary": "control", "ctrl": "control"}
    return frozenset(aliases.get(modifier[1:], modifier[1:]) for modifier in modifiers), key


def add_accelerator(options, desired):
    if any(accelerator(value) == accelerator(desired) for value in options):
        return options
    return [value for value in options if value] + [desired]


def pending_settings(Gio, hibernate):
    inputs = gsettings(Gio, INPUT)
    media = gsettings(Gio, MEDIA)
    legacy_help = gsettings(Gio, CUSTOM, HELP_PATH)
    retire_help = legacy_help.get_string("name") == HELP_NAME
    custom_paths = media.get_strv("custom-keybindings")
    retained_paths = []
    for path in custom_paths:
        if path == HELP_PATH and retire_help:
            continue
        custom = gsettings(Gio, CUSTOM, path)
        binding = custom.get_string("binding")
        if hibernate and accelerator(binding) == accelerator(HIBERNATE):
            raise InstallerError(f"A custom GNOME shortcut already uses {binding}. Review it before applying dotfiles shortcuts.")
        retained_paths.append(path)

    xkb = inputs.get_strv("xkb-options")
    caps_conflicts = {
        "compose:caps", "compose:caps-altgr", "ctrl:hyper_capscontrol", "ctrl:nocaps",
        "ctrl:swapcaps", "grp:alt_caps_toggle", "grp:caps_select", "grp:caps_switch",
        "grp:caps_toggle", "grp:shift_caps_toggle", "lv3:caps_switch", "lv3:caps_switch_latch",
        "lv5:caps_switch",
    }
    clean_xkb = [
        option for option in xkb
        if not option.startswith("caps:") and option not in caps_conflicts
    ]
    terminal = media.get_strv("terminal")
    entries = [
        (inputs, "xkb-options", xkb, [*clean_xkb, CAPS_OPTION]),
        (media, "terminal", terminal, [
            shortcut for shortcut in terminal if accelerator(shortcut) != accelerator(RETIRED_TERMINAL)
        ]),
        (media, "custom-keybindings", custom_paths, retained_paths),
    ]
    if hibernate:
        previous = media.get_strv("hibernate")
        entries.append((media, "hibernate", previous, add_accelerator(previous, HIBERNATE)))
    changes = [(settings, key, value) for settings, key, existing, value in entries if existing != value]
    if retire_help:
        # Keep the ownership marker until the binding and command have been reset.
        changes.extend(
            (legacy_help, key, None) for key in ("binding", "command", "name")
            if legacy_help.get_user_value(key) is not None
        )
    return changes


def configure(Gio, GLib, operation, hibernate):
    changes = pending_settings(Gio, hibernate)
    if not changes:
        return "current"
    if operation == "status":
        return "drifted"
    for settings, key, _ in changes:
        if not settings.is_writable(key):
            raise InstallerError(f"GNOME desktop policy prevents changing {key}.")
    for settings, key, value in changes:
        if value is None:
            settings.reset(key)
            if settings.get_user_value(key) is not None:
                raise InstallerError(f"Unable to reset the GNOME setting {key}.")
            continue
        variant = GLib.Variant("as", value)
        if not settings.set_value(key, variant):
            raise InstallerError(f"Unable to change the GNOME setting {key}.")
    Gio.Settings.sync()
    return "current" if not pending_settings(Gio, hibernate) else "drifted"


def hotkeys(operation, requested_version):
    if requested_version:
        raise InstallerError("GNOME shortcut settings do not accept a requested version.")
    try:
        from gi.repository import Gio, GLib
    except ImportError:
        diagnostic("GNOME shortcut setup requires the Ubuntu python3-gi package.")
        return "blocked"
    hibernate = can_hibernate(Gio, GLib)
    if operation != "status" and not hibernate:
        diagnostic("Hibernation is unavailable to this session. Ctrl+Alt+Pause was left unchanged.")
    try:
        return configure(Gio, GLib, operation, hibernate)
    except (InstallerError, GLib.Error) as error:
        diagnostic(str(error))
        return "blocked"


if __name__ == "__main__":
    raise SystemExit(main(hotkeys))
