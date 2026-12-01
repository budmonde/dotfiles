#!/usr/bin/env bash
set -euo pipefail

source "$DOTBOT_INSTALL_REPO_ROOT/install/lib/lifecycle/bash.sh"

data_home="${XDG_DATA_HOME:-$HOME/.local/share}"
install_dir="$data_home/fzf"
binary="$install_dir/bin/fzf"

installer_status() {
    if [ ! -x "$binary" ]; then
        printf 'absent\n'
        return
    fi
    local installed
    installed="$("$binary" --version 2>/dev/null | awk '{ print $1 }')"
    installer_version_state "$installed" ""
}

prepare_fzf() {
    local staging="$1" version="$2"
    if [ -z "$version" ]; then
        version="$(installer_github_latest_version junegunn/fzf || true)"
    fi
    [ -n "$version" ] || {
        installer_note 'Could not resolve an fzf release version'
        return 1
    }
    version="${version#v}"
    for command in curl tar; do
        command -v "$command" >/dev/null 2>&1 || {
            installer_note "Missing required command: $command"
            return 1
        }
    done

    curl -fsSL "https://github.com/junegunn/fzf/archive/refs/tags/v$version.tar.gz" |
        tar -xz --strip-components=1 -C "$staging" || return
    "$staging/install" --bin >&2 || return
    verify_fzf "$staging"
}

verify_fzf() {
    "$1/bin/fzf" --version >&2
}

installer_apply() {
    local state
    state="$(installer_status)"
    if [ "$state" != absent ]; then
        printf '%s\n' "$state"
        return
    fi
    installer_replace_directory "$install_dir" prepare_fzf verify_fzf '' || return
    installer_status
}

installer_upgrade() {
    installer_replace_directory "$install_dir" prepare_fzf verify_fzf "$1" || return
    installer_status
}

installer_main "$@"
