noti() {
    local command_status=${1:-$?}

    if [[ "$OSTYPE" == darwin* ]] && command -v say >/dev/null 2>&1; then
        if ((command_status == 0)); then
            command say OK
        else
            command say error
        fi
    fi

    return "$command_status"
}

_dotfiles_noti_precmd() {
    local command_status=$?

    noti "$command_status" || :
    return 0
}

autoload -Uz add-zsh-hook
add-zsh-hook precmd _dotfiles_noti_precmd
