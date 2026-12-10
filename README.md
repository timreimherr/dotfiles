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

## Managed files

The installer creates these absolute symlinks:

| Destination | Repository source |
| --- | --- |
| `~/.zprofile` | `shell/zprofile` |
| `~/.zshrc` | `shell/zshrc` |
| `~/.oh-my-zsh/custom/aliases.zsh` | `shell/aliases.zsh` |
| `~/.oh-my-zsh/custom/functions.zsh` | `shell/functions.zsh` |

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
