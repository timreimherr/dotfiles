#!/usr/bin/env bash

set -Eeuo pipefail

readonly REPO_ROOT="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.." >/dev/null 2>&1 && pwd)"
readonly INSTALLER="$REPO_ROOT/install.sh"
readonly TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-codespaces-test.XXXXXX")"
readonly SCRIPT_COMMAND="$(command -v script || true)"
readonly HOST_PLATFORM="$(uname -s)"
readonly MOCK_USER="codespace-test-$$"
readonly BEGIN_MARKER="# >>> dotfiles Codespaces zsh bridge >>>"
readonly END_MARKER="# <<< dotfiles Codespaces zsh bridge <<<"

SCENARIO_ROOT=""
SCENARIO_HOME=""
SCENARIO_BIN=""
SCENARIO_OUTSIDE=""
LOGIN_SHELL_FILE=""
SUDO_LOG=""
CHSH_LOG=""
APT_LOG=""
GIT_LOG=""
ID_LOG=""
GETENT_LOG=""
ZSH_LOG=""

cleanup() {
    local status=$?

    trap - EXIT
    rm -R "$TEST_ROOT"
    exit "$status"
}
trap cleanup EXIT

fail() {
    printf 'not ok - %s\n' "$*" >&2
    exit 1
}

assert_empty() {
    local path="$1"

    [[ ! -s "$path" ]] || fail "expected no invocations in '$path'"
}

assert_contains() {
    local path="$1"
    local expected="$2"

    grep -Fq "$expected" "$path" ||
        fail "expected '$path' to contain '$expected'"
}

assert_line() {
    local path="$1"
    local expected="$2"

    grep -Fqx -- "$expected" "$path" ||
        fail "expected exact line '$expected' in '$path'"
}

assert_files_equal() {
    local actual="$1"
    local expected="$2"

    cmp -s "$actual" "$expected" ||
        fail "file bytes differ: '$actual' and '$expected'"
}

file_fingerprint() {
    local path="$1"

    cksum <"$path"
}

assert_file_unchanged() {
    local path="$1"
    local expected_fingerprint="$2"

    [[ "$(file_fingerprint "$path")" == "$expected_fingerprint" ]] ||
        fail "bytes changed for '$path'"
}

file_mode() {
    local path="$1"

    case "$HOST_PLATFORM" in
        Darwin)
            stat -f '%Lp' "$path"
            ;;
        Linux)
            stat -c '%a' "$path"
            ;;
        *)
            fail "unsupported test host for mode checks: $HOST_PLATFORM"
            ;;
    esac
}

assert_marker_count() {
    local path="$1"
    local marker="$2"
    local expected="$3"
    local actual

    actual="$(grep -Fxc "$marker" "$path" || true)"
    [[ "$actual" == "$expected" ]] ||
        fail "expected $expected copies of '$marker' in '$path', found $actual"
}

write_bridge() {
    printf '%s\n' \
        "$BEGIN_MARKER" \
        'if [[ "${CODESPACES:-}" == "true" ]] &&' \
        '    [[ "${DOTFILES_STAY_BASH:-}" != "1" ]] &&' \
        '    [[ $- == *i* ]] &&' \
        '    [[ -t 0 && -t 1 ]] &&' \
        '    command -v zsh >/dev/null 2>&1; then' \
        '    exec zsh -l' \
        'fi' \
        "$END_MARKER"
}

link_core_commands() {
    local command_name
    local command_path

    for command_name in \
        bash \
        basename \
        cat \
        chmod \
        cmp \
        cp \
        dirname \
        ln \
        mkdir \
        mktemp \
        mv \
        readlink \
        rm; do
        command_path="$(command -v "$command_name")" ||
            fail "test host is missing '$command_name'"
        ln -s "$command_path" "$SCENARIO_BIN/$command_name"
    done
}

