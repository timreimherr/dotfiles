#!/usr/bin/env bash

set -Eeuo pipefail

readonly REPO_ROOT="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.." >/dev/null 2>&1 && pwd)"
readonly TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-shell-test.XXXXXX")"
readonly EMPTY_BIN="$TEST_ROOT/empty bin"
readonly PATH_ASSERTIONS_FILE="$TEST_ROOT/path assertions.zsh"
readonly RM_BIN="$(command -v rm)"
readonly ZSH_BIN="$(command -v zsh)"
export EMPTY_BIN PATH_ASSERTIONS_FILE

cleanup() {
    local status=$?

    trap - EXIT
    "$RM_BIN" -R "$TEST_ROOT"
    exit "$status"
}
trap cleanup EXIT

fail() {
    printf 'not ok - %s\n' "$*" >&2
    exit 1
}

assert_file_content() {
    local path="$1"
    local expected="$2"

    [[ -f "$path" ]] || fail "expected file '$path'"
    [[ "$(<"$path")" == "$expected" ]] ||
        fail "unexpected content in '$path'"
}

render_zprofile() {
    local destination="$1"
    local opt_prefix="$2"
    local usr_local_prefix="$3"

    sed \
        -e "s|/opt/homebrew|$opt_prefix|g" \
        -e "s|/usr/local|$usr_local_prefix|g" \
        "$REPO_ROOT/shell/zprofile" >"$destination"
}

make_brew_mock() {
    local brew_path="$1"

    mkdir -p -- "${brew_path%/*}"
    cat >"$brew_path" <<'MOCK_BREW'
#!/bin/sh

set -eu

[ "$#" -eq 1 ] && [ "$1" = "shellenv" ] || exit 80
printf '%s\n' "$1" >>"${MOCK_BREW_LOG:?}"
printf "export HOMEBREW_PREFIX='%s'\n" "${MOCK_BREW_PREFIX:?}"
printf "export PATH='%s/bin':\"\$PATH\"\n" "$MOCK_BREW_PREFIX"
MOCK_BREW
    chmod +x "$brew_path"
}

mkdir -p "$EMPTY_BIN"
cat >"$PATH_ASSERTIONS_FILE" <<'PATH_ASSERTIONS'
assert_path_count() {
    local wanted="$1"
    local expected="$2"
    local entry
    integer count=0

    for entry in "${path[@]}"; do
        [[ "$entry" == "$wanted" ]] && ((count += 1))
    done

    ((count == expected))
}

assert_unique_path() {
    local entry

    for entry in "${path[@]}"; do
        assert_path_count "$entry" 1 || return 1
    done
}
PATH_ASSERTIONS

mock_say_bin="$TEST_ROOT/mock say bin"
say_log="$TEST_ROOT/say.log"
hook_log="$TEST_ROOT/hooks.log"
status_log="$TEST_ROOT/status.log"
mkdir -p "$mock_say_bin"
cat >"$mock_say_bin/say" <<'MOCK_SAY'
#!/bin/sh

printf '%s\n' "$1" >>"${MOCK_SAY_LOG:?}"
MOCK_SAY
chmod +x "$mock_say_bin/say"

FUNCTIONS_FILE="$REPO_ROOT/shell/functions.zsh" \
HOOK_LOG="$hook_log" \
MOCK_SAY_LOG="$say_log" \
PATH="$mock_say_bin" \
STATUS_LOG="$status_log" \
    "$ZSH_BIN" -f <<'ZSH' || fail "notification and hook behavior failed"
precmd_functions=(unrelated_precmd)
unrelated_precmd() {
    return 0
}

source "$FUNCTIONS_FILE"
source "$FUNCTIONS_FILE"
print -rl -- "${precmd_functions[@]}" >"$HOOK_LOG"

OSTYPE=darwin-test
false; noti
failure_status=$?
true; noti
success_status=$?
OSTYPE=linux-gnu
false; _dotfiles_noti_precmd
hook_status=$?
print -r -- "$failure_status $success_status $hook_status" >"$STATUS_LOG"
ZSH

assert_file_content "$hook_log" $'unrelated_precmd\n_dotfiles_noti_precmd'
assert_file_content "$say_log" $'error\nOK'
assert_file_content "$status_log" "1 0 0"

missing_say_output="$TEST_ROOT/missing-say-output"
FUNCTIONS_FILE="$REPO_ROOT/shell/functions.zsh" \
PATH="$EMPTY_BIN" \
    "$ZSH_BIN" -f >"$missing_say_output" 2>&1 <<'ZSH' ||
    fail "missing say handling failed"
source "$FUNCTIONS_FILE"

for platform in linux-gnu darwin-test; do
    OSTYPE="$platform"
    false; noti
    [[ "$?" == 1 ]] || exit 10
    true; noti
    [[ "$?" == 0 ]] || exit 11
done
ZSH
[[ ! -s "$missing_say_output" ]] ||
    fail "missing say produced unexpected output"
printf '%s\n' "ok - notifications preserve status and hooks are idempotent"

