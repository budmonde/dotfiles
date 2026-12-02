#!/usr/bin/env bash

installer_note() {
    printf '%s\n' "$*" >&2
}

installer_remove_directory() {
    local directory="$1" parent="$2"
    local leaf="${directory##*/}"
    if [[ "$parent" != /* || "$directory" != "${parent%/}/$leaf" ||
        -z "$leaf" || "$leaf" = . || "$leaf" = .. || "$leaf" = -* ||
        "$(cd -- "$parent" && pwd -P)" != "$parent" ]]; then
        installer_note "Refusing to clean directory outside its installation boundary: $directory"
        return 1
    fi
    if [ -L "$directory" ] || { [ -e "$directory" ] && [ ! -d "$directory" ]; }; then
        installer_note "Refusing to recursively clean a non-directory: $directory"
        return 1
    fi
    rm -rf -- "$directory"
}

installer_replace_directory() (
    local destination="$1" prepare="$2" activate="$3"
    shift 3
    local parent work payload previous lock
    local locked=0 moved_previous=0 placed_new=0 verified=0
    parent="$(dirname -- "$destination")"
    mkdir -p -- "$parent" || return
    parent="$(cd -- "$parent" && pwd -P)" || return
    destination="${parent%/}/${destination##*/}"
    work="$(mktemp -d "$destination.install.XXXXXX")" || return
    payload="$work/payload"
    previous="$work/previous"
    lock="$destination.install.lock"

    restore_installation() {
        if [ "$placed_new" = 1 ]; then
            [ ! -e "$payload" ] && [ ! -L "$payload" ] || return 1
            mv -- "$destination" "$payload" || return
        fi
        if [ "$moved_previous" = 1 ]; then
            [ ! -e "$destination" ] && [ ! -L "$destination" ] || return 1
            mv -- "$previous" "$destination" || return
        fi
    }

    finish_replacement() {
        local result="$1" keep_work=0
        if [ "$verified" = 0 ] && ! restore_installation; then
            installer_note "Installation rollback failed. Recovery files are in $work"
            keep_work=1
            result=1
        fi
        if [ "$locked" = 1 ]; then
            rmdir -- "$lock" || result=1
        fi
        if [ "$keep_work" = 0 ]; then
            installer_remove_directory "$work" "$parent" || result=1
        fi
        exit "$result"
    }
    trap 'finish_replacement "$?"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM

    mkdir -- "$payload" || return
    "$prepare" "$payload" "$@" || return
    mkdir -- "$lock" || {
        installer_note "Could not reserve installation lock: $lock"
        return 1
    }
    locked=1
    if [ -L "$destination" ] || { [ -e "$destination" ] && [ ! -d "$destination" ]; }; then
        installer_note "Refusing to replace non-directory installation: $destination"
        return 1
    fi
    if [ -d "$destination" ]; then
        if [ -e "$previous" ] || [ -L "$previous" ]; then
            installer_note "Installation backup path is occupied: $previous"
            return 1
        fi
        mv -- "$destination" "$previous" || return
        moved_previous=1
    fi
    mv -- "$payload" "$destination" || return
    placed_new=1
    "$activate" "$destination" || return
    verified=1
)

installer_github_latest_version() {
    local repository="$1"
    command -v curl >/dev/null 2>&1 || return 1
    curl -fsSL "https://api.github.com/repos/$repository/releases/latest" 2>/dev/null |
        sed -nE 's/.*"tag_name"[[:space:]]*:[[:space:]]*"v?([^"[:space:]]+)".*/\1/p' |
        head -1
}

installer_version_state() {
    local installed="$1"
    local latest="$2"
    if [ -n "$latest" ] && [ "$installed" != "$latest" ]; then
        printf 'update-available\n'
    else
        printf 'current\n'
    fi
}

installer_main() {
    if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
        installer_note 'Expected: <status|apply|upgrade> [requested-version]'
        return 2
    fi

    local operation="$1"
    local requested_version="${2:-}"
    local function_name="installer_$operation"
    if ! declare -F "$function_name" >/dev/null; then
        installer_note "Unsupported installer operation: $operation"
        return 2
    fi

    local state
    if ! state="$($function_name "$requested_version")"; then
        return 1
    fi
    case "$state" in
        absent|blocked|current|drifted|unsupported|update-available)
            printf '%s\n' "$state"
            ;;
        *)
            installer_note "Installer returned an invalid state: $state"
            return 1
            ;;
    esac
}