install_mock_zsh() {
    cat >"$SCENARIO_BIN/zsh" <<'MOCK_ZSH'
#!/usr/bin/env bash

set -Eeuo pipefail

printf '%s\n' "$*" >>"${MOCK_ZSH_LOG:?}"
printf '%s\n' "mock zsh"
MOCK_ZSH
    chmod +x "$SCENARIO_BIN/zsh"
}

create_command_mocks() {
    cat >"$SCENARIO_BIN/git" <<'MOCK_GIT'
#!/usr/bin/env bash

set -Eeuo pipefail

printf '%s\n' "$*" >>"${MOCK_GIT_LOG:?}"
printf 'unexpected git invocation: %s\n' "$*" >&2
exit 90
MOCK_GIT

    cat >"$SCENARIO_BIN/uname" <<'MOCK_UNAME'
#!/usr/bin/env bash

set -Eeuo pipefail

[[ "${1:-}" == "-s" ]] || {
    printf 'unexpected uname invocation: %s\n' "$*" >&2
    exit 91
}
printf '%s\n' "${MOCK_UNAME:?}"
MOCK_UNAME

    cat >"$SCENARIO_BIN/id" <<'MOCK_ID'
#!/usr/bin/env bash

set -Eeuo pipefail

printf '%s\n' "$*" >>"${MOCK_ID_LOG:?}"
[[ "$*" == "-un" ]] || {
    printf 'unexpected id invocation: %s\n' "$*" >&2
    exit 92
}
printf '%s\n' "${MOCK_USER:?}"
MOCK_ID

    cat >"$SCENARIO_BIN/getent" <<'MOCK_GETENT'
#!/usr/bin/env bash

set -Eeuo pipefail

printf '%s\n' "$*" >>"${MOCK_GETENT_LOG:?}"
[[ "${MOCK_GETENT_FAIL:-0}" != "1" ]] || exit 93
[[ "$*" == "passwd ${MOCK_USER:?}" ]] || {
    printf 'unexpected getent invocation: %s\n' "$*" >&2
    exit 94
}
login_shell="$(<"${MOCK_LOGIN_SHELL_FILE:?}")"
printf '%s:x:1000:1000:Codespaces Test:%s:%s\n' \
    "$MOCK_USER" \
    "${HOME:?}" \
    "$login_shell"
MOCK_GETENT

    cat >"$SCENARIO_BIN/sudo" <<'MOCK_SUDO'
#!/usr/bin/env bash

set -Eeuo pipefail

printf '%s\n' "$*" >>"${MOCK_SUDO_LOG:?}"
"$@"
MOCK_SUDO

    cat >"$SCENARIO_BIN/chsh" <<'MOCK_CHSH'
#!/usr/bin/env bash

set -Eeuo pipefail

printf '%s\n' "$*" >>"${MOCK_CHSH_LOG:?}"
[[ $# == 3 && "$1" == "${MOCK_USER:?}" && "$2" == "--shell" ]] || {
    printf 'unexpected chsh invocation: %s\n' "$*" >&2
    exit 95
}
[[ "${MOCK_CHSH_FAIL:-0}" != "1" ]] || exit 97
printf '%s' "$3" >"${MOCK_LOGIN_SHELL_FILE:?}"
MOCK_CHSH

    cat >"$SCENARIO_BIN/apt-get" <<'MOCK_APT'
#!/usr/bin/env bash

set -Eeuo pipefail

printf '%s\n' "$*" >>"${MOCK_APT_LOG:?}"
case "$*" in
    "update -y")
        ;;
    "install -y zsh")
        cat >"${MOCK_BIN:?}/zsh" <<'MOCK_ZSH'
#!/usr/bin/env bash

set -Eeuo pipefail

printf '%s\n' "$*" >>"${MOCK_ZSH_LOG:?}"
printf '%s\n' "mock zsh"
MOCK_ZSH
        chmod +x "$MOCK_BIN/zsh"
        ;;
    *)
        printf 'unexpected apt-get invocation: %s\n' "$*" >&2
        exit 96
        ;;
