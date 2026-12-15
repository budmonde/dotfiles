#!/usr/bin/env bash
set -euo pipefail

source "$DOTBOT_INSTALL_REPO_ROOT/install/lib/lifecycle/bash.sh"

app="${1:?Flatpak application ID is required}"
shift
if [[ ! "$app" =~ ^[A-Za-z_][A-Za-z0-9_-]*(\.[A-Za-z0-9_][A-Za-z0-9_-]*){2,}$ ]]; then
    installer_note "Invalid Flatpak application ID: $app"
    exit 2
fi

native_command=
if [ "${1:-}" = --accept-command ]; then
    native_command="${2:?--accept-command requires an executable name}"
    shift 2
fi

ref_url="https://dl.flathub.org/repo/appstream/$app.flatpakref"

installer_status() {
    local installed
    if [ -n "$native_command" ] && command -v -- "$native_command" >/dev/null 2>&1; then
        printf 'current\n'
    elif ! installed="$(flatpak list --app --columns=application)"; then
        installer_note 'Could not inspect installed Flatpak applications'
        printf 'blocked\n'
    elif grep -Fxq "$app" <<<"$installed"; then
        printf 'current\n'
    else
        printf 'absent\n'
    fi
}

installer_apply() {
    local state
    state="$(installer_status)"
    if [ "$state" != absent ]; then
        printf '%s\n' "$state"
        return
    fi
    flatpak install --user --noninteractive --from "$ref_url" >&2 || return
    installer_status
}

installer_upgrade() {
    local origin remote
    if origin="$(flatpak info --user --show-origin "$app//stable" 2>/dev/null)"; then
        remote="$(flatpak remotes --user --columns=name,url |
            awk -v origin="$origin" '$1 == origin {print $2; exit}')" || return
        case "$remote" in
            https://dl.flathub.org/repo|https://dl.flathub.org/repo/|https://flathub.org/repo|https://flathub.org/repo/)
                flatpak update --user --noninteractive "$app//stable" >&2 || return
                ;;
        esac
    fi
    installer_apply
}

if [ "$#" -ne 1 ]; then
    installer_note 'Expected: <application-id> [--accept-command <executable>] <status|apply|upgrade>'
    exit 2
fi

installer_main "$@"
