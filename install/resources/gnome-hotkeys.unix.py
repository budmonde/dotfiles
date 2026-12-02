#!/usr/bin/python3
import shlex
import shutil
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
TERMINAL = "<Primary><Alt>t"
HELP = "<Super>slash"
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


def help_command(hibernate):
    lines = [
        "Caps Lock: Escape",
        "Shift+Caps Lock: Toggle Caps Lock",
        "Ctrl+Alt+T: Open a terminal",
        "Super+/: Shortcut help",
    ]
    if hibernate:
        lines.append("Ctrl+Alt+Pause: Hibernate")
    return shlex.join([
        "zenity", "--info", "--title", HELP_NAME, "--text", "\n".join(lines),
        "--no-wrap", "--timeout=10",
    ])


def pending_settings(Gio, hibernate):
    inputs = gsettings(Gio, INPUT)
    media = gsettings(Gio, MEDIA)
    help_binding = gsettings(Gio, CUSTOM, HELP_PATH)
    custom_paths = media.get_strv("custom-keybindings")
    managed_shortcuts = {accelerator(TERMINAL), accelerator(HELP)}
    if hibernate:
        managed_shortcuts.add(accelerator(HIBERNATE))
    for path in custom_paths:
        if path == HELP_PATH:
            if help_binding.get_string("name") not in ("", HELP_NAME):
                raise InstallerError("The dotfiles shortcut help slot is already used by another binding.")
            continue
        custom = gsettings(Gio, CUSTOM, path)
        binding = custom.get_string("binding")
        if binding and accelerator(binding) in managed_shortcuts:
            raise InstallerError(f"A custom GNOME shortcut already uses {binding}. Review it before applying dotfiles shortcuts.")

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
    entries = [
        (inputs, "xkb-options", xkb, [*clean_xkb, CAPS_OPTION]),
        (help_binding, "name", help_binding.get_string("name"), HELP_NAME),
        (help_binding, "command", help_binding.get_string("command"), help_command(hibernate)),
        (help_binding, "binding", help_binding.get_string("binding"), HELP),
    ]
    actions = [("terminal", TERMINAL)]
    if hibernate:
        actions.append(("hibernate", HIBERNATE))
    for name, shortcut in actions:
        previous = media.get_strv(name)
        entries.append((media, name, previous, add_accelerator(previous, shortcut)))
    if HELP_PATH not in custom_paths:
        entries.append((media, "custom-keybindings", custom_paths, [*custom_paths, HELP_PATH]))
    return [(settings, key, value) for settings, key, existing, value in entries if existing != value]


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
        variant = GLib.Variant("s" if isinstance(value, str) else "as", value)
        if not settings.set_value(key, variant):
            raise InstallerError(f"Unable to change the GNOME setting {key}.")
    Gio.Settings.sync()
    return "current" if not pending_settings(Gio, hibernate) else "drifted"


def hotkeys(operation, requested_version):
    if requested_version:
        raise InstallerError("GNOME shortcut settings do not accept a requested version.")
    if not shutil.which("zenity"):
        diagnostic("Zenity is required to show shortcut help.")
        return "blocked"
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