esac
MOCK_APT

    chmod +x \
        "$SCENARIO_BIN/git" \
        "$SCENARIO_BIN/uname" \
        "$SCENARIO_BIN/id" \
        "$SCENARIO_BIN/getent" \
        "$SCENARIO_BIN/sudo" \
        "$SCENARIO_BIN/chsh" \
        "$SCENARIO_BIN/apt-get"
}

prepare_dependencies() {
    local autosuggestions_dir="$SCENARIO_HOME/.oh-my-zsh/custom/plugins/zsh-autosuggestions"
    local syntax_highlighting_dir="$SCENARIO_HOME/.oh-my-zsh/custom/plugins/zsh-syntax-highlighting"

    mkdir -p "$autosuggestions_dir" "$syntax_highlighting_dir"
    : >"$SCENARIO_HOME/.oh-my-zsh/oh-my-zsh.sh"
    : >"$autosuggestions_dir/zsh-autosuggestions.plugin.zsh"
    : >"$syntax_highlighting_dir/zsh-syntax-highlighting.plugin.zsh"
}

new_scenario() {
    local name="$1"
    local zsh_state="$2"
    local apt_state="$3"

    SCENARIO_ROOT="$TEST_ROOT/$name"
    SCENARIO_HOME="$SCENARIO_ROOT/home"
    SCENARIO_BIN="$SCENARIO_ROOT/bin"
    SCENARIO_OUTSIDE="$SCENARIO_ROOT/outside"
    LOGIN_SHELL_FILE="$SCENARIO_ROOT/login-shell"
    SUDO_LOG="$SCENARIO_ROOT/sudo.log"
    CHSH_LOG="$SCENARIO_ROOT/chsh.log"
    APT_LOG="$SCENARIO_ROOT/apt.log"
    GIT_LOG="$SCENARIO_ROOT/git.log"
    ID_LOG="$SCENARIO_ROOT/id.log"
    GETENT_LOG="$SCENARIO_ROOT/getent.log"
    ZSH_LOG="$SCENARIO_ROOT/zsh.log"

    mkdir -p "$SCENARIO_HOME" "$SCENARIO_BIN" "$SCENARIO_OUTSIDE"
    printf '%s' "/bin/bash" >"$LOGIN_SHELL_FILE"
    : >"$SUDO_LOG"
    : >"$CHSH_LOG"
    : >"$APT_LOG"
    : >"$GIT_LOG"
    : >"$ID_LOG"
    : >"$GETENT_LOG"
    : >"$ZSH_LOG"

    link_core_commands
    create_command_mocks
    prepare_dependencies

    case "$zsh_state" in
        present)
            install_mock_zsh
            ;;
        missing)
            ;;
        *)
            fail "unknown zsh mock state: $zsh_state"
            ;;
    esac

    case "$apt_state" in
        present)
            ;;
        missing)
            rm "$SCENARIO_BIN/apt-get"
            ;;
        *)
            fail "unknown apt-get mock state: $apt_state"
            ;;
    esac
}

run_installer() {
    local codespaces_value="$1"
    local mock_platform="${2:-Linux}"

    (
        cd "$SCENARIO_OUTSIDE"
        export HOME="$SCENARIO_HOME"
        export PATH="$SCENARIO_BIN"
        export SHELL="/bin/bash"
        export MOCK_BIN="$SCENARIO_BIN"
        export MOCK_USER
        export MOCK_UNAME="$mock_platform"
        export MOCK_LOGIN_SHELL_FILE="$LOGIN_SHELL_FILE"
        export MOCK_SUDO_LOG="$SUDO_LOG"
        export MOCK_CHSH_LOG="$CHSH_LOG"
        export MOCK_APT_LOG="$APT_LOG"
        export MOCK_GIT_LOG="$GIT_LOG"
        export MOCK_ID_LOG="$ID_LOG"
        export MOCK_GETENT_LOG="$GETENT_LOG"
        export MOCK_ZSH_LOG="$ZSH_LOG"
        export MOCK_GETENT_FAIL="${MOCK_GETENT_FAIL:-0}"
        export MOCK_CHSH_FAIL="${MOCK_CHSH_FAIL:-0}"

        if [[ "$codespaces_value" == "unset" ]]; then
            unset CODESPACES
        else
            export CODESPACES="$codespaces_value"
        fi

        "$INSTALLER"
    )
}