installer_apt_state() {
    local package="$1"
    local requested_version="${2:-}"
    if ! command -v apt-get >/dev/null 2>&1 || ! command -v dpkg-query >/dev/null 2>&1; then
        printf 'unsupported\n'
        return
    fi

    local installed_version
    installed_version="$(dpkg-query -W -f='${Status} ${Version}' "$package" 2>/dev/null || true)"
    if [[ "$installed_version" != 'install ok installed '* ]]; then
        if ! apt-cache show "$package" >/dev/null 2>&1; then
            installer_note "APT package is unavailable from configured repositories: $package"
            printf 'unsupported\n'
            return
        fi
        printf 'absent\n'
        return
    fi

    installed_version="${installed_version##* }"
    if [ -n "$requested_version" ] && [ "$installed_version" != "$requested_version" ]; then
        printf 'drifted\n'
        return
    fi
    local candidate
    candidate="$(apt-cache policy "$package" 2>/dev/null | awk '/Candidate:/ { print $2; exit }')"
    if [ -n "$candidate" ] && [ "$candidate" != '(none)' ] && \
        dpkg --compare-versions "$candidate" gt "$installed_version"; then
        printf 'update-available\n'
        return
    fi
    printf 'current\n'
}

installer_apt_sudo() (
    local diagnostics
    if ! diagnostics="$(mktemp "${TMPDIR:-/tmp}/dotfiles-apt.XXXXXX" 2>/dev/null)"; then
        sudo -n apt-get "$@" >&2
        return
    fi
    trap 'rm -f -- "$diagnostics"' EXIT

    # Keep the sudo status if execution or diagnostic forwarding fails.
    set +e
    LC_ALL=C sudo -n apt-get "$@" 2>&1 | tee -- "$diagnostics" >&2
    local result="${PIPESTATUS[0]}"
    if [ "$result" -ne 0 ] && grep -Eq '^sudo: a (password|terminal) is required' "$diagnostics"; then
        installer_note "APT requires noninteractive sudo. Run 'sudo -v' in your terminal, then rerun the installer from that terminal."
    fi
    return "$result"
)

installer_apt_update() {
    local state_root="${XDG_STATE_HOME:-$HOME/.local/state}/dotbot-install/apt"
    local stamp="$state_root/updated"
    if [ -f "$stamp" ] && find "$stamp" -mmin -60 -print -quit 2>/dev/null | grep -q .; then
        return
    fi
    mkdir -p "$state_root" || return
    installer_apt_sudo update || return
    : > "$stamp"
}

installer_apt_mutate() {
    local package="$1"
    local requested_version="$2"
    local only_upgrade="$3"
    installer_apt_update || return

    local specification="$package"
    if [ -n "$requested_version" ]; then
        specification="$package=$requested_version"
    fi
    local arguments=(install -y)
    if [ "$only_upgrade" = 1 ] && [ -z "$requested_version" ]; then
        arguments+=(--only-upgrade)
    fi
    installer_apt_sudo "${arguments[@]}" "$specification"
}

installer_apt_package() {
    local package="$1"
    shift

    installer_status() {
        installer_apt_state "$package" "$1"
    }

    installer_apply() {
        local requested_version="$1"
        local state
        state="$(installer_apt_state "$package" "$requested_version")"
        case "$state" in
            current|update-available|unsupported) printf '%s\n' "$state" ;;
            absent|drifted)
                installer_apt_mutate "$package" "$requested_version" 0 || return
                installer_apt_state "$package" "$requested_version"
                ;;
            *) printf '%s\n' "$state" ;;
        esac
    }

    installer_upgrade() {
        local requested_version="$1"
        local state
        state="$(installer_apt_state "$package" "$requested_version")"
        if [ "$state" = unsupported ]; then
            printf 'unsupported\n'
            return
        fi
        installer_apt_mutate "$package" "$requested_version" "$([ "$state" = absent ] && printf 0 || printf 1)" || return
        installer_apt_state "$package" "$requested_version"
    }

    installer_main "$@"
}
