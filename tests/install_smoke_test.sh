#!/usr/bin/env bash

set -Eeuo pipefail

readonly REPO_ROOT="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.." >/dev/null 2>&1 && pwd)"
readonly INSTALLER="$REPO_ROOT/install.sh"
readonly TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-install-test.XXXXXX")"
readonly MOCK_BIN="$TEST_ROOT/mock-bin"
readonly OUTSIDE_REPO="$TEST_ROOT/outside-repo"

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

assert_file_content() {
    local path="$1"
    local expected="$2"

    [[ -f "$path" ]] || fail "expected file '$path'"
    [[ "$(<"$path")" == "$expected" ]] ||
        fail "content changed for '$path'"
}

file_fingerprint() {
    local path="$1"

    [[ -f "$path" ]] || fail "expected file '$path'"
    cksum <"$path"
}

assert_file_unchanged() {
    local path="$1"
    local expected_fingerprint="$2"

    [[ "$(file_fingerprint "$path")" == "$expected_fingerprint" ]] ||
        fail "bytes changed for '$path'"
}

assert_link() {
    local target="$1"
    local source="$2"

    [[ -L "$target" ]] || fail "expected symlink '$target'"
    [[ "$(readlink "$target")" == "$source" ]] ||
        fail "'$target' does not link to '$source'"
}

run_installer() {
    local test_home="$1"
    local git_log="$2"

    (
        cd "$OUTSIDE_REPO"
        HOME="$test_home" \
            CODESPACES=false \
            GIT_CONFIG_GLOBAL="$test_home/gitconfig" \
            MOCK_GIT_LOG="$git_log" \
            PATH="$MOCK_BIN:/usr/bin:/bin" \
            "$INSTALLER"
    )
}

mkdir -p "$MOCK_BIN" "$OUTSIDE_REPO"

cat >"$MOCK_BIN/git" <<'MOCK_GIT'
#!/usr/bin/env bash

set -Eeuo pipefail

printf '%s\n' "$*" >>"${MOCK_GIT_LOG:?}"

if [[ "${1:-}" != "-C" ]]; then
    printf 'unexpected mock git invocation: %s\n' "$*" >&2
    exit 90
fi

destination="${2:?}"
shift 2
operation="${1:-}"

case "$operation" in
    init)
        mkdir -p "$destination/.git"
        ;;
    remote)
        repository=""
        for argument in "$@"; do
            repository="$argument"
        done
        printf '%s\n' "$repository" >"$destination/.git/mock-repository"
        ;;
    fetch)
        if [[ "$destination" == "${MOCK_GIT_FAIL_DESTINATION:-}" ]]; then
            exit 42
        fi

        revision=""
        for argument in "$@"; do
            revision="$argument"
        done

        repository="$(<"$destination/.git/mock-repository")"
        case "$repository:$revision" in
            https://github.com/ohmyzsh/ohmyzsh.git:e1d1f0dcd53d87096e5bfa48cb1c30d37cb7e5bf | \
                https://github.com/zsh-users/zsh-autosuggestions.git:85919cd1ffa7d2d5412f6d3fe437ebdbeeec4fc5 | \
                https://github.com/zsh-users/zsh-syntax-highlighting.git:1d85c692615a25fe2293bdd44b34c217d5d2bf04)
                ;;
            *)
                printf 'unexpected dependency revision: %s at %s\n' \
                    "$revision" \
                    "$repository" >&2
                exit 93
                ;;
        esac
        printf '%s\n' "$revision" >"$destination/.git/mock-revision"
        ;;
    checkout)
        [[ "$*" == "checkout --quiet -B master FETCH_HEAD" ]] || {
            printf 'dependency checkout did not create master: %s\n' "$*" >&2
            exit 94
        }
        case "$(basename -- "$destination")" in
            .oh-my-zsh)
                mkdir -p "$destination/custom/plugins"
                : >"$destination/oh-my-zsh.sh"
                ;;
            zsh-autosuggestions)
                : >"$destination/zsh-autosuggestions.plugin.zsh"
                : >"$destination/zsh-autosuggestions.zsh"
                ;;
            zsh-syntax-highlighting)
                : >"$destination/zsh-syntax-highlighting.plugin.zsh"
                : >"$destination/zsh-syntax-highlighting.zsh"
                ;;
            *)
                printf 'unexpected checkout destination: %s\n' "$destination" >&2
                exit 91
                ;;
        esac
        ;;
    rev-parse)
        command cat "$destination/.git/mock-revision"
        ;;
    *)
        printf 'unexpected mock git operation: %s\n' "$operation" >&2
        exit 92
        ;;
