path_without_entry() {
    printf '%s' "$1" | DOTFILES_PATH_ENTRY="$2" awk -v RS=: '
        $0 != ENVIRON["DOTFILES_PATH_ENTRY"] {
            printf "%s%s", separator, $0
            separator = ":"
        }
    '
}

path_remove() {
    PATH=$(path_without_entry "$PATH" "$1")
}

path_append() {
    path_remove "$1"
    PATH="${PATH:+"$PATH:"}$1"
}

path_prepend() {
    path_remove "$1"
    PATH="$1${PATH:+":$PATH"}"
}
manpath_remove() {
    MANPATH=$(path_without_entry "${MANPATH:-}" "$1")
}

manpath_append() {
    manpath_remove "$1"
    MANPATH="${MANPATH:+"$MANPATH:"}$1"
}

manpath_prepend() {
    manpath_remove "$1"
    MANPATH="$1${MANPATH:+":$MANPATH"}"
}
infopath_remove() {
    INFOPATH=$(path_without_entry "${INFOPATH:-}" "$1")
}

infopath_append() {
    infopath_remove "$1"
    INFOPATH="${INFOPATH:+"$INFOPATH:"}$1"
}

infopath_prepend() {
    infopath_remove "$1"
    INFOPATH="$1${INFOPATH:+":$INFOPATH"}"
}
