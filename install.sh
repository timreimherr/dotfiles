#!/usr/bin/env bash

set -Eeuo pipefail

readonly OH_MY_ZSH_REPOSITORY="https://github.com/ohmyzsh/ohmyzsh.git"
readonly OH_MY_ZSH_REVISION="e1d1f0dcd53d87096e5bfa48cb1c30d37cb7e5bf"
readonly ZSH_AUTOSUGGESTIONS_REPOSITORY="https://github.com/zsh-users/zsh-autosuggestions.git"
readonly ZSH_AUTOSUGGESTIONS_REVISION="85919cd1ffa7d2d5412f6d3fe437ebdbeeec4fc5"
readonly ZSH_SYNTAX_HIGHLIGHTING_REPOSITORY="https://github.com/zsh-users/zsh-syntax-highlighting.git"
readonly ZSH_SYNTAX_HIGHLIGHTING_REVISION="1d85c692615a25fe2293bdd44b34c217d5d2bf04"
readonly DEPENDENCY_BRANCH="master"
readonly CODESPACES_BASHRC_MARKER_LABEL="dotfiles Codespaces zsh bridge"
readonly CODESPACES_BASHRC_BEGIN_MARKER="# >>> $CODESPACES_BASHRC_MARKER_LABEL >>>"
readonly CODESPACES_BASHRC_END_MARKER="# <<< $CODESPACES_BASHRC_MARKER_LABEL <<<"

repo_root="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
readonly REPO_ROOT="$repo_root"
readonly SHELL_CONFIG_DIR="$REPO_ROOT/shell"
readonly COPILOT_AGENT_DIR="$REPO_ROOT/copilot/agents"
readonly COPILOT_AGENT_FILES=(
    "blocker-review.md"
    "pr-review.md"
)

CODESPACES_BASHRC_HAS_BLOCK=false
CODESPACES_BASHRC_COPY_HAS_BYTES=false
CODESPACES_BASHRC_COPY_ENDS_WITH_NEWLINE=false

log() {
    printf '%s\n' "$*"
}

die() {
    printf 'dotfiles install: %s\n' "$*" >&2
    exit 1
}

path_exists() {
    [[ -e "$1" || -L "$1" ]]
}

missing_command_message() {
    local command_name="$1"
    local platform

    platform="$(uname -s 2>/dev/null || printf 'unknown')"
    case "$command_name:$platform" in
        git:Darwin)
            printf "required command 'git' was not found; install the Xcode Command Line Tools and rerun"
            ;;
        git:Linux)
            printf "required command 'git' was not found; install Git with your system package manager and rerun"
            ;;
        zsh:Darwin)
            printf "required command 'zsh' was not found; restore or install zsh before rerunning"
            ;;
        zsh:Linux)
            printf "required command 'zsh' was not found; install zsh with your system package manager and rerun"
            ;;
        *)
            printf "required command '%s' was not found; install it before rerunning" "$command_name"
            ;;
    esac
}

require_command() {
    local command_name="$1"

    if ! command -v "$command_name" >/dev/null 2>&1; then
        die "$(missing_command_message "$command_name")"
    fi
}

is_codespaces() {
    [[ "${CODESPACES:-}" == "true" ]]
}