alias_home="$TEST_ROOT/alias home"
mkdir -p "$alias_home/Workspace"
HOME="$alias_home" \
ALIASES_FILE="$REPO_ROOT/shell/aliases.zsh" \
    "$ZSH_BIN" -f <<'ZSH' || fail "alias behavior failed"
source "$ALIASES_FILE"

[[ -z "${aliases[test]-}" ]] || exit 20
[[ "$(whence -w test)" == "test: builtin" ]] || exit 21
builtin test -n "available" || exit 22
[[ -z "${aliases[github]-}" ]] || exit 23
eval 'work'
[[ "${PWD:A}" == "${HOME:A}/Workspace" ]] || exit 24
ZSH
printf '%s\n' "ok - test remains a builtin and stale checkout aliases are absent"

zshrc_home="$TEST_ROOT/zsh home"
go_bin="$TEST_ROOT/mock go bin"
go_workspace="$TEST_ROOT/Go workspace"
missing_go_workspace="$TEST_ROOT/missing Go workspace"
go_log="$TEST_ROOT/go.log"
missing_go_log="$TEST_ROOT/missing-go.log"
mkdir -p \
    "$zshrc_home/.oh-my-zsh" \
    "$go_bin" \
    "$go_workspace/bin" \
    "$missing_go_workspace"
: >"$zshrc_home/.oh-my-zsh/oh-my-zsh.sh"
cat >"$go_bin/go" <<'MOCK_GO'
#!/bin/sh

set -eu

[ "$#" -eq 2 ] && [ "$1" = "env" ] && [ "$2" = "GOPATH" ] ||
    exit 70
printf '%s\n' "$*" >>"${MOCK_GO_LOG:?}"
printf '%s\n' "${MOCK_GOPATH:?}"
MOCK_GO
chmod +x "$go_bin/go"

GO_BIN="$go_bin" \
HOME="$zshrc_home" \
MOCK_GO_LOG="$go_log" \
MOCK_GOPATH="$go_workspace" \
PATH="$go_bin:$EMPTY_BIN:$go_bin" \
ZSHRC_FILE="$REPO_ROOT/shell/zshrc" \
    "$ZSH_BIN" -f <<'ZSH' || fail "zshrc repeated-source behavior failed"
source "$PATH_ASSERTIONS_FILE"
source "$ZSHRC_FILE"
source "$ZSHRC_FILE"

[[ "$ZSH" == "$HOME/.oh-my-zsh" ]] || exit 30
assert_path_count "$GO_BIN" 1 || exit 31
assert_path_count "$MOCK_GOPATH/bin" 1 || exit 32
assert_unique_path || exit 33
ZSH
assert_file_content "$go_log" $'env GOPATH\nenv GOPATH'

HOME="$zshrc_home" \
MOCK_GO_LOG="$missing_go_log" \
MOCK_GOPATH="$missing_go_workspace" \
PATH="$go_bin:$EMPTY_BIN" \
ZSHRC_FILE="$REPO_ROOT/shell/zshrc" \
    "$ZSH_BIN" -f <<'ZSH' || fail "zshrc missing Go bin behavior failed"
source "$PATH_ASSERTIONS_FILE"
source "$ZSHRC_FILE"

assert_path_count "$MOCK_GOPATH/bin" 0 || exit 34
assert_unique_path || exit 35
ZSH
printf '%s\n' "ok - zshrc quotes paths and keeps conditional PATH entries unique"

grep -Fq "/opt/homebrew/bin/brew" "$REPO_ROOT/shell/zprofile" ||
    fail "zprofile does not check the Apple Silicon Homebrew path"
grep -Fq "/usr/local/bin/brew" "$REPO_ROOT/shell/zprofile" ||
    fail "zprofile does not check the Intel Homebrew path"

opt_prefix="$TEST_ROOT/Homebrew opt prefix"
usr_prefix="$TEST_ROOT/Homebrew usr prefix"
rbenv_bin="$TEST_ROOT/mock rbenv bin"
rbenv_shims="$TEST_ROOT/rbenv shims"
opt_brew_log="$TEST_ROOT/opt-brew.log"
rbenv_log="$TEST_ROOT/rbenv.log"
opt_zprofile="$TEST_ROOT/opt zprofile"
make_brew_mock "$opt_prefix/bin/brew"
mkdir -p "$rbenv_bin" "$rbenv_shims"
cat >"$rbenv_bin/rbenv" <<'MOCK_RBENV'
#!/bin/sh

set -eu

[ "$#" -eq 3 ] &&
    [ "$1" = "init" ] &&
    [ "$2" = "-" ] &&
    [ "$3" = "zsh" ] ||
    exit 90
printf '%s\n' "$*" >>"${MOCK_RBENV_LOG:?}"
printf "export PATH='%s':\"\$PATH\"\n" "${MOCK_RBENV_SHIMS:?}"
printf '%s\n' "export RBENV_INITIALIZED=1"
MOCK_RBENV
chmod +x "$rbenv_bin/rbenv"
render_zprofile "$opt_zprofile" "$opt_prefix" "$usr_prefix"