reset_invocation_logs() {
    : >"$SUDO_LOG"
    : >"$CHSH_LOG"
    : >"$APT_LOG"
    : >"$ID_LOG"
    : >"$GETENT_LOG"
    : >"$ZSH_LOG"
}

assert_refused_without_mutation() {
    local expected_error="$1"
    local output_path="$SCENARIO_ROOT/refusal-output"
    local bashrc_fingerprint

    bashrc_fingerprint="$(file_fingerprint "$SCENARIO_HOME/.bashrc")"
    if run_installer true >"$output_path" 2>&1; then
        fail "installer accepted unsafe Codespaces Bash markers"
    fi

    assert_file_unchanged "$SCENARIO_HOME/.bashrc" "$bashrc_fingerprint"
    assert_contains "$output_path" "$expected_error"
    assert_empty "$SUDO_LOG"
    assert_empty "$CHSH_LOG"
    assert_empty "$APT_LOG"
    assert_empty "$GIT_LOG"
    [[ ! -e "$SCENARIO_HOME/.zshrc" ]] ||
        fail "managed links were created after unsafe Bash markers"
}

run_interactive_pty() {
    local runner_path="$1"
    local stay_bash="$2"
    local bash_command_log="$3"
    local quoted_runner

    [[ -n "$SCRIPT_COMMAND" ]] ||
        fail "the host does not provide the script command required for PTY tests"

    (
        export HOME="$SCENARIO_HOME"
        export PATH="$SCENARIO_BIN"
        export TERM="xterm"
        export CODESPACES="true"
        export MOCK_ZSH_LOG="$ZSH_LOG"
        export MOCK_BASH_COMMAND_LOG="$bash_command_log"
        if [[ "$stay_bash" == "true" ]]; then
            export DOTFILES_STAY_BASH=1
        else
            unset DOTFILES_STAY_BASH
        fi

        case "$HOST_PLATFORM" in
            Darwin)
                "$SCRIPT_COMMAND" -q /dev/null "$runner_path" >/dev/null
                ;;
            Linux)
                printf -v quoted_runner '%q' "$runner_path"
                "$SCRIPT_COMMAND" -q -c "$quoted_runner" /dev/null >/dev/null
                ;;
            *)
                fail "unsupported test host for PTY checks: $HOST_PLATFORM"
                ;;
        esac
    )
}

new_scenario "non-codespaces" present present
printf '%s' "preserve non-Codespaces bashrc" >"$SCENARIO_HOME/.bashrc"
non_codespaces_fingerprint="$(file_fingerprint "$SCENARIO_HOME/.bashrc")"
run_installer unset >/dev/null
assert_file_unchanged "$SCENARIO_HOME/.bashrc" "$non_codespaces_fingerprint"
assert_empty "$SUDO_LOG"
assert_empty "$CHSH_LOG"
assert_empty "$APT_LOG"
assert_empty "$ID_LOG"
assert_empty "$GETENT_LOG"
printf '%s\n' "ok - CODESPACES unset leaves Bash and account state alone"

new_scenario "non-codespaces-missing-zsh" missing present
printf '%s\n' "preserve missing-zsh bashrc" >"$SCENARIO_HOME/.bashrc"
non_codespaces_missing_fingerprint="$(file_fingerprint "$SCENARIO_HOME/.bashrc")"
if run_installer unset >"$SCENARIO_ROOT/output" 2>&1; then
    fail "non-Codespaces install succeeded without zsh"
fi
assert_file_unchanged \
    "$SCENARIO_HOME/.bashrc" \
    "$non_codespaces_missing_fingerprint"
