#!/usr/bin/env bash

set -Eeuo pipefail

readonly REPO_ROOT="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.." >/dev/null 2>&1 && pwd)"
readonly INSTALLER="$REPO_ROOT/install.sh"
readonly COPILOT_AGENT_SOURCE="$REPO_ROOT/copilot/agents/pr-review.md"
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

assert_regular_file_unchanged() {
    local path="$1"
    local expected_fingerprint="$2"

    [[ ! -L "$path" ]] || fail "expected unmanaged regular file '$path'"
    assert_file_unchanged "$path" "$expected_fingerprint"
}

assert_link() {
    local target="$1"
    local source="$2"

    [[ -L "$target" ]] || fail "expected symlink '$target'"
    [[ "$(readlink "$target")" == "$source" ]] ||
        fail "'$target' does not link to '$source'"
}

assert_real_directory() {
    local path="$1"

    [[ -d "$path" ]] || fail "expected directory '$path'"
    [[ ! -L "$path" ]] || fail "expected real directory, not symlink '$path'"
}

directory_mode() {
    local path="$1"

    if stat -f '%Lp' "$path" >/dev/null 2>&1; then
        stat -f '%Lp' "$path"
    elif stat -c '%a' "$path" >/dev/null 2>&1; then
        stat -c '%a' "$path"
    else
        return 1
    fi
}

assert_directory_mode() {
    local path="$1"
    local expected="$2"
    local actual

    actual="$(directory_mode "$path")" ||
        fail "could not read permissions for '$path'"
    [[ "$actual" == "$expected" ]] ||
        fail "expected mode $expected for '$path', got $actual"
}

assert_git_ignored() {
    local path="$1"

    git -C "$REPO_ROOT" check-ignore --quiet --no-index -- "$path" ||
        fail "expected '$path' to remain ignored"
}

assert_git_not_ignored() {
    local path="$1"

    if git -C "$REPO_ROOT" check-ignore --quiet --no-index -- "$path"; then
        fail "expected '$path' to be allowlisted"
    fi
}

run_installer() {
    local test_home="$1"
    local git_log="$2"

    (
        cd "$OUTSIDE_REPO"
        HOME="$test_home" \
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

assert_git_not_ignored "copilot/agents/pr-review.md"
for ignored_path in \
    "copilot/config.json" \
    "copilot/copilot.db" \
    "copilot/copilot.db-wal" \
    "copilot/logs/copilot.log" \
    "copilot/session-state/session.db" \
    "copilot/chats/chat.json" \
    "copilot/repos/repository.json" \
    "copilot/cache/item" \
    "copilot/agents/not-allowlisted.md"; do
    assert_git_ignored "$ignored_path"
done
printf '%s\n' "ok - public Copilot paths are explicitly allowlisted"

[[ "$(sed -n '1p' "$COPILOT_AGENT_SOURCE")" == "---" ]] ||
    fail "personal agent is missing opening frontmatter"
[[ "$(sed -n '2p' "$COPILOT_AGENT_SOURCE")" == "name: pr-review" ]] ||
    fail "personal agent invocation name changed"
grep -Eq '^description: [^[:space:]].+' "$COPILOT_AGENT_SOURCE" ||
    fail "personal agent is missing its description"
[[ "$(sed -n '4p' "$COPILOT_AGENT_SOURCE")" == "---" ]] ||
    fail "personal agent is missing closing frontmatter"
[[ "$(wc -c <"$COPILOT_AGENT_SOURCE" | tr -d ' ')" -lt 30000 ]] ||
    fail "personal agent exceeds the documented size limit"
printf '%s\n' "ok - personal agent frontmatter and size are valid"

success_home="$TEST_ROOT/home with spaces"
success_git_log="$TEST_ROOT/success-git.log"
mkdir -p \
    "$success_home/.copilot/agents" \
    "$success_home/.copilot/logs" \
    "$success_home/.copilot/session-state" \
    "$success_home/.copilot/chats" \
    "$success_home/.copilot/repos"
chmod 700 "$success_home/.copilot" "$success_home/.copilot/agents"
printf '%s\n' "keep this file" >"$success_home/unrelated.txt"
printf '%s\n' "keep git config" >"$success_home/gitconfig"
printf '%s\n' "keep unrelated agent" >"$success_home/.copilot/agents/local-only.md"
printf '%s\n' '{"local":"config"}' >"$success_home/.copilot/config.json"
printf '%s\n' "keep local log" >"$success_home/.copilot/logs/copilot.log"
printf '%s\n' "keep session data" >"$success_home/.copilot/session-state/session.db"
printf '%s\n' "keep chat data" >"$success_home/.copilot/chats/chat.json"
printf '%s\n' "keep repository data" >"$success_home/.copilot/repos/repository.json"
unrelated_fingerprint="$(file_fingerprint "$success_home/unrelated.txt")"
git_config_fingerprint="$(file_fingerprint "$success_home/gitconfig")"
unrelated_agent_fingerprint="$(
    file_fingerprint "$success_home/.copilot/agents/local-only.md"
)"
copilot_config_fingerprint="$(
    file_fingerprint "$success_home/.copilot/config.json"
)"
copilot_log_fingerprint="$(
    file_fingerprint "$success_home/.copilot/logs/copilot.log"
)"
copilot_session_fingerprint="$(
    file_fingerprint "$success_home/.copilot/session-state/session.db"
)"
copilot_chat_fingerprint="$(
    file_fingerprint "$success_home/.copilot/chats/chat.json"
)"
copilot_repository_fingerprint="$(
    file_fingerprint "$success_home/.copilot/repos/repository.json"
)"

