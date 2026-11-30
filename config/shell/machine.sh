unset DOTFILES_MACHINE_ID
if [ -f "$HOME/.name" ]; then
    if _dotfiles_machine_id=$(LC_ALL=C awk '
        NR == 1 {
            sub(/\r$/, "")
            if (/^[a-z0-9][a-z0-9._-]*$/ && length($0) <= 64) name = $0
        }
        END {
            if (NR != 1 || name == "") exit 1
            print name
        }
    ' "$HOME/.name" 2>/dev/null); then
        export DOTFILES_MACHINE_ID="$_dotfiles_machine_id"
    else
        printf 'Warning: unable to read a valid machine name from %s.\n' "$HOME/.name" >&2
    fi
    unset _dotfiles_machine_id
fi