assert_contains "$SCENARIO_ROOT/output" "required command 'zsh' was not found"
assert_empty "$SUDO_LOG"
assert_empty "$APT_LOG"
printf '%s\n' "ok - missing zsh never triggers non-Codespaces package changes"

new_scenario "already-correct" present present
printf '%s\n' "existing Codespaces bashrc" >"$SCENARIO_HOME/.bashrc"
printf '%s' "$SCENARIO_BIN/zsh" >"$LOGIN_SHELL_FILE"
chmod 640 "$SCENARIO_HOME/.bashrc"
run_installer true >/dev/null
assert_marker_count "$SCENARIO_HOME/.bashrc" "$BEGIN_MARKER" 1
assert_marker_count "$SCENARIO_HOME/.bashrc" "$END_MARKER" 1
[[ "$(file_mode "$SCENARIO_HOME/.bashrc")" == "640" ]] ||
    fail "managed-block install did not preserve .bashrc permissions"
assert_empty "$SUDO_LOG"
assert_empty "$CHSH_LOG"
assert_empty "$APT_LOG"
assert_line "$GETENT_LOG" "passwd $MOCK_USER"
printf '%s\n' "ok - an existing zsh login shell is detected without chsh"

new_scenario "layered-install" present present
original_bashrc='export BEFORE="  keep spacing  "
printf "%s" "last line without newline"'
printf '%s' "$original_bashrc" >"$SCENARIO_HOME/.bashrc"
chmod 640 "$SCENARIO_HOME/.bashrc"
expected_bashrc="$SCENARIO_ROOT/expected-bashrc"
{
    printf '%s\n' "$original_bashrc"
    write_bridge
} >"$expected_bashrc"

run_installer true >/dev/null
assert_files_equal "$SCENARIO_HOME/.bashrc" "$expected_bashrc"
assert_marker_count "$SCENARIO_HOME/.bashrc" "$BEGIN_MARKER" 1
assert_marker_count "$SCENARIO_HOME/.bashrc" "$END_MARKER" 1
assert_line \
    "$SUDO_LOG" \
    "chsh $MOCK_USER --shell $SCENARIO_BIN/zsh"
assert_line \
    "$CHSH_LOG" \
    "$MOCK_USER --shell $SCENARIO_BIN/zsh"
[[ "$(<"$LOGIN_SHELL_FILE")" == "$SCENARIO_BIN/zsh" ]] ||
    fail "mock login shell was not changed to zsh"
[[ "$(file_mode "$SCENARIO_HOME/.bashrc")" == "640" ]] ||
    fail "first managed-block install changed .bashrc permissions"

installed_bashrc_fingerprint="$(file_fingerprint "$SCENARIO_HOME/.bashrc")"
reset_invocation_logs
run_installer true >/dev/null
assert_file_unchanged \
    "$SCENARIO_HOME/.bashrc" \
    "$installed_bashrc_fingerprint"
assert_marker_count "$SCENARIO_HOME/.bashrc" "$BEGIN_MARKER" 1
assert_marker_count "$SCENARIO_HOME/.bashrc" "$END_MARKER" 1
assert_empty "$SUDO_LOG"
assert_empty "$CHSH_LOG"
assert_empty "$APT_LOG"
printf '%s\n' "ok - first install, chsh, byte preservation, and reruns are idempotent"

new_scenario "replace-block" present present
printf '%s' "$SCENARIO_BIN/zsh" >"$LOGIN_SHELL_FILE"
{
    printf 'prefix with tabs\tand spaces  \n'
    printf '%s\n' \
        "$BEGIN_MARKER" \
        "obsolete bridge content" \
        "$END_MARKER"
    printf '%s' "suffix without newline  "
} >"$SCENARIO_HOME/.bashrc"
replacement_expected="$SCENARIO_ROOT/replacement-expected"
{
    printf 'prefix with tabs\tand spaces  \n'
    write_bridge
    printf '%s' "suffix without newline  "
} >"$replacement_expected"
run_installer true >/dev/null
assert_files_equal "$SCENARIO_HOME/.bashrc" "$replacement_expected"
assert_marker_count "$SCENARIO_HOME/.bashrc" "$BEGIN_MARKER" 1
assert_marker_count "$SCENARIO_HOME/.bashrc" "$END_MARKER" 1
printf '%s\n' "ok - managed-block updates preserve surrounding bytes"

