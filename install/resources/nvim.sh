#!/usr/bin/env bash
set -euo pipefail

source "$DOTBOT_INSTALL_REPO_ROOT/install/lib/lifecycle/bash.sh"

install_dir="${XDG_DATA_HOME:-$HOME/.local/share}/nvim-install"
bin_dir="$HOME/.local/bin"
binary="$install_dir/bin/nvim"

nvim_target() {
    [ "$(uname -s)" = Linux ] || return 1
    case "$(uname -m)" in
        x86_64) printf 'x86_64\n' ;;
        aarch64|arm64) printf 'arm64\n' ;;
        *) return 1 ;;
    esac
}

installer_status() {
    if ! nvim_target >/dev/null; then
        printf 'unsupported\n'
        return
    fi
    local candidate installed
    candidate="$binary"
    [ -x "$candidate" ] || candidate="$(command -v nvim || true)"
    if [ -z "$candidate" ]; then
        printf 'absent\n'
        return
    fi
    installed="$("$candidate" --version 2>/dev/null | head -1 | awk '{ print $2 }' | sed 's/^v//')"
    installer_version_state "$installed" ""
}

prepare_nvim() {
    local staging="$1" version="$2"
    local arch
    arch="$(nvim_target)" || {
        installer_note 'Neovim release installer supports Linux x64 and arm64 only'
        return 1
    }
    local filename="nvim-linux-${arch}.tar.gz"
    local url="https://github.com/neovim/neovim/releases/latest/download/$filename"
    if [ -n "$version" ]; then
        url="https://github.com/neovim/neovim/releases/download/v${version#v}/$filename"
    fi

    local archive="$staging/../release.tar.gz"
    curl -fsSL "$url" -o "$archive" || return
    tar -xzf "$archive" --strip-components=1 -C "$staging" || return
    "$staging/bin/nvim" --version >&2
}

activate_nvim() {
    "$1/bin/nvim" --version >&2 || return
    mkdir -p -- "$bin_dir" || return
    ln -sfnT -- "$binary" "$bin_dir/nvim"
}

installer_apply() {
    local state
    state="$(installer_status)"
    case "$state" in
        absent) installer_replace_directory "$install_dir" prepare_nvim activate_nvim '' || return; installer_status ;;
        *) printf '%s\n' "$state" ;;
    esac
}

installer_upgrade() {
    if ! nvim_target >/dev/null; then
        printf 'unsupported\n'
        return
    fi
    installer_replace_directory "$install_dir" prepare_nvim activate_nvim "$1" || return
    installer_status
}

installer_main "$@"