run_installer "$success_home" "$success_git_log" >/dev/null
assert_link "$success_home/.zshrc" "$REPO_ROOT/shell/zshrc"
assert_link \
    "$success_home/.oh-my-zsh/custom/aliases.zsh" \
    "$REPO_ROOT/shell/aliases.zsh"
assert_link \
    "$success_home/.oh-my-zsh/custom/functions.zsh" \
    "$REPO_ROOT/shell/functions.zsh"
assert_link \
    "$success_home/.copilot/agents/pr-review.md" \
    "$COPILOT_AGENT_SOURCE"
assert_real_directory "$success_home/.copilot"
assert_real_directory "$success_home/.copilot/agents"
assert_file_content "$success_home/unrelated.txt" "keep this file"
assert_file_content "$success_home/gitconfig" "keep git config"
assert_file_unchanged "$success_home/unrelated.txt" "$unrelated_fingerprint"
assert_file_unchanged "$success_home/gitconfig" "$git_config_fingerprint"
assert_regular_file_unchanged \
    "$success_home/.copilot/agents/local-only.md" \
    "$unrelated_agent_fingerprint"
assert_regular_file_unchanged \
    "$success_home/.copilot/config.json" \
    "$copilot_config_fingerprint"
assert_regular_file_unchanged \
    "$success_home/.copilot/logs/copilot.log" \
    "$copilot_log_fingerprint"
assert_regular_file_unchanged \
    "$success_home/.copilot/session-state/session.db" \
    "$copilot_session_fingerprint"
assert_regular_file_unchanged \
    "$success_home/.copilot/chats/chat.json" \
    "$copilot_chat_fingerprint"
assert_regular_file_unchanged \
    "$success_home/.copilot/repos/repository.json" \
    "$copilot_repository_fingerprint"

first_git_call_count="$(wc -l <"$success_git_log" | tr -d ' ')"
run_installer "$success_home" "$success_git_log" >/dev/null
second_git_call_count="$(wc -l <"$success_git_log" | tr -d ' ')"
[[ "$first_git_call_count" == "$second_git_call_count" ]] ||
    fail "idempotent rerun invoked dependency setup"
assert_link \
    "$success_home/.copilot/agents/pr-review.md" \
    "$COPILOT_AGENT_SOURCE"
assert_regular_file_unchanged \
    "$success_home/.copilot/agents/local-only.md" \
    "$unrelated_agent_fingerprint"
