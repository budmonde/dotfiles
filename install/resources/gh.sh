#!/usr/bin/env bash
set -euo pipefail

source "$DOTBOT_INSTALL_REPO_ROOT/install/lib/lifecycle/bash.sh"

install_dir="${XDG_DATA_HOME:-$HOME/.local/share}/gh-install"
bin_dir="$HOME/.local/bin"
binary="$install_dir/bin/gh"

gh_target() {
    [ "$(uname -s)" = Linux ] || return 1
    case "$(uname -m)" in
        x86_64) printf 'amd64\n' ;;
        aarch64|arm64) printf 'arm64\n' ;;
        *) return 1 ;;
    esac
}

installer_status() {
    if ! gh_target >/dev/null; then
        printf 'unsupported\n'
        return
    fi
    local candidate installed
    candidate="$binary"
    [ -x "$candidate" ] || candidate="$(command -v gh || true)"
    if [ -z "$candidate" ]; then
        printf 'absent\n'
        return
    fi
    installed="$("$candidate" --version 2>/dev/null | head -1 | awk '{ print $3 }')"
    installer_version_state "$installed" ""
}

prepare_gh() {
    local staging="$1" version="$2"
    local arch
    arch="$(gh_target)" || {
        installer_note 'GitHub CLI installer supports Linux x64 and arm64 only'
        return 1
    }
    if [ -z "$version" ]; then
        version="$(installer_github_latest_version cli/cli || true)"
    fi
    [ -n "$version" ] || {
        installer_note 'Could not resolve a GitHub CLI release version'
        return 1
    }
    version="${version#v}"

    local archive="$staging/../release.tar.gz"
    local filename="gh_${version}_linux_${arch}.tar.gz"
    curl -fsSL "https://github.com/cli/cli/releases/download/v${version}/${filename}" -o "$archive" || return
    tar -xzf "$archive" --strip-components=1 -C "$staging" || return
    "$staging/bin/gh" --version >&2
}

activate_gh() {
    "$1/bin/gh" --version >&2 || return
    mkdir -p -- "$bin_dir" || return
    ln -sfnT -- "$binary" "$bin_dir/gh"
}

installer_apply() {
    local state
    state="$(installer_status)"
    case "$state" in
        absent) installer_replace_directory "$install_dir" prepare_gh activate_gh '' || return; installer_status ;;
        *) printf '%s\n' "$state" ;;
    esac
}

installer_upgrade() {
    if ! gh_target >/dev/null; then
        printf 'unsupported\n'
        return
    fi
    installer_replace_directory "$install_dir" prepare_gh activate_gh "$1" || return
    installer_status
}

installer_main "$@"
