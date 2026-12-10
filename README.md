# Dotfiles

This public repository contains a personal zsh configuration and a conservative
installer for macOS and Linux. It never replaces managed symlink destinations
or dependency trees; Codespaces support updates only a validated marked block
inside the existing `~/.bashrc`.

## Requirements

- Bash and Git must already be installed.
- zsh must already be installed outside GitHub Codespaces.
- Network access is needed only when Oh My Zsh or a required plugin is absent.
- `HOME` must point to an existing absolute path.

Outside GitHub Codespaces, the installer does not use a system package manager,
change the login shell, or modify global Git configuration. Git identity,
editor, and pull policy remain outside this installer.

## Install

HTTPS cloning works without preconfigured SSH keys:

```sh
git clone https://github.com/timreimherr/dotfiles.git "$HOME/.dotfiles"
"$HOME/.dotfiles/install.sh"
```

`install.sh` resolves the repository from its own location, so it can be run
from any current directory.

## Optional Homebrew packages

The `Brewfile` lists command-line tools and apps for a new Mac. It contains
only public formulae and casks; work-specific taps and tools stay out of this
public repository. Apps that require separate licensing or are managed by an
organization are also omitted.

Install [Homebrew](https://brew.sh/) separately, then opt in explicitly:

```sh
brew bundle check --file="$HOME/.dotfiles/Brewfile"
brew bundle install --file="$HOME/.dotfiles/Brewfile"
```

`check` reports missing packages without installing them. `install` may install
or upgrade the listed packages. `install.sh` never runs either command and never
installs Homebrew or packages.

`kubectl` is provided by Docker Desktop. Git and GitHub CLI are also bundled
with the GitHub Copilot app; the Homebrew versions are for terminal use.

## Optional language toolchains

Go is installed by the `Brewfile`. `go-tools.txt` lists public Go tools to
install after Go is on `PATH`:

```sh
grep -v '^#' "$HOME/.dotfiles/go-tools.txt" | xargs -n 1 go install
```

Tools are installed into `$(go env GOPATH)/bin`, which login shells add to
`PATH` when it exists. `sqlc` comes from the `Brewfile`, and private tools are
installed separately.

Ruby versions are managed with `rbenv`, also installed by the `Brewfile`.
Install the versions your projects need, for example:

```sh
rbenv install 3.3.10
rbenv install 3.4.9
```

## Managed files

The installer creates these absolute symlinks:

| Destination | Repository source |
| --- | --- |
| `~/.zprofile` | `shell/zprofile` |
| `~/.zshrc` | `shell/zshrc` |
| `~/.oh-my-zsh/custom/aliases.zsh` | `shell/aliases.zsh` |
| `~/.oh-my-zsh/custom/functions.zsh` | `shell/functions.zsh` |
| `~/.copilot/agents/blocker-review.md` | `copilot/agents/blocker-review.md` |
| `~/.copilot/agents/pr-review.md` | `copilot/agents/pr-review.md` |

In GitHub Codespaces only, the installer also maintains a marked block inside
the image-provided `~/.bashrc`. It does not overwrite the file wholesale or
source it, and it preserves all bytes outside the block plus the file mode.

Oh My Zsh, `zsh-autosuggestions`, and `zsh-syntax-highlighting` are installed at
fixed revisions only when their destinations are absent. Existing valid
checkouts are retained and are never deleted or updated by the installer.

## Shell behavior

Login shells initialize Homebrew only when `/opt/homebrew/bin/brew` or
`/usr/local/bin/brew` is executable, and initialize `rbenv` only when it is on
`PATH`. Systems without those tools, including typical Linux and Codespaces
environments, perform no related startup work.

The zsh configuration keeps `PATH` entries unique across repeated sourcing. It
adds the active Go workspace's `bin` directory only when `go env GOPATH`
succeeds and that directory exists. The `noti` function captures the preceding
command status before performing any checks and uses macOS `say`, when
available, to announce `OK` or `error`. Its precmd hook is registered
idempotently without replacing or blocking unrelated hooks.

The obsolete `github` and `test` aliases were removed because they assumed the
old `$HOME/go/src/github.com` checkout layout. `test` therefore remains the zsh
builtin; `ll` remains available.

The `work` alias changes to `$HOME/Workspace`. Login shells also add
`$HOME/.docker/bin` to `PATH` when that directory exists.

## Personal Copilot agents

`copilot/agents/blocker-review.md` and `copilot/agents/pr-review.md` version the
author's known-working personal PR triage and review-remediation agents after
review for public-repository safety. Installing them under `~/.copilot/agents`
makes them available across repositories. This is different from
repository-scoped agents under `.github/agents`, and the installer does not
create or modify repository-scoped agents.

The `.md` filenames are intentional. The current
[custom-agent configuration reference](https://docs.github.com/en/copilot/reference/custom-agents-configuration)
supports both `.md` and `.agent.md`, and the existing `.md` files are already
known to be discovered by Copilot CLI. Their frontmatter keeps both invocation
names stable:

```sh
copilot --agent blocker-review
copilot --agent pr-review
```

The installer allowlists these files by name. It creates `~/.copilot` and
`~/.copilot/agents` as private `0700` directories only when they are missing,
then creates the per-file symlinks. Existing directories and their permissions
are retained. The agents directory itself is never linked, and unrelated
agents, configuration, databases, logs, sessions, caches, and other
machine-local Copilot state are not managed.

## Collisions and reruns

An existing symlink that resolves to the intended repository file is accepted.
Any real file, directory, broken symlink, or symlink to another source causes
the installer to stop before dependency or link changes. Nothing is
automatically overwritten or backed up because an existing managed path could
contain credentials.

Inspect a reported collision, move or remove it manually if appropriate, and
rerun the installer. Successful reruns are idempotent: dependencies are kept
and correct managed links are accepted.

The first Codespaces run appends one managed block. Reruns replace that block
deterministically. Partial, malformed, nested, or duplicate markers stop the
installer without replacing `~/.bashrc`. Updates use a temporary file in
`HOME`, preserve the existing mode, and atomically replace the file only after
a successful rewrite.

If a dependency download is interrupted, the installer preserves all existing
trees and reports that the newly created destination may be incomplete.
Inspect that destination before removing it manually, then rerun. The installer
never performs recursive deletion.

### Adopt existing personal agents

The installer deliberately does not replace even byte-identical legacy agent
files. To adopt known-identical files explicitly while retaining recoverable
copies until installation succeeds, run the following after cloning this
repository to `~/.dotfiles`:

```sh
(
    set -eu
    agent_names="blocker-review.md pr-review.md"
    legacy_agents=""

    for agent_name in $agent_names; do
        installed_agent="$HOME/.copilot/agents/$agent_name"
        repository_agent="$HOME/.dotfiles/copilot/agents/$agent_name"

        if test -L "$installed_agent" || test ! -e "$installed_agent"; then
            continue
        fi

        test -f "$installed_agent"
        cmp "$installed_agent" "$repository_agent"
        test ! -e "$installed_agent.unmanaged"
        test ! -L "$installed_agent.unmanaged"
        legacy_agents="$legacy_agents $agent_name"
    done

    for agent_name in $legacy_agents; do
        installed_agent="$HOME/.copilot/agents/$agent_name"
        ln "$installed_agent" "$installed_agent.unmanaged"
    done

    for agent_name in $legacy_agents; do
        rm "$HOME/.copilot/agents/$agent_name"
    done

    "$HOME/.dotfiles/install.sh"

    for agent_name in $legacy_agents; do
        installed_agent="$HOME/.copilot/agents/$agent_name"
        test -L "$installed_agent"
        cmp "$installed_agent.unmanaged" "$installed_agent"
    done

    for agent_name in $legacy_agents; do
        rm "$HOME/.copilot/agents/$agent_name.unmanaged"
    done
)
```

The recipe migrates whichever allowlisted agents currently exist as real files;
missing agents are installed normally and existing symlinks are left for the
installer to validate. Stop if a `cmp` reports a difference and reconcile the
content manually. The hard links ending in `.unmanaged` are created only by
these explicit steps and are not agent filenames. If installation fails before
the managed links are verified, remove any newly created agent symlinks and
move each `.unmanaged` file back to its original name before retrying.

## Restore on a replacement machine

Restore in this order so each layer has what it depends on:

1. Install Xcode Command Line Tools with `xcode-select --install`, then
   [Homebrew](https://brew.sh/).
2. Clone this repository to `~/.dotfiles` and run `~/.dotfiles/install.sh`.
   Resolve any reported collision rather than overwriting it.
3. Install packages from the `Brewfile`, then the Go tools and Ruby versions
   described above.
4. Start Docker Desktop once so local MCP servers that run in containers can
   start.
5. Install the GitHub Copilot app and sign in. The installer's allowlisted
   symlinks restore the versioned `blocker-review` and `pr-review` agents.

The installer leaves all other Copilot state alone. Restore
`~/.copilot/mcp-config.json` and `~/.copilot/settings.json` from a private
backup or recreate them; they are machine-local and may contain credentials or
absolute paths, so they are never committed here. Remove settings that point to
paths absent on the new machine, such as a `statusLine` command in a temporary
worktree.

## GitHub Codespaces shell behavior

The Codespaces path runs only when `CODESPACES=true`; it does not rely on a
particular username or home-directory path. GitHub's
[shell documentation](https://docs.github.com/en/codespaces/customizing-your-codespace/changing-the-shell-in-a-codespace)
states that default dev container images include Bash, zsh, and fish, while the
VS Code web client and SSH initially use Bash.

The installer applies three personal, Codespaces-only layers:

1. It finds zsh with `command -v zsh`. If a custom Codespaces image lacks zsh,
   automatic installation is limited to Linux environments that provide
   `sudo` and `apt-get`; other environments fail with an actionable error.
2. It reads the current account shell with `getent` when available, safely
   falls back to `/etc/passwd`, and runs GitHub's documented `sudo chsh`
   pattern only when the account is not already configured for the detected
   zsh. New SSH and login sessions then start zsh.
3. The VS Code web client's initial terminal is special: GitHub documents that
   it always starts Bash regardless of the default terminal profile. A managed
   block in the existing `~/.bashrc` handles that terminal by using
   `exec zsh -l`, but only for an interactive TTY when zsh is available.
   Noninteractive Bash tasks are not redirected, and no nested shell is left
   behind.

Set `DOTFILES_STAY_BASH=1` before starting Bash to bypass the bridge, for
example:

```sh
DOTFILES_STAY_BASH=1 bash -l
```

Later terminals opened in the VS Code web client are controlled by the
user-scoped setting:

```json
"terminal.integrated.defaultProfile.linux": "zsh"
```

Use [Settings Sync](https://docs.github.com/en/codespaces/setting-your-user-preferences/personalizing-github-codespaces-for-your-account#settings-sync)
to carry that preference into Codespaces. This dotfiles repository cannot set
VS Code user settings. If later terminals still open another shell, inspect
remote, workspace, and dev container settings that may take precedence over
the synced user setting; project-level dev container configuration is
intentionally out of scope here.

After a fresh codespace is created or rebuilt, wait for dotfiles setup to
finish before opening an SSH session. Rerun `install.sh` if setup was
interrupted. For SSH troubleshooting, GitHub recommends
`readlink /proc/$$/exe` to verify the running shell.

## Tests

The smoke tests use temporary home directories and command mocks; they never
run `sudo`, `chsh`, package installation, or dependency downloads on the host:

```sh
/bin/bash tests/install_smoke_test.sh
/bin/bash tests/codespaces_shell_test.sh
```
