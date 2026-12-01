#!/usr/bin/env bash
set -euo pipefail

source "$DOTBOT_INSTALL_REPO_ROOT/install/lib/lifecycle/bash.sh"

bin_dir="$HOME/.local/bin"
binary="$bin_dir/rclone"

rclone_target() {
    local os arch
    os="$(uname -s | tr '[:upper:]' '[:lower:]')"
    case "$os" in
        linux) ;;
        darwin) os=osx ;;
        *) return 1 ;;
    esac
    case "$(uname -m)" in
        x86_64) arch=amd64 ;;
        aarch64|arm64) arch=arm64 ;;
        armv7l) arch=arm-v7 ;;
        *) return 1 ;;
    esac
    printf '%s %s\n' "$os" "$arch"
}

installer_status() {
    if ! rclone_target >/dev/null; then
        printf 'unsupported\n'
        return
    fi
    if [ ! -x "$binary" ]; then
        printf 'absent\n'
        return
    fi
    local reported
    if reported="$("$binary" version 2>/dev/null)" && [[ "$reported" == 'rclone v'* ]]; then
        printf 'current\n'
    else
        printf 'drifted\n'
    fi
}

install_rclone() (
    local version="$1"
    local os arch
    read -r os arch < <(rclone_target) || {
        installer_note 'rclone release installer does not support this host'
        return 1
    }
    if [ -z "$version" ]; then
        version="$(installer_github_latest_version rclone/rclone || true)"
        if [ -z "$version" ]; then
            local release
            release="$(curl -fsSL https://downloads.rclone.org/version.txt)" || return
            if [[ "$release" =~ ^rclone[[:space:]]v([0-9]+[.][0-9]+[.][0-9]+)$ ]]; then
                version="${BASH_REMATCH[1]}"
            fi
        fi
    fi
    [ -n "$version" ] || {
        installer_note 'Could not resolve an rclone release version'
        return 1
    }
    version="${version#v}"

    local temporary filename
    local temporary_parent
    temporary_parent="$(cd -- "${TMPDIR:-/tmp}" && pwd -P)" || return
    temporary="$(mktemp -d "${temporary_parent%/}/dotbot-rclone.XXXXXX")" || return
    trap 'installer_remove_directory "$temporary" "$temporary_parent" || exit 1' EXIT
    filename="rclone-v${version}-${os}-${arch}.zip"
    curl -fsSL "https://github.com/rclone/rclone/releases/download/v${version}/${filename}" -o "$temporary/rclone.zip" || return
    unzip -q "$temporary/rclone.zip" -d "$temporary" || return
    "$temporary"/rclone-*/rclone version >&2 || return
    mkdir -p "$bin_dir" || return
    mv "$temporary"/rclone-*/rclone "$binary.new.$$" || return
    chmod +x "$binary.new.$$" || return
    mv -f "$binary.new.$$" "$binary" || return
)

installer_apply() {
    local state
    state="$(installer_status)"
    case "$state" in
        absent|drifted)
            install_rclone '' || return
            installer_status
            ;;
        *) printf '%s\n' "$state" ;;
    esac
}

installer_upgrade() {
    if ! rclone_target >/dev/null; then
        printf 'unsupported\n'
        return
    fi
    install_rclone "$1" || return
    installer_status
}

installer_main "$@"