esac
MOCK_GIT
chmod +x "$MOCK_BIN/git"

cat >"$MOCK_BIN/zsh" <<'MOCK_ZSH'
#!/usr/bin/env bash
exit 0
MOCK_ZSH
chmod +x "$MOCK_BIN/zsh"

success_home="$TEST_ROOT/home with spaces"
success_git_log="$TEST_ROOT/success-git.log"
mkdir -p "$success_home"
printf '%s\n' "keep this file" >"$success_home/unrelated.txt"
printf '%s\n' "keep git config" >"$success_home/gitconfig"
unrelated_fingerprint="$(file_fingerprint "$success_home/unrelated.txt")"
git_config_fingerprint="$(file_fingerprint "$success_home/gitconfig")"

run_installer "$success_home" "$success_git_log" >/dev/null
assert_link "$success_home/.zprofile" "$REPO_ROOT/shell/zprofile"
assert_link "$success_home/.zshrc" "$REPO_ROOT/shell/zshrc"
assert_link \
    "$success_home/.oh-my-zsh/custom/aliases.zsh" \
    "$REPO_ROOT/shell/aliases.zsh"
assert_link \
    "$success_home/.oh-my-zsh/custom/functions.zsh" \
    "$REPO_ROOT/shell/functions.zsh"
assert_file_content "$success_home/unrelated.txt" "keep this file"
assert_file_content "$success_home/gitconfig" "keep git config"
assert_file_unchanged "$success_home/unrelated.txt" "$unrelated_fingerprint"
assert_file_unchanged "$success_home/gitconfig" "$git_config_fingerprint"

first_git_call_count="$(wc -l <"$success_git_log" | tr -d ' ')"
run_installer "$success_home" "$success_git_log" >/dev/null
second_git_call_count="$(wc -l <"$success_git_log" | tr -d ' ')"
[[ "$first_git_call_count" == "$second_git_call_count" ]] ||
    fail "idempotent rerun invoked dependency setup"
printf '%s\n' "ok - outside-repo install, links, preservation, and idempotency"

file_collision_home="$TEST_ROOT/file-collision-home"
file_collision_log="$TEST_ROOT/file-collision-git.log"
file_collision_output="$TEST_ROOT/file-collision-output"
mkdir -p "$file_collision_home"
printf '%s\n' "local zsh configuration" >"$file_collision_home/.zshrc"
file_collision_fingerprint="$(file_fingerprint "$file_collision_home/.zshrc")"

if run_installer \
    "$file_collision_home" \
    "$file_collision_log" \
    >"$file_collision_output" 2>&1; then
    fail "installer accepted a real-file collision"
fi
assert_file_content \
    "$file_collision_home/.zshrc" \
    "local zsh configuration"
assert_file_unchanged \
    "$file_collision_home/.zshrc" \
    "$file_collision_fingerprint"
[[ ! -e "$file_collision_home/.oh-my-zsh" ]] ||
    fail "dependency setup ran after a managed-file collision"
grep -Fq "Refusing to replace" "$file_collision_output" ||
    fail "collision error was not actionable"
printf '%s\n' "ok - real-file collision is unchanged"

zprofile_collision_home="$TEST_ROOT/zprofile-collision-home"
zprofile_collision_log="$TEST_ROOT/zprofile-collision-git.log"
zprofile_collision_output="$TEST_ROOT/zprofile-collision-output"
mkdir -p "$zprofile_collision_home"
printf '%s\n' "local login configuration" >"$zprofile_collision_home/.zprofile"
zprofile_collision_fingerprint="$(
    file_fingerprint "$zprofile_collision_home/.zprofile"
)"

