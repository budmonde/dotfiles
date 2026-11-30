# Enable color
alias grep='grep --color'
alias ls='ls --color=auto'

# Typo fixes
alias sl=ls
alias dc=cd

# Overwrite safety
alias rm='rm -i'
alias mv='mv -i'
alias cp='cp -i'

# ls shorcuts
alias ll='ls -lX --color'

# Config file edits
src() {
    if [ -n "$ZSH_VERSION" ]; then
        . ~/.zshrc
    elif [ -n "$BASH_VERSION" ]; then
        . ~/.bashrc
    fi
}
alias et='$EDITOR "$XDG_CONFIG_HOME/tmux/tmux.conf"'
alias ev='$EDITOR ~/.vim/vimrc'
alias ea='$EDITOR "$XDG_CONFIG_HOME/shell/aliases.sh"; src'
alias eg='git config --global -e'

# Command shortcuts
if [ -n "${IS_WSL:-}" ] && command -v git.exe >/dev/null 2>&1; then
    git() {
        case "$(pwd -P)" in
            /mnt/*) git.exe "$@" ;;
            *)      command git "$@" ;;
        esac
    }
fi
alias g='git'
alias v='$EDITOR -p'
if command -v nvim >/dev/null 2>&1; then
    alias vs='NVIM_SESSION=1 nvim'
fi
if command -v python >/dev/null 2>&1; then
    alias pjson='python -m json.tool'
elif command -v python3 >/dev/null 2>&1; then
    alias pjson='python3 -m json.tool'
fi

if [ -n "${IS_WSL:-}" ] && [ -n "${PDF_VIEWER:-}" ] && command -v "$PDF_VIEWER" >/dev/null 2>&1; then
    alias pdf-viewer-pipe="xargs $PDF_VIEWER"
fi

# Python venv activation
venv() {
    local name="$1"
    local venv_dir="$XDG_DATA_HOME/python-venvs"
    if [ -z "$name" ]; then
        echo "Available venvs:"
        ls -1 "$venv_dir" 2>/dev/null || echo "  (none)"
        return 0
    fi
    if [ -d "$venv_dir/$name" ]; then
        source "$venv_dir/$name/bin/activate"
    else
        echo "Venv '$name' not found in $venv_dir"
        return 1
    fi
}

alias cdr='cd "$(git rev-parse --show-toplevel)"'
cdp() {
    local target="$1"
    if [ -z "$target" ]; then
        echo "Usage: cdp <path>"
        return 1
    fi

    if [ -d "$target" ]; then
        cd "$target" || return
    elif [ -f "$target" ]; then
        cd "$(dirname "$target")" || return
    else
        echo "Error: '$target' is not a valid file or directory"
        return 1
    fi
}


# List all Make Targets
list_make_targets() {
    local makefile="${1:-Makefile}"
    if [[ ! -f "$makefile" ]]; then
        echo "Makefile '$makefile' not found!"
        return 1
    fi

    # Extract all target names
    local targets
    targets=$(make -pRrq -f "$makefile" : 2>/dev/null \
        | awk -F: '/^[a-zA-Z0-9][^$#\/\t=]*:([^=]|$)/ {print $1}' \
        | sort -u)

    # Extract phony targets
    local phony
    phony=$(awk '/\.PHONY:/ {for (i=2;i<=NF;i++) print $i}' "$makefile")

    # Print targets, highlighting phony ones
    for t in $targets; do
        if echo "$phony" | grep -qx "$t"; then
            echo -e "\e[33m$t\e[0m"   # yellow for PHONY
        else
            echo "$t"
        fi
    done
}

here() {
    local directory="${1:-.}"
    if [ "$#" -gt 1 ] || [ ! -d "$directory" ]; then
        printf '%s\n' 'Usage: here [directory]' >&2
        return 1
    fi
    directory=$(realpath -- "$directory") || return
    ln -sfn -- "$directory" "$HOME/.shell.here" || return
    printf 'here -> %s\n' "$directory"
}

there() {
    local directory
    directory=$(readlink "$HOME/.shell.here") || return
    cd -- "$directory"
}

latest_dir() {
  local dir="${1:-.}"
  [ -d "$dir" ] || { echo "No such directory: $dir" >&2; return 1; }

  find -- "$dir" -mindepth 1 -maxdepth 1 -type d -printf '%T@ %p\0' \
    | sort -z -nr \
    | awk -v RS='\0' 'NR==1 { sub(/^[^ ]* /,""); print; exit }'
}

latest_file() {
  local dir="${1:-.}"
  [ -d "$dir" ] || { echo "No such directory: $dir" >&2; return 1; }

  find -- "$dir" -maxdepth 1 -type f -printf '%T@ %p\0' \
    | sort -z -nr \
    | awk -v RS='\0' 'NR==1 { sub(/^[^ ]* /,""); print; exit }'
}

[ ! -r "${XDG_CONFIG_HOME:+$XDG_CONFIG_HOME/host/aliases.sh}" ] || . "$XDG_CONFIG_HOME/host/aliases.sh"
