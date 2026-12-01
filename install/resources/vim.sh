#!/usr/bin/env bash
set -euo pipefail

source "$DOTBOT_INSTALL_REPO_ROOT/install/lib/lifecycle/bash.sh"

install_dir="${XDG_DATA_HOME:-$HOME/.local/share}/vim-install"
bin_dir="$HOME/.local/bin"
binary="$bin_dir/vim"

vim_supported_host() {
    [ "$(uname -s):$(uname -m)" = 'Linux:x86_64' ] || return 1
    local libc
    libc="$(getconf GNU_LIBC_VERSION 2>/dev/null)" || return 1
    [[ "$libc" =~ ^glibc\ ([0-9]+)\.([0-9]+)$ ]] || return 1
    (( BASH_REMATCH[1] > 2 || (BASH_REMATCH[1] == 2 && BASH_REMATCH[2] >= 34) ))
}

vim_compatible() {
    local candidate="$1"
    [ -x "$candidate" ] || return 1
    local output
    output="$("$candidate" --version 2>/dev/null)" || return 1
    [[ "$output" == 'VIM - Vi IMproved 9.2'* ]] || return 1
    [[ "$output" == *+clipboard_provider* ]]
}

installer_status() {
    if ! vim_supported_host; then
        printf 'unsupported\n'
        return
    fi
    if [ -L "$binary" ] && [ "$(readlink "$binary")" = "$install_dir/AppRun" ]; then
        if vim_compatible "$binary"; then
            printf 'current\n'
        else
            printf 'drifted\n'
        fi
        return
    fi
    if [ -e "$binary" ] || [ -L "$binary" ]; then
        if vim_compatible "$binary"; then
            printf 'unsupported\n'
        else
            printf 'blocked\n'
        fi
        return
    fi
    local external
    external="$(command -v vim || true)"
    if [ -n "$external" ] && vim_compatible "$external"; then
        printf 'unsupported\n'
    else
        printf 'absent\n'
    fi
}

prepare_vim() {
    local staging="$1" version
    version="$(installer_github_latest_version vim/vim-appimage || true)"
    [[ "$version" == 9.2.* ]] || {
        installer_note 'Could not resolve a Vim 9.2 AppImage release'
        return 1
    }

    local filename="Vim-v${version}.glibc2.34-x86_64.AppImage"
    local appimage="$staging/../$filename"
    curl -fsSL "https://github.com/vim/vim-appimage/releases/download/v${version}/${filename}" -o "$appimage" || return
    chmod +x "$appimage" || return
    (cd "$staging/.." && "./$filename" --appimage-extract >/dev/null) || return
    mv -- "$staging/../squashfs-root"/* "$staging/" || return
    vim_compatible "$staging/AppRun" || {
        installer_note 'Downloaded Vim lacks 9.2 clipboard provider support'
        return 1
    }
}

activate_vim() {
    local candidate="$1/AppRun"
    vim_compatible "$candidate" || return
    mkdir -p -- "$bin_dir" || return
    ln -sfnT -- "$install_dir/AppRun" "$binary"
}

installer_apply() {
    local state
    state="$(installer_status)"
    case "$state" in
        absent|drifted) installer_replace_directory "$install_dir" prepare_vim activate_vim || return; installer_status ;;
        *) printf '%s\n' "$state" ;;
    esac
}

installer_upgrade() {
    if ! vim_supported_host; then
        printf 'unsupported\n'
        return
    fi
    local state
    state="$(installer_status)"
    case "$state" in
        absent|current|drifted) installer_replace_directory "$install_dir" prepare_vim activate_vim || return; installer_status ;;
        *) printf '%s\n' "$state" ;;
    esac
}

installer_main "$@"
