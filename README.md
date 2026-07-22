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
| `~/.zshrc` | `shell/zshrc` |
| `~/.oh-my-zsh/custom/aliases.zsh` | `shell/aliases.zsh` |
| `~/.oh-my-zsh/custom/functions.zsh` | `shell/functions.zsh` |
| `~/.copilot/agents/pr-review.md` | `copilot/agents/pr-review.md` |

Oh My Zsh, `zsh-autosuggestions`, and `zsh-syntax-highlighting` are installed at
fixed revisions only when their destinations are absent. Existing valid
checkouts are retained and are never deleted or updated by the installer.

## Personal Copilot agent

`copilot/agents/pr-review.md` versions the author's known-working personal
review-remediation agent after review for public-repository safety. Installing
it under `~/.copilot/agents` makes it available across repositories. This is
different from a repository-scoped agent under `.github/agents`, and the
installer does not create or modify repository-scoped agents.

The filename `pr-review.md` is intentional. The current
[custom-agent configuration reference](https://docs.github.com/en/copilot/reference/custom-agents-configuration)
supports both `.md` and `.agent.md`, and the existing `.md` file is already
known to be discovered by Copilot CLI. Its `name: pr-review` frontmatter keeps
the invocation stable:

```sh
copilot --agent pr-review
```

The installer allowlists this file by name. It creates `~/.copilot` and
`~/.copilot/agents` as private `0700` directories only when they are missing,
then creates the per-file symlink. Existing directories and their permissions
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

If a dependency download is interrupted, the installer preserves all existing
trees and reports that the newly created destination may be incomplete.
Inspect that destination before removing it manually, then rerun. The installer
never performs recursive deletion.

### Adopt an existing `pr-review.md`

The installer deliberately does not replace even a byte-identical legacy agent
file. To adopt a known-identical file explicitly while retaining a recoverable
copy until installation succeeds, run the following after cloning this
repository to `~/.dotfiles`:

```sh
installed_agent="$HOME/.copilot/agents/pr-review.md"
repository_agent="$HOME/.dotfiles/copilot/agents/pr-review.md"

cmp "$installed_agent" "$repository_agent"
test ! -e "$installed_agent.unmanaged" && test ! -L "$installed_agent.unmanaged"
ln "$installed_agent" "$installed_agent.unmanaged"
rm "$installed_agent"
"$HOME/.dotfiles/install.sh"
test -L "$installed_agent"
cmp "$installed_agent.unmanaged" "$installed_agent"
rm "$installed_agent.unmanaged"
```

Stop if the first `cmp` reports a difference and reconcile the content
manually. The hard link ending in `.unmanaged` is created only by these explicit
steps and is not an agent filename. If installation fails before the managed
link is in place, restore the original with
`mv "$installed_agent.unmanaged" "$installed_agent"` before retrying.

## Restore on a replacement machine

After installing GitHub Copilot CLI, clone this repository to `~/.dotfiles` and
run `~/.dotfiles/install.sh`. Resolve any reported collision rather than
overwriting it. The allowlisted symlink restores the versioned `pr-review`
agent while leaving all other local Copilot state alone.