new_scenario "partial-marker" present present
printf '%s\n' \
    "before partial marker" \
    "$BEGIN_MARKER" \
    "unterminated content" >"$SCENARIO_HOME/.bashrc"
assert_refused_without_mutation "missing its end marker"
printf '%s\n' "ok - partial managed markers are refused without mutation"

new_scenario "duplicate-markers" present present
{
    write_bridge
    write_bridge
} >"$SCENARIO_HOME/.bashrc"
assert_refused_without_mutation "duplicate or nested"
printf '%s\n' "ok - duplicate managed markers are refused without mutation"

new_scenario "malformed-marker" present present
printf '%s\n' \
    "before malformed marker" \
    "# >>> dotfiles Codespaces zsh bridge >>" >"$SCENARIO_HOME/.bashrc"
assert_refused_without_mutation "malformed Codespaces managed-block marker"
printf '%s\n' "ok - malformed managed markers are refused without mutation"

new_scenario "missing-zsh" missing present
printf '%s\n' "Codespaces bashrc before package install" >"$SCENARIO_HOME/.bashrc"
run_installer true >/dev/null
[[ -x "$SCENARIO_BIN/zsh" ]] ||
    fail "mock apt-get did not install zsh"
assert_line "$APT_LOG" "update -y"
assert_line "$APT_LOG" "install -y zsh"
assert_line "$SUDO_LOG" "apt-get update -y"
assert_line "$SUDO_LOG" "apt-get install -y zsh"
assert_line \
    "$CHSH_LOG" \
    "$MOCK_USER --shell $SCENARIO_BIN/zsh"
assert_marker_count "$SCENARIO_HOME/.bashrc" "$BEGIN_MARKER" 1
printf '%s\n' "ok - missing zsh uses only the supported Codespaces apt path"

new_scenario "unsupported-package-manager" missing missing
printf '%s\n' "preserve unsupported Codespaces bashrc" >"$SCENARIO_HOME/.bashrc"
unsupported_fingerprint="$(file_fingerprint "$SCENARIO_HOME/.bashrc")"
if run_installer true >"$SCENARIO_ROOT/output" 2>&1; then
    fail "Codespaces install succeeded without zsh or a supported package manager"
fi
assert_file_unchanged "$SCENARIO_HOME/.bashrc" "$unsupported_fingerprint"
assert_contains \
    "$SCENARIO_ROOT/output" \
    "Automatic installation is supported only for Linux Codespaces with sudo and apt-get"
assert_empty "$SUDO_LOG"
assert_empty "$CHSH_LOG"
assert_empty "$APT_LOG"
printf '%s\n' "ok - unsupported zsh installation fails clearly without mutation"

new_scenario "unsupported-platform" missing present
printf '%s\n' "preserve non-Linux Codespaces bashrc" >"$SCENARIO_HOME/.bashrc"
unsupported_platform_fingerprint="$(file_fingerprint "$SCENARIO_HOME/.bashrc")"
if run_installer true Darwin >"$SCENARIO_ROOT/output" 2>&1; then
    fail "non-Linux Codespaces install attempted to install zsh"
fi
assert_file_unchanged \
    "$SCENARIO_HOME/.bashrc" \
    "$unsupported_platform_fingerprint"
assert_contains \
    "$SCENARIO_ROOT/output" \
    "Automatic installation is supported only for Linux Codespaces with sudo and apt-get"
assert_empty "$SUDO_LOG"
assert_empty "$CHSH_LOG"
assert_empty "$APT_LOG"
printf '%s\n' "ok - non-Linux Codespaces never invoke apt-get"

