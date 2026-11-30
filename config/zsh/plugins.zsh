###############################################################################
# Syntax highlighting
###############################################################################
ZSH_HIGHLIGHT_HIGHLIGHTERS=(main brackets pattern)
[[ ! -r "$XDG_CONFIG_HOME/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh" ]] ||
    . "$XDG_CONFIG_HOME/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"
###############################################################################
# Autosuggestions
###############################################################################
[[ ! -r "$XDG_CONFIG_HOME/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh" ]] ||
    . "$XDG_CONFIG_HOME/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh"

###############################################################################
# Fuzzy Finder (fzf)
###############################################################################
[[ $- == *i* ]] && source "$XDG_DATA_HOME/fzf/shell/completion.zsh" 2>/dev/null
source "$XDG_DATA_HOME/fzf/shell/key-bindings.zsh" 2>/dev/null

###############################################################################
# Color Theme
###############################################################################
if [[ "$(tput colors)" == "256" ]]; then
    _dotfiles_colors=()
    for _dotfiles_color_file in \
        "$XDG_CONFIG_HOME/shell/plugins/dircolors-solarized/dircolors.256dark" \
        "$XDG_CONFIG_HOME/shell/dircolors.extra"; do
        [ ! -r "$_dotfiles_color_file" ] || _dotfiles_colors+=("$_dotfiles_color_file")
    done
    if (( $#_dotfiles_colors )); then
        eval "$(dircolors =(cat "$_dotfiles_colors[@]"))"
    fi
    unset _dotfiles_colors _dotfiles_color_file
fi

###############################################################################
# Shellver
###############################################################################
if command -v shellver >/dev/null 2>&1; then
    unset SHELLVER
    eval "$(shellver init zsh)"
fi
