# Dotfiles

This public repository contains a personal zsh configuration and a conservative
installer for macOS and Linux. The installer never replaces an existing file,
directory, or unexpected symlink.

## Requirements

- Bash, Git, and zsh must already be installed.
- Network access is needed only when Oh My Zsh or a required plugin is absent.
- `HOME` must point to an existing absolute path.

The installer does not use a system package manager, change the login shell, or
modify global Git configuration. Git identity, editor, and pull policy are
intentionally outside this installer foundation.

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

If a dependency download is interrupted, the installer preserves all existing
trees and reports that the newly created destination may be incomplete.
Inspect that destination before removing it manually, then rerun. The installer
never performs recursive deletion.

Codespaces and Copilot-specific integration are intentionally deferred to
follow-up changes; this foundation documents only behavior implemented here.