new_scenario "missing-getent" present present
printf '%s\n' "Codespaces bashrc without getent" >"$SCENARIO_HOME/.bashrc"
rm "$SCENARIO_BIN/getent"
if run_installer true >"$SCENARIO_ROOT/output" 2>&1; then
    fail "installer guessed the login shell when getent and passwd data were unavailable"
fi
assert_contains "$SCENARIO_ROOT/output" "getent is unavailable"
assert_contains "$SCENARIO_ROOT/output" "login shell was not changed"
assert_empty "$SUDO_LOG"
assert_empty "$CHSH_LOG"
printf '%s\n' "ok - missing getent falls back safely and surfaces lookup failure"

new_scenario "chsh-failure" present present
printf '%s\n' "Codespaces bashrc before chsh failure" >"$SCENARIO_HOME/.bashrc"
if MOCK_CHSH_FAIL=1 run_installer true >"$SCENARIO_ROOT/output" 2>&1; then
    fail "installer hid a chsh failure"
fi
assert_contains "$SCENARIO_ROOT/output" "Failed to change the Codespaces login shell"
assert_line \
    "$CHSH_LOG" \
    "$MOCK_USER --shell $SCENARIO_BIN/zsh"
[[ "$(<"$LOGIN_SHELL_FILE")" == "/bin/bash" ]] ||
    fail "failed chsh unexpectedly changed the mock login shell"
printf '%s\n' "ok - chsh failures are surfaced without a success-shaped result"

new_scenario "bridge-runtime" present present
printf '%s\n' "true # preserve existing interactive setup" >"$SCENARIO_HOME/.bashrc"
printf '%s' "$SCENARIO_BIN/zsh" >"$LOGIN_SHELL_FILE"
run_installer true >/dev/null

pty_runner="$TEST_ROOT/run-interactive-bash"
cat >"$pty_runner" <<'PTY_RUNNER'
#!/usr/bin/env bash

set -Eeuo pipefail

exec bash --noprofile --rcfile "$HOME/.bashrc" -i -c \
    'printf "%s\n" "bash-command-ran" >>"$MOCK_BASH_COMMAND_LOG"'
PTY_RUNNER
chmod +x "$pty_runner"

bash_command_log="$SCENARIO_ROOT/bash-command.log"
: >"$bash_command_log"
: >"$ZSH_LOG"
run_interactive_pty "$pty_runner" false "$bash_command_log"
assert_line "$ZSH_LOG" "-l"
assert_empty "$bash_command_log"

: >"$ZSH_LOG"
: >"$bash_command_log"
run_interactive_pty "$pty_runner" true "$bash_command_log"
assert_empty "$ZSH_LOG"
assert_line "$bash_command_log" "bash-command-ran"

mv "$SCENARIO_BIN/zsh" "$SCENARIO_BIN/zsh.disabled"
: >"$ZSH_LOG"
: >"$bash_command_log"
run_interactive_pty "$pty_runner" false "$bash_command_log"
assert_empty "$ZSH_LOG"
assert_line "$bash_command_log" "bash-command-ran"
mv "$SCENARIO_BIN/zsh.disabled" "$SCENARIO_BIN/zsh"

: >"$ZSH_LOG"
: >"$bash_command_log"
(
    export HOME="$SCENARIO_HOME"
    export PATH="$SCENARIO_BIN"
    export CODESPACES=true
    export MOCK_ZSH_LOG="$ZSH_LOG"
    export MOCK_BASH_COMMAND_LOG="$bash_command_log"
    bash --noprofile -c \
        '. "$HOME/.bashrc"; printf "%s\n" "noninteractive-ran" >>"$MOCK_BASH_COMMAND_LOG"'
)
assert_empty "$ZSH_LOG"
assert_line "$bash_command_log" "noninteractive-ran"
printf '%s\n' "ok - bridge execs login zsh only for an interactive TTY and honors escape conditions"

printf '%s\n' "All Codespaces shell tests passed."