if run_installer \
    "$zprofile_collision_home" \
    "$zprofile_collision_log" \
    >"$zprofile_collision_output" 2>&1; then
    fail "installer accepted a real-file .zprofile collision"
fi
assert_file_content \
    "$zprofile_collision_home/.zprofile" \
    "local login configuration"
assert_file_unchanged \
    "$zprofile_collision_home/.zprofile" \
    "$zprofile_collision_fingerprint"
[[ ! -e "$zprofile_collision_home/.oh-my-zsh" ]] ||
    fail "dependency setup ran after a .zprofile collision"
grep -Fq "Refusing to replace" "$zprofile_collision_output" ||
    fail ".zprofile collision error was not actionable"
printf '%s\n' "ok - .zprofile collision is unchanged"

symlink_collision_home="$TEST_ROOT/symlink-collision-home"
symlink_collision_log="$TEST_ROOT/symlink-collision-git.log"
symlink_collision_output="$TEST_ROOT/symlink-collision-output"
mkdir -p "$symlink_collision_home"
printf '%s\n' "other configuration" >"$symlink_collision_home/other-zshrc"
ln -s "$symlink_collision_home/other-zshrc" "$symlink_collision_home/.zshrc"
symlink_target_fingerprint="$(
    file_fingerprint "$symlink_collision_home/other-zshrc"
)"

if run_installer \
    "$symlink_collision_home" \
    "$symlink_collision_log" \
    >"$symlink_collision_output" 2>&1; then
    fail "installer accepted an incorrect symlink collision"
fi
assert_link \
    "$symlink_collision_home/.zshrc" \
    "$symlink_collision_home/other-zshrc"
assert_file_content \
    "$symlink_collision_home/other-zshrc" \
    "other configuration"
assert_file_unchanged \
    "$symlink_collision_home/other-zshrc" \
    "$symlink_target_fingerprint"
printf '%s\n' "ok - incorrect symlink is unchanged"

dependency_home="$TEST_ROOT/dependency-failure-home"
dependency_git_log="$TEST_ROOT/dependency-failure-git.log"
dependency_output="$TEST_ROOT/dependency-failure-output"
autosuggestions_dir="$dependency_home/.oh-my-zsh/custom/plugins/zsh-autosuggestions"
syntax_highlighting_dir="$dependency_home/.oh-my-zsh/custom/plugins/zsh-syntax-highlighting"
mkdir -p "$autosuggestions_dir"
: >"$dependency_home/.oh-my-zsh/oh-my-zsh.sh"
: >"$autosuggestions_dir/zsh-autosuggestions.plugin.zsh"
: >"$autosuggestions_dir/zsh-autosuggestions.zsh"
printf '%s\n' "preserve oh-my-zsh" >"$dependency_home/.oh-my-zsh/existing-marker"
printf '%s\n' "preserve plugin" >"$autosuggestions_dir/existing-marker"
oh_my_zsh_fingerprint="$(
    file_fingerprint "$dependency_home/.oh-my-zsh/existing-marker"
)"
plugin_fingerprint="$(file_fingerprint "$autosuggestions_dir/existing-marker")"

if MOCK_GIT_FAIL_DESTINATION="$syntax_highlighting_dir" \
    run_installer \
        "$dependency_home" \
        "$dependency_git_log" \
        >"$dependency_output" 2>&1; then
    fail "installer succeeded after a mocked dependency failure"
fi
assert_file_content \
    "$dependency_home/.oh-my-zsh/existing-marker" \
    "preserve oh-my-zsh"
assert_file_content \
    "$autosuggestions_dir/existing-marker" \
    "preserve plugin"
assert_file_unchanged \
    "$dependency_home/.oh-my-zsh/existing-marker" \
    "$oh_my_zsh_fingerprint"
assert_file_unchanged \
    "$autosuggestions_dir/existing-marker" \
    "$plugin_fingerprint"
grep -Fq "No existing checkout was removed" "$dependency_output" ||
    fail "dependency failure did not explain preservation behavior"
printf '%s\n' "ok - dependency failure preserves existing trees"

printf '%s\n' "All installer smoke tests passed."