assert_regular_file_unchanged \
    "$success_home/.copilot/config.json" \
    "$copilot_config_fingerprint"
printf '%s\n' "ok - per-file agent link preserves local state and is idempotent"

permissions_home="$TEST_ROOT/private-directory-home"
permissions_git_log="$TEST_ROOT/private-directory-git.log"
mkdir -p "$permissions_home"

run_installer "$permissions_home" "$permissions_git_log" >/dev/null
assert_real_directory "$permissions_home/.copilot"
assert_real_directory "$permissions_home/.copilot/agents"
assert_directory_mode "$permissions_home/.copilot" "700"
assert_directory_mode "$permissions_home/.copilot/agents" "700"
assert_link \
    "$permissions_home/.copilot/agents/pr-review.md" \
    "$COPILOT_AGENT_SOURCE"
printf '%s\n' "ok - missing Copilot directories are created private"

agent_collision_home="$TEST_ROOT/agent-collision-home"
agent_collision_log="$TEST_ROOT/agent-collision-git.log"
agent_collision_output="$TEST_ROOT/agent-collision-output"
agent_collision_target="$agent_collision_home/.copilot/agents/pr-review.md"
agent_collision_unrelated="$agent_collision_home/.copilot/agents/local-only.md"
mkdir -p "$agent_collision_home/.copilot/agents"
printf '%s\n' "different local review workflow" >"$agent_collision_target"
printf '%s\n' "unrelated local workflow" >"$agent_collision_unrelated"
agent_collision_fingerprint="$(file_fingerprint "$agent_collision_target")"
agent_collision_unrelated_fingerprint="$(
    file_fingerprint "$agent_collision_unrelated"
)"

if run_installer \
    "$agent_collision_home" \
    "$agent_collision_log" \
    >"$agent_collision_output" 2>&1; then
    fail "installer accepted a differing personal-agent collision"
fi
assert_file_unchanged \
    "$agent_collision_target" \
    "$agent_collision_fingerprint"
assert_file_unchanged \
    "$agent_collision_unrelated" \
    "$agent_collision_unrelated_fingerprint"
[[ ! -L "$agent_collision_target" ]] ||
    fail "differing personal agent became a symlink"
[[ ! -e "$agent_collision_home/.oh-my-zsh" ]] ||
    fail "dependency setup ran after a personal-agent collision"
grep -Fq "Refusing to replace" "$agent_collision_output" ||
    fail "personal-agent collision error was not actionable"
printf '%s\n' "ok - differing personal-agent collision is unchanged"

legacy_home="$TEST_ROOT/legacy-identical-home"
legacy_git_log="$TEST_ROOT/legacy-identical-git.log"
legacy_output="$TEST_ROOT/legacy-identical-output"
legacy_target="$legacy_home/.copilot/agents/pr-review.md"
legacy_backup="$legacy_target.unmanaged"
mkdir -p "$legacy_home/.copilot/agents"
cp "$COPILOT_AGENT_SOURCE" "$legacy_target"
legacy_fingerprint="$(file_fingerprint "$legacy_target")"

if run_installer \
    "$legacy_home" \
    "$legacy_git_log" \
    >"$legacy_output" 2>&1; then
    fail "installer automatically replaced an identical legacy agent"
fi
assert_file_unchanged "$legacy_target" "$legacy_fingerprint"
[[ ! -L "$legacy_target" ]] ||
    fail "identical legacy agent was replaced without explicit migration"
[[ ! -e "$legacy_home/.oh-my-zsh" ]] ||
    fail "dependency setup ran after an identical legacy-agent collision"

ln "$legacy_target" "$legacy_backup"
rm "$legacy_target"
run_installer "$legacy_home" "$legacy_git_log" >/dev/null
assert_link "$legacy_target" "$COPILOT_AGENT_SOURCE"
assert_file_unchanged "$legacy_backup" "$legacy_fingerprint"
cmp -s "$legacy_backup" "$legacy_target" ||
    fail "manual legacy migration changed agent content"
rm "$legacy_backup"
printf '%s\n' "ok - identical legacy agent requires explicit safe migration"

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