resolve_existing_path() {
    local path="$1"
    local link_target
    local parent
    local hop_count=0

    while [[ -L "$path" ]]; do
        hop_count=$((hop_count + 1))
        if ((hop_count > 40)); then
            return 1
        fi

        link_target="$(readlink "$path")" || return 1
        if [[ "$link_target" == /* ]]; then
            path="$link_target"
        else
            path="$(dirname -- "$path")/$link_target"
        fi
    done

    [[ -e "$path" ]] || return 1
    parent="$(cd -P -- "$(dirname -- "$path")" >/dev/null 2>&1 && pwd)" || return 1
    printf '%s/%s\n' "$parent" "$(basename -- "$path")"
}

symlink_points_to() {
    local source="$1"
    local target="$2"
    local resolved_source
    local resolved_target

    [[ -L "$target" ]] || return 1
    resolved_source="$(resolve_existing_path "$source")" || return 1
    resolved_target="$(resolve_existing_path "$target")" || return 1
    [[ "$resolved_source" == "$resolved_target" ]]
}

paths_refer_to_same_file() {
    local first_path="$1"
    local second_path="$2"
    local resolved_first
    local resolved_second

    [[ -n "$first_path" && -n "$second_path" ]] || return 1
    if [[ "$first_path" == "$second_path" ]]; then
        return
    fi

    resolved_first="$(resolve_existing_path "$first_path")" || return 1
    resolved_second="$(resolve_existing_path "$second_path")" || return 1
    [[ "$resolved_first" == "$resolved_second" ]]
}

preflight_managed_link() {
    local source="$1"
    local target="$2"
    local collision_kind

    [[ -f "$source" ]] || die "managed source '$source' is missing"

    if ! path_exists "$target"; then
        return
    fi

    if symlink_points_to "$source" "$target"; then
        return
    fi

    if [[ -L "$target" ]]; then
        collision_kind="a symlink that does not resolve to the managed source"
    elif [[ -d "$target" ]]; then
        collision_kind="a directory"
    else
        collision_kind="a file"
    fi

    die "Refusing to replace '$target': it is $collision_kind. Move or remove it manually, then rerun the installer."
}

ensure_managed_link() {
    local source="$1"
    local target="$2"

    preflight_managed_link "$source" "$target"
    if path_exists "$target"; then
        log "Managed link already correct: $target"
        return
    fi

    mkdir -p -- "$(dirname -- "$target")"
    ln -s -- "$source" "$target"
    log "Created managed link: $target -> $source"
}

validate_checkout_path() {
    local label="$1"
    local destination="$2"
    local required_file="$3"

    if ! path_exists "$destination"; then
        return
    fi

    [[ -d "$destination" ]] ||
        die "Refusing to install $label: '$destination' exists and is not a directory."
    [[ -f "$destination/$required_file" ]] ||
        die "Refusing to modify '$destination': it does not look like a complete $label checkout. Inspect it and recover it manually."
}

validate_directory_path() {
    local path="$1"

    if path_exists "$path" && [[ ! -d "$path" ]]; then
        die "Refusing to create a directory at '$path': another filesystem entry already exists there."
    fi
}

ensure_private_directory() {
    local path="$1"

    validate_directory_path "$path"
    if path_exists "$path"; then
        return
    fi

    mkdir -m 700 -- "$path" ||
        die "Failed to create private directory '$path'."
    log "Created private directory: $path"
}

checkout_failed() {
    local label="$1"
    local destination="$2"

    die "Failed to install $label at '$destination'. No existing checkout was removed. An incomplete new directory may remain; inspect it and remove it manually before rerunning."
}

ensure_checkout() {
    local label="$1"
    local repository="$2"
    local revision="$3"
    local destination="$4"
    local required_file="$5"
    local installed_revision

    validate_checkout_path "$label" "$destination" "$required_file"
    if path_exists "$destination"; then
        log "Keeping existing $label checkout: $destination"
        return
    fi

    mkdir -p -- "$(dirname -- "$destination")" ||
        checkout_failed "$label" "$destination"
    log "Installing $label at revision $revision"

    mkdir -- "$destination" || checkout_failed "$label" "$destination"
    git -C "$destination" init --quiet || checkout_failed "$label" "$destination"
    git -C "$destination" remote add origin "$repository" ||
        checkout_failed "$label" "$destination"
    git -C "$destination" fetch --quiet --depth=1 origin "$revision" ||
        checkout_failed "$label" "$destination"
    git -C "$destination" checkout --quiet -B "$DEPENDENCY_BRANCH" FETCH_HEAD ||
        checkout_failed "$label" "$destination"

    installed_revision="$(git -C "$destination" rev-parse --verify HEAD)" ||
        checkout_failed "$label" "$destination"
    [[ "$installed_revision" == "$revision" ]] ||
        checkout_failed "$label" "$destination"
    [[ -f "$destination/$required_file" ]] ||
        checkout_failed "$label" "$destination"
}

inspect_codespaces_bashrc() {
    local bashrc_path="$HOME/.bashrc"
    local line=""
    local marker_state="before"

    if [[ -L "$bashrc_path" ]]; then
        die "Refusing to modify Codespaces Bash configuration: '$bashrc_path' is a symlink. Replace it with a regular file or manage the zsh bridge manually."
    fi
    [[ -e "$bashrc_path" ]] ||
        die "Codespaces Bash configuration '$bashrc_path' does not exist. Restore the image-provided .bashrc and rerun."
    [[ -f "$bashrc_path" ]] ||
        die "Refusing to modify Codespaces Bash configuration: '$bashrc_path' is not a regular file."
    [[ -r "$bashrc_path" && -w "$bashrc_path" ]] ||
        die "Codespaces Bash configuration '$bashrc_path' must be readable and writable."

    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ "$line" == "$CODESPACES_BASHRC_BEGIN_MARKER" ]]; then
            [[ "$marker_state" == "before" ]] ||
                die "Refusing to modify '$bashrc_path': duplicate or nested Codespaces managed-block markers were found."
            marker_state="inside"
        elif [[ "$line" == "$CODESPACES_BASHRC_END_MARKER" ]]; then
            [[ "$marker_state" == "inside" ]] ||
                die "Refusing to modify '$bashrc_path': an unmatched or duplicate Codespaces managed-block marker was found."
            marker_state="after"
        elif [[ "$line" == *"$CODESPACES_BASHRC_MARKER_LABEL"* ]]; then
            die "Refusing to modify '$bashrc_path': a malformed Codespaces managed-block marker was found."
        fi
    done <"$bashrc_path"

    case "$marker_state" in
        before)
            CODESPACES_BASHRC_HAS_BLOCK=false
            ;;
        inside)
            die "Refusing to modify '$bashrc_path': the Codespaces managed block is missing its end marker."
            ;;
        after)
            CODESPACES_BASHRC_HAS_BLOCK=true
            ;;
    esac
}

write_codespaces_bashrc_bridge() {
    printf '%s\n' \
        "$CODESPACES_BASHRC_BEGIN_MARKER" \
        'if [[ "${CODESPACES:-}" == "true" ]] &&' \
        '    [[ "${DOTFILES_STAY_BASH:-}" != "1" ]] &&' \
        '    [[ $- == *i* ]] &&' \
        '    [[ -t 0 && -t 1 ]] &&' \
        '    command -v zsh >/dev/null 2>&1; then' \
        '    exec zsh -l' \
        'fi' \
        "$CODESPACES_BASHRC_END_MARKER" >&3
}

write_bashrc_record() {
    local line="$1"
    local has_newline="$2"

    if [[ "$has_newline" == "true" ]]; then
        printf '%s\n' "$line" >&3
    else
        printf '%s' "$line" >&3
    fi
}

write_bashrc_with_new_bridge() {
    local bashrc_path="$1"
    local line
    local has_newline

    CODESPACES_BASHRC_COPY_HAS_BYTES=false
    CODESPACES_BASHRC_COPY_ENDS_WITH_NEWLINE=false

    while :; do
        line=""
        if IFS= read -r line; then
            has_newline=true
        elif [[ -n "$line" ]]; then
            has_newline=false
        else
            break
        fi

        if [[ "$line" == "$CODESPACES_BASHRC_BEGIN_MARKER" ||
            "$line" == "$CODESPACES_BASHRC_END_MARKER" ||
            "$line" == *"$CODESPACES_BASHRC_MARKER_LABEL"* ]]; then
            return 1
        fi

        write_bashrc_record "$line" "$has_newline" || return 1
        CODESPACES_BASHRC_COPY_HAS_BYTES=true
        CODESPACES_BASHRC_COPY_ENDS_WITH_NEWLINE="$has_newline"
        [[ "$has_newline" == "true" ]] || break
    done <"$bashrc_path"

    if [[ "$CODESPACES_BASHRC_COPY_HAS_BYTES" == "true" &&
        "$CODESPACES_BASHRC_COPY_ENDS_WITH_NEWLINE" != "true" ]]; then
        printf '\n' >&3 || return 1
    fi
    write_codespaces_bashrc_bridge
}

write_bashrc_with_replaced_bridge() {
    local bashrc_path="$1"
    local line
    local has_newline
    local marker_state="before"

    while :; do
        line=""
        if IFS= read -r line; then
            has_newline=true
        elif [[ -n "$line" ]]; then
            has_newline=false
        else
            break
        fi

        if [[ "$line" == "$CODESPACES_BASHRC_BEGIN_MARKER" ]]; then
            [[ "$marker_state" == "before" ]] || return 1
            write_codespaces_bashrc_bridge || return 1
            marker_state="inside"
        elif [[ "$line" == "$CODESPACES_BASHRC_END_MARKER" ]]; then
            [[ "$marker_state" == "inside" ]] || return 1
            marker_state="after"
        elif [[ "$line" == *"$CODESPACES_BASHRC_MARKER_LABEL"* ]]; then
            return 1
        elif [[ "$marker_state" != "inside" ]]; then
            write_bashrc_record "$line" "$has_newline" || return 1
        fi

        [[ "$has_newline" == "true" ]] || break
    done <"$bashrc_path"

    [[ "$marker_state" == "after" ]]
}

ensure_codespaces_bashrc_bridge() {
    local bashrc_path="$HOME/.bashrc"
    local temporary_path
    local compare_status
    local write_status=0

    inspect_codespaces_bashrc

    temporary_path="$(mktemp "$HOME/.bashrc.dotfiles.XXXXXX")" ||
        die "Could not create a temporary file for '$bashrc_path'."
    if ! cp -p "$bashrc_path" "$temporary_path"; then
        rm -f "$temporary_path" || true
        die "Could not preserve permissions while preparing an update for '$bashrc_path'."
    fi
    if ! exec 3>"$temporary_path"; then
        rm -f "$temporary_path" || true
        die "Could not open the temporary Bash configuration for writing."
    fi

    if [[ "$CODESPACES_BASHRC_HAS_BLOCK" == "true" ]]; then
        write_bashrc_with_replaced_bridge "$bashrc_path" || write_status=$?
    else
        write_bashrc_with_new_bridge "$bashrc_path" || write_status=$?
    fi
    exec 3>&-

    if ((write_status != 0)); then
        rm -f "$temporary_path" || true
        die "Refusing to update '$bashrc_path': its Codespaces managed-block markers changed or became malformed."
    fi

    if cmp -s "$bashrc_path" "$temporary_path"; then
        rm -f "$temporary_path" || true
        log "Codespaces Bash bridge already correct: $bashrc_path"
        return
    else
        compare_status=$?
    fi
    if ((compare_status != 1)); then
        rm -f "$temporary_path" || true
        die "Could not compare the existing and updated Bash configurations."
    fi

    if ! mv -f "$temporary_path" "$bashrc_path"; then
        rm -f "$temporary_path" || true
        die "Could not atomically replace '$bashrc_path'; the original file was left in place."
    fi
    log "Installed Codespaces Bash-to-zsh bridge: $bashrc_path"
}

ensure_codespaces_zsh() {
    local platform

    if command -v zsh >/dev/null 2>&1; then
        return
    fi

    platform="$(uname -s 2>/dev/null || printf 'unknown')"
    if [[ "$platform" != "Linux" ]] ||
        ! command -v sudo >/dev/null 2>&1 ||
        ! command -v apt-get >/dev/null 2>&1; then
        die "zsh is not installed in this Codespace. Automatic installation is supported only for Linux Codespaces with sudo and apt-get; add zsh to the image or dev container and rerun."
    fi

    log "zsh is missing in this Codespace; installing it with apt-get."
    sudo apt-get update -y ||
        die "Failed to update apt package metadata while installing zsh in this Codespace."
    sudo apt-get install -y zsh ||
        die "Failed to install zsh with apt-get in this Codespace."
    command -v zsh >/dev/null 2>&1 ||
        die "apt-get completed, but zsh is still unavailable in this Codespace."
}

parse_passwd_login_shell() {
    local user="$1"
    local entry="$2"
    local source_label="$3"
    local account
    local remainder
    local field_number

    account="${entry%%:*}"
    [[ "$account" == "$user" ]] ||
        die "$source_label returned an unexpected passwd record for '$user'; the Codespaces login shell was not changed."

    remainder="$entry"
    for field_number in 1 2 3 4 5 6; do
        [[ "$remainder" == *:* ]] ||
            die "$source_label returned a malformed passwd record for '$user'; the Codespaces login shell was not changed."
        remainder="${remainder#*:}"
    done
    [[ "$remainder" != *:* ]] ||
        die "$source_label returned a malformed passwd record for '$user'; the Codespaces login shell was not changed."

    printf '%s' "$remainder"
}

getent_login_shell() {
    local user="$1"
    local entry

    entry="$(getent passwd "$user")" ||
        die "Could not read the login shell for '$user' with getent; the Codespaces login shell was not changed."
    [[ "$entry" != *$'\n'* ]] ||
        die "getent returned multiple passwd records for '$user'; the Codespaces login shell was not changed."

    parse_passwd_login_shell "$user" "$entry" "getent"
}

passwd_file_login_shell() {
    local user="$1"
    local account=""
    local entry=""
    local found=false

    [[ -r /etc/passwd ]] ||
        die "getent is unavailable and /etc/passwd cannot be read; the Codespaces login shell was not changed."

    while IFS= read -r entry || [[ -n "$entry" ]]; do
        account="${entry%%:*}"
        if [[ "$account" == "$user" ]]; then
            found=true
            break
        fi
    done </etc/passwd

    [[ "$found" == "true" ]] ||
        die "getent is unavailable and no /etc/passwd record exists for '$user'; the Codespaces login shell was not changed."
    parse_passwd_login_shell "$user" "$entry" "/etc/passwd"
}

codespaces_login_shell() {
    local user="$1"

    if command -v getent >/dev/null 2>&1; then
        getent_login_shell "$user"
    else
        passwd_file_login_shell "$user"
    fi
}

configure_codespaces_login_shell() {
    local user
    local zsh_path
    local current_shell

    require_command id
    user="$(id -un)" ||
        die "Could not determine the Codespaces account name; the login shell was not changed."
    [[ -n "$user" && "$user" != *$'\n'* ]] ||
        die "Could not determine a valid Codespaces account name; the login shell was not changed."

    zsh_path="$(command -v zsh)" ||
        die "zsh became unavailable before the Codespaces login shell could be configured."
    [[ "$zsh_path" == /* && -x "$zsh_path" ]] ||
        die "The detected zsh command '$zsh_path' is not an absolute executable path."

    current_shell="$(codespaces_login_shell "$user")"
    if paths_refer_to_same_file "$current_shell" "$zsh_path"; then
        log "Codespaces login shell already correct: $zsh_path"
        return
    fi

    require_command sudo
    require_command chsh
    log "Changing the Codespaces login shell for '$user' to '$zsh_path'."
    sudo chsh "$(id -un)" --shell "$(command -v zsh)" ||
        die "Failed to change the Codespaces login shell for '$user' to '$zsh_path'."
}

main() {
    local oh_my_zsh_dir
    local zsh_custom_dir
    local autosuggestions_dir
    local syntax_highlighting_dir
    local copilot_dir
    local copilot_agents_dir
    local agent_file
    local codespaces_environment=false

    (($# == 0)) || die "this installer does not accept arguments"
    [[ -n "${HOME:-}" ]] || die "HOME must be set"
    [[ "$HOME" == /* ]] || die "HOME must be an absolute path"
    [[ -d "$HOME" ]] || die "HOME directory '$HOME' does not exist"

    require_command git
    if is_codespaces; then
        codespaces_environment=true
    else
        require_command zsh
    fi

    oh_my_zsh_dir="$HOME/.oh-my-zsh"
    zsh_custom_dir="$oh_my_zsh_dir/custom"
    autosuggestions_dir="$zsh_custom_dir/plugins/zsh-autosuggestions"
    syntax_highlighting_dir="$zsh_custom_dir/plugins/zsh-syntax-highlighting"
    copilot_dir="$HOME/.copilot"
    copilot_agents_dir="$copilot_dir/agents"

    # Preflight every managed path before making any filesystem changes.
    preflight_managed_link "$SHELL_CONFIG_DIR/zprofile" "$HOME/.zprofile"
    preflight_managed_link "$SHELL_CONFIG_DIR/zshrc" "$HOME/.zshrc"
    preflight_managed_link "$SHELL_CONFIG_DIR/aliases.zsh" "$zsh_custom_dir/aliases.zsh"
    preflight_managed_link "$SHELL_CONFIG_DIR/functions.zsh" "$zsh_custom_dir/functions.zsh"
    for agent_file in "${COPILOT_AGENT_FILES[@]}"; do
        preflight_managed_link \
            "$COPILOT_AGENT_DIR/$agent_file" \
            "$copilot_agents_dir/$agent_file"
    done
    validate_checkout_path "Oh My Zsh" "$oh_my_zsh_dir" "oh-my-zsh.sh"
    validate_directory_path "$zsh_custom_dir"
    validate_directory_path "$zsh_custom_dir/plugins"
    validate_checkout_path "zsh-autosuggestions" "$autosuggestions_dir" "zsh-autosuggestions.plugin.zsh"
    validate_checkout_path "zsh-syntax-highlighting" "$syntax_highlighting_dir" "zsh-syntax-highlighting.plugin.zsh"
    validate_directory_path "$copilot_dir"
    validate_directory_path "$copilot_agents_dir"
    if [[ "$codespaces_environment" == "true" ]]; then
        inspect_codespaces_bashrc
        ensure_codespaces_zsh
    fi

    ensure_checkout \
        "Oh My Zsh" \
        "$OH_MY_ZSH_REPOSITORY" \
        "$OH_MY_ZSH_REVISION" \
        "$oh_my_zsh_dir" \
        "oh-my-zsh.sh"
    ensure_checkout \
        "zsh-autosuggestions" \
        "$ZSH_AUTOSUGGESTIONS_REPOSITORY" \
        "$ZSH_AUTOSUGGESTIONS_REVISION" \
        "$autosuggestions_dir" \
        "zsh-autosuggestions.plugin.zsh"
    ensure_checkout \
        "zsh-syntax-highlighting" \
        "$ZSH_SYNTAX_HIGHLIGHTING_REPOSITORY" \
        "$ZSH_SYNTAX_HIGHLIGHTING_REVISION" \
        "$syntax_highlighting_dir" \
        "zsh-syntax-highlighting.plugin.zsh"

    ensure_private_directory "$copilot_dir"
    ensure_private_directory "$copilot_agents_dir"
    for agent_file in "${COPILOT_AGENT_FILES[@]}"; do
        ensure_managed_link \
            "$COPILOT_AGENT_DIR/$agent_file" \
            "$copilot_agents_dir/$agent_file"
    done

    ensure_managed_link "$SHELL_CONFIG_DIR/zprofile" "$HOME/.zprofile"
    ensure_managed_link "$SHELL_CONFIG_DIR/zshrc" "$HOME/.zshrc"
    ensure_managed_link "$SHELL_CONFIG_DIR/aliases.zsh" "$zsh_custom_dir/aliases.zsh"
    ensure_managed_link "$SHELL_CONFIG_DIR/functions.zsh" "$zsh_custom_dir/functions.zsh"

    if [[ "$codespaces_environment" == "true" ]]; then
        ensure_codespaces_bashrc_bridge
        configure_codespaces_login_shell
    fi

    log "Dotfiles installation complete."
    if [[ "$codespaces_environment" == "true" ]]; then
        log "Codespaces zsh startup is configured for login and initial web terminals."
    else
        log "Git configuration and the login shell were left unchanged."
    fi
}

main "$@"
