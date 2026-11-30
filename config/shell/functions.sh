path_without_entry() {
    printf '%s' "$1" | DOTFILES_PATH_ENTRY="$2" awk -v RS=: '
        $0 != ENVIRON["DOTFILES_PATH_ENTRY"] {
            printf "%s%s", separator, $0
            separator = ":"
        }
    '
}

path_update() {
    local variable_name="$1" operation="$2" entry="$3" value
    eval 'value="${'"$variable_name"'-}"'
    case "$operation" in
        append) value="${value:+$value:}$entry" ;;
        prepend) value="$entry${value:+:$value}" ;;
        remove) value=$(path_without_entry "$value" "$entry") ;;
        *) return 2 ;;
    esac
    export "$variable_name=$value"
}

path_remove() { path_update PATH remove "$1"; }
path_append() { path_update PATH append "$1"; }
path_prepend() { path_update PATH prepend "$1"; }

manpath_remove() { path_update MANPATH remove "$1"; }
manpath_append() { path_update MANPATH append "$1"; }
manpath_prepend() { path_update MANPATH prepend "$1"; }

infopath_remove() { path_update INFOPATH remove "$1"; }
infopath_append() { path_update INFOPATH append "$1"; }
infopath_prepend() { path_update INFOPATH prepend "$1"; }

ldlibpath_remove() { path_update LD_LIBRARY_PATH remove "$1"; }
ldlibpath_append() { path_update LD_LIBRARY_PATH append "$1"; }
ldlibpath_prepend() { path_update LD_LIBRARY_PATH prepend "$1"; }