MOCK_BREW_LOG="$opt_brew_log" \
MOCK_BREW_PREFIX="$opt_prefix" \
MOCK_RBENV_LOG="$rbenv_log" \
MOCK_RBENV_SHIMS="$rbenv_shims" \
PATH="$rbenv_bin:$EMPTY_BIN:$rbenv_bin" \
RBENV_BIN="$rbenv_bin" \
ZPROFILE_FILE="$opt_zprofile" \
    "$ZSH_BIN" -f <<'ZSH' || fail "Apple Silicon and rbenv startup failed"
source "$PATH_ASSERTIONS_FILE"
unset HOMEBREW_PREFIX RBENV_INITIALIZED
source "$ZPROFILE_FILE"
source "$ZPROFILE_FILE"

[[ "$HOMEBREW_PREFIX" == "$MOCK_BREW_PREFIX" ]] || exit 40
[[ "$RBENV_INITIALIZED" == 1 ]] || exit 41
assert_path_count "$MOCK_BREW_PREFIX/bin" 1 || exit 42
assert_path_count "$MOCK_RBENV_SHIMS" 1 || exit 43
assert_path_count "$RBENV_BIN" 1 || exit 44
assert_unique_path || exit 45
ZSH
assert_file_content "$opt_brew_log" $'shellenv\nshellenv'
assert_file_content "$rbenv_log" $'init - zsh\ninit - zsh'

intel_opt_prefix="$TEST_ROOT/absent opt prefix"
intel_prefix="$TEST_ROOT/Homebrew intel prefix"
intel_brew_log="$TEST_ROOT/intel-brew.log"
intel_zprofile="$TEST_ROOT/intel zprofile"
make_brew_mock "$intel_prefix/bin/brew"
render_zprofile "$intel_zprofile" "$intel_opt_prefix" "$intel_prefix"

MOCK_BREW_LOG="$intel_brew_log" \
MOCK_BREW_PREFIX="$intel_prefix" \
PATH="$EMPTY_BIN:$EMPTY_BIN" \
ZPROFILE_FILE="$intel_zprofile" \
    "$ZSH_BIN" -f <<'ZSH' || fail "Intel Homebrew startup failed"
source "$PATH_ASSERTIONS_FILE"
unset HOMEBREW_PREFIX RBENV_INITIALIZED
source "$ZPROFILE_FILE"
source "$ZPROFILE_FILE"

[[ "$HOMEBREW_PREFIX" == "$MOCK_BREW_PREFIX" ]] || exit 50
[[ -z "${RBENV_INITIALIZED-}" ]] || exit 51
assert_path_count "$MOCK_BREW_PREFIX/bin" 1 || exit 52
assert_unique_path || exit 53
ZSH
assert_file_content "$intel_brew_log" $'shellenv\nshellenv'

absent_opt_prefix="$TEST_ROOT/absent Homebrew opt"
absent_intel_prefix="$TEST_ROOT/absent Homebrew intel"
absent_zprofile="$TEST_ROOT/absent zprofile"
absent_output="$TEST_ROOT/absent-output"
render_zprofile \
    "$absent_zprofile" \
    "$absent_opt_prefix" \
    "$absent_intel_prefix"

PATH="$EMPTY_BIN:$EMPTY_BIN" \
ZPROFILE_FILE="$absent_zprofile" \
    "$ZSH_BIN" -f >"$absent_output" 2>&1 <<'ZSH' ||
    fail "absent Homebrew and rbenv handling failed"
source "$PATH_ASSERTIONS_FILE"
unset HOMEBREW_PREFIX RBENV_INITIALIZED
OSTYPE=linux-gnu
source "$ZPROFILE_FILE"
source "$ZPROFILE_FILE"

[[ -z "${HOMEBREW_PREFIX-}" ]] || exit 60
[[ -z "${RBENV_INITIALIZED-}" ]] || exit 61
assert_path_count "$EMPTY_BIN" 1 || exit 62
assert_unique_path || exit 63
ZSH
[[ ! -s "$absent_output" ]] ||
    fail "absent Homebrew or rbenv produced unexpected output"
printf '%s\n' "ok - zprofile handles both Homebrew layouts, rbenv, and clean no-ops"

for docker_state in present absent; do
    docker_home="$TEST_ROOT/docker $docker_state home"
    mkdir -p "$docker_home"
    if [[ "$docker_state" == present ]]; then
        mkdir -p "$docker_home/.docker/bin"
    fi

    HOME="$docker_home" \
    PATH="$EMPTY_BIN" \
    ZPROFILE_FILE="$absent_zprofile" \
        "$ZSH_BIN" -f <<'ZSH' || fail "Docker PATH handling failed"
source "$PATH_ASSERTIONS_FILE"
source "$ZPROFILE_FILE"
source "$ZPROFILE_FILE"

if [[ -d "$HOME/.docker/bin" ]]; then
    assert_path_count "$HOME/.docker/bin" 1 || exit 70
else
    assert_path_count "$HOME/.docker/bin" 0 || exit 71
fi
assert_unique_path || exit 72
ZSH
done
printf '%s\n' "ok - Docker PATH is conditional and unique"

printf '%s\n' "All shell configuration tests passed."
