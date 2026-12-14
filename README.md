# Dotfiles

Shell and Git configuration for macOS (zsh) and Windows (PowerShell), and agent configuration for Claude Code, Codex and the Cursor CLI on macOS.

## Overview

This repository contains plain configuration files for macOS and Windows. On macOS, `install.sh` symlinks the applicable files into the home directory. The Windows setup copies its configuration files instead. The zsh configuration starts without the optional tools and enables their integrations when available. Untracked local override files hold machine-specific settings such as secrets and host-specific paths.

## Requirements

- **macOS:** zsh (default shell), [Homebrew](https://brew.sh) at `/opt/homebrew`, Git.
- **Windows:** PowerShell 7.2 or later, [Starship](https://starship.rs), Git.

Optional CLI tools (Starship, fzf, zoxide, fd, eza, bat, nvm, uv, gh) extend the shell; see the [zsh reference](docs/reference/zsh.md#optional-tools).

## Installation

### macOS

```sh
git clone https://github.com/maltemindedal/dotfiles ~/Developer/dotfiles
cd ~/Developer/dotfiles
./install.sh --tools
exec zsh
```

`install.sh` creates the symlinks for the shell, Git and Claude Code config, the pre-PR rule and the global agent instructions, links the `resolve-issue` skill for Claude Code and Codex and the `dotfiles` and `agents` commands in `~/.local/bin`, merges the Codex and Cursor CLI settings into `~/.codex/config.toml` and `~/.cursor/cli-config.json`, sets up SSH commit signing (appending the signer to `~/.ssh/allowed_signers` and setting `gpg.ssh.allowedSignersFile` in `~/.gitconfig.local`), clones the zsh plugins and, with `--tools`, installs the optional tools via Homebrew. It is idempotent and can be re-run after `git pull`. A real file already at a link's location, such as an existing `~/.zshrc`, is moved aside to `<name>.<timestamp>.bak`, and so is a Codex or Cursor CLI config before a merge changes it. Restoring the private signing key and the Grok Build app's attribution switch (formerly Cursor's) are manual steps. The equivalent manual steps are in [Getting started](docs/getting-started.md).

### Windows

See [Windows setup](docs/guides/windows-setup.md).

## Usage

After installation, these commands are available:

```sh
gs          # git status
ll          # eza -la --git (falls back to ls -alFG)
z <dir>     # zoxide directory jump
reload      # exec zsh
```

Run `dotfiles doctor` to check the live links, managed settings, Git signing configuration, working tree and isolated zsh snapshot. It reports drift without repairing it. The command needs Python 3.9 or later and uses Python 3.11 or `tomli` for the Codex check.

Ask an agent to use [resolve-issue](.agents/skills/resolve-issue/SKILL.md) to take the next [ready-for-agent issue](docs/guides/github-labels.md#resolving-an-issue). Explicitly specify which GitHub actions it may take.

The complete list of aliases, keybindings and options is in the [zsh reference](docs/reference/zsh.md). The [Git reference](docs/reference/git.md) documents the Git settings.

Run project commands directly. For sessions that still use `dotfiles test -- COMMAND ...` or `dotfiles heavy -- COMMAND ...`, both forms immediately replace `dotfiles` with the command. They accept `--timeout SECONDS` before `--` for compatibility. There is no waiting queue and the option does not limit the command's runtime.

### Personal verification

Codex and Claude Code use the shared instructions when they work on a project. No Git hook or background process is required. Run `agents verify --help` to list the commands. Use Python 3.9 or later from a project checkout.

- `agents verify plan [REF]` compares with the merge base of REF (default `origin/main`) and HEAD. It lists committed, staged, unstaged and untracked paths, plus test name matches and potential cache inputs. Inspect project guidance for any additional requirements. A personal guide at `$(git rev-parse --git-common-dir)/info/verification.md` is shared by linked worktrees. It stays local to that clone. Check its assumptions against the current branch.
- `agents verify setup -- COMMAND ...` runs the specified setup from the checkout root. The helper refuses a second simultaneous setup in that checkout. Check what the project requires before running an install. Other commands, checkouts and test workers are independent.
- For a missing install, agents can use `agents verify setup --preset NAME` after checking the project instructions. Choose `pnpm` for a frozen install or `pnpm-no-hooks` when the project requires `--ignore-scripts`. The `uv`, `uv-all` and `uv-speedups` presets use locked sync with default groups, all groups, or the dev group and speedups extra respectively. Presets refuse an existing install. Inspect workspace settings, environment and hooks first. The helper does not sandbox package managers. Follow native instructions for stale installs.
- `agents verify cache LOG ...` lists matching lines from local logs. Keep these private. Check the original logs and compare flags, source, environment and tool versions before attributing a miss or claiming a fresh run.
- `agents verify prove BASE_DIR -- PROBE ...` runs one explicit probe against a clean ancestor checkout and the current checkout. Give it an absolute path outside both trees. A probe that observes the specific bug writes `reproduced` to `$DOTFILES_OBSERVATION`. When it confirms the expected behaviour it writes `fixed`. Both observations require exit 0. Exit non-zero on any unexpected state. The helper requires those two observations in order, even if a command exited 0.
- `agents verify bench BASE_DIR -- COMMAND ...` runs three alternating pairs, prints individual wall times and medians on stderr and stops on failure. Check output equivalence and use the project's own benchmark for performance decisions.

Prepare each checkout with its own dependencies, ports and disposable data. Verify revisions, pending edits and inherited environment before comparing. Both commands inherit the terminal and environment. Use the project's evidence paths to retain private logs. These helpers neither capture secrets nor replace the full checks.

## Documentation

| Document | Contents |
|----------|----------|
| [Documentation index](docs/README.md) | Annotated table of contents |
| [Getting started](docs/getting-started.md) | Step-by-step macOS setup |
| [Windows setup](docs/guides/windows-setup.md) | PowerShell profile and Git on Windows |
| [Machine-specific overrides](docs/guides/machine-specific-overrides.md) | Using `~/.zshrc.local` and `~/.gitconfig.local` |
| [GitHub labels](docs/guides/github-labels.md) | Keeping the same issue labels in every repo |
| [GitHub settings](docs/guides/github-settings.md) | Keeping the same branch protection and repo settings in every repo |
| [zsh reference](docs/reference/zsh.md) | Aliases, keybindings, options, optional tools |
| [Git reference](docs/reference/git.md) | Every `.gitconfig` key and the global ignore list |
| [Architecture overview](docs/architecture/overview.md) | Layout and design rationale |
| [Contributing](CONTRIBUTING.md) | How to change, verify and document the configuration |
| [Security policy](SECURITY.md) | How to report a vulnerability |
| [Code of conduct](CODE_OF_CONDUCT.md) | Expected behaviour and how to report a violation |

## Repository layout

```
.
├── AGENTS.md           Guidelines for AI coding agents working in this repo
├── CODE_OF_CONDUCT.md  Contributor Covenant 3.0
├── CONTRIBUTING.md     How to change, check and document the config
├── LICENSE             MIT license
├── SECURITY.md         How to report a vulnerability
├── dotfiles            Diagnostics and command compatibility linked to ~/.local/bin/dotfiles
├── .agents/skills/     resolve-issue links to ~/.agents/skills/resolve-issue and ~/.claude/skills/resolve-issue
├── install.sh          macOS installer (symlinks, plugins, optional tools)
├── .github/            Issue forms and pull request template
├── agents/             Shared instructions and verify.py linked to ~/.local/bin/agents
├── claude/             Claude Code settings, pre-PR rule and cloud setup script
├── codex/              Codex settings, merged into ~/.codex/config.toml
├── cursor/             Cursor CLI settings, merged into ~/.cursor/cli-config.json
├── docs/               Documentation
├── git/                .gitconfig, Windows overlay, global gitignore
├── github/             Shared GitHub labels, branch ruleset and repo settings, and the scripts that apply them
├── shell/              .zshrc, .zprofile, starship.toml, PowerShell profile
├── ssh/                SSH client config, linked to ~/.ssh/config
└── tests/              Checks for install.sh, .zshrc and the docs
```

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for conventions and verification steps.

## License

Released under the [MIT License](LICENSE).
