#!/usr/bin/env bash

set -Eeuo pipefail

readonly OH_MY_ZSH_REPOSITORY="https://github.com/ohmyzsh/ohmyzsh.git"
readonly OH_MY_ZSH_REVISION="e1d1f0dcd53d87096e5bfa48cb1c30d37cb7e5bf"
readonly ZSH_AUTOSUGGESTIONS_REPOSITORY="https://github.com/zsh-users/zsh-autosuggestions.git"
readonly ZSH_AUTOSUGGESTIONS_REVISION="85919cd1ffa7d2d5412f6d3fe437ebdbeeec4fc5"
readonly ZSH_SYNTAX_HIGHLIGHTING_REPOSITORY="https://github.com/zsh-users/zsh-syntax-highlighting.git"
readonly ZSH_SYNTAX_HIGHLIGHTING_REVISION="1d85c692615a25fe2293bdd44b34c217d5d2bf04"
readonly DEPENDENCY_BRANCH="master"

repo_root="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
readonly REPO_ROOT="$repo_root"
readonly SHELL_CONFIG_DIR="$REPO_ROOT/shell"
readonly COPILOT_AGENT_DIR="$REPO_ROOT/copilot/agents"
readonly COPILOT_AGENT_FILES=(
    "blocker-review.md"
    "pr-review.md"
)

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

main() {
    local oh_my_zsh_dir
    local zsh_custom_dir
    local autosuggestions_dir
    local syntax_highlighting_dir
    local copilot_dir
    local copilot_agents_dir
    local agent_file

    (($# == 0)) || die "this installer does not accept arguments"
    [[ -n "${HOME:-}" ]] || die "HOME must be set"
    [[ "$HOME" == /* ]] || die "HOME must be an absolute path"
    [[ -d "$HOME" ]] || die "HOME directory '$HOME' does not exist"

    require_command git
    require_command zsh

    oh_my_zsh_dir="$HOME/.oh-my-zsh"
    zsh_custom_dir="$oh_my_zsh_dir/custom"
    autosuggestions_dir="$zsh_custom_dir/plugins/zsh-autosuggestions"
    syntax_highlighting_dir="$zsh_custom_dir/plugins/zsh-syntax-highlighting"
    copilot_dir="$HOME/.copilot"
    copilot_agents_dir="$copilot_dir/agents"

    # Preflight every managed path before making any filesystem changes.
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

    ensure_managed_link "$SHELL_CONFIG_DIR/zshrc" "$HOME/.zshrc"
    ensure_managed_link "$SHELL_CONFIG_DIR/aliases.zsh" "$zsh_custom_dir/aliases.zsh"
    ensure_managed_link "$SHELL_CONFIG_DIR/functions.zsh" "$zsh_custom_dir/functions.zsh"

    log "Dotfiles installation complete."
    log "Git configuration and the login shell were left unchanged."
}

main "$@"
