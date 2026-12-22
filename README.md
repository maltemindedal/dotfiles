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
# Close Codex and Cursor first. Review the agent settings below.
./install.sh --tools
exec zsh
```

`install.sh` creates the symlinks for the shell, Git and Claude Code config and the global agent instructions, links the `resolve-issue` skill for Claude Code and Codex and the `dotfiles` command in `~/.local/bin`, merges the Codex and Cursor CLI settings into `~/.codex/config.toml` and `~/.cursor/cli-config.json`, sets up SSH commit signing (appending the signer to `~/.ssh/allowed_signers` and setting `gpg.ssh.allowedSignersFile` only if `~/.gitconfig.local` and its active includes leave it unset), fetches pinned zsh plugin revisions and, with `--tools`, installs the optional tools via Homebrew. It is idempotent and can be re-run after `git pull`. A real file already at a link's location, such as an existing `~/.zshrc`, is moved aside to `<name>.<timestamp>.bak`. Moving an existing target to a backup requires Python 3 with `ctypes` and filesystem support for exclusive rename. A fresh install needs neither for links. The installer verifies new links and tries to restore the previous target if a link fails and its path is vacant. Before replacing a regular Codex or Cursor CLI file, the installer verifies both the staged settings and a private copy of the original. It publishes that copy under the same backup naming scheme. If that backup name is taken, the installer adds a number before `.bak`. Restoring the private signing key and the Grok Build app's attribution switch (formerly Cursor's) are manual steps. The equivalent manual steps are in [Getting started](docs/getting-started.md).

First copies of Codex and Cursor settings use private staging files and require hard links on the destination filesystem. The installer clears inherited Git repository variables before making changes. It checks both signing files before changing settings and again before writing. A read error stops installation. It checks the pinned revision and tracked zsh scripts before moving each new plugin into place. It leaves existing plugin clones alone and warns about revision or script drift. Close Codex and Cursor before installing. Existing settings that differ from the tracked files need Python 3.9+ with `tomllib` (Python 3.11+) or `tomli` for Codex and `jq` for Cursor. The installer refuses ambiguous input and checks both planned merges before changing links. It updates just the Codex limit and named Cursor fields, keeping other nested fields. A missing `jq` skips the Cursor merge with a warning.

Review [Claude](claude/settings.json) and [Cursor](cursor/cli-config.json) before first use. Both configurations disable their sandbox. Replacing local Claude settings or changing existing Cursor policy requires `--apply-policy`. The installer rechecks link parents and Claude settings before replacement. The policy switch can clear a local deny list. See [recovery and policy review](docs/getting-started.md#recovery-and-policy-review).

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

Run `dotfiles doctor` to check the live links, zsh plugins, managed settings, Git signing configuration, working tree and isolated zsh snapshot. It reports drift without repairing it. The command needs Python 3.9 or later and uses Python 3.11 or `tomli` for the Codex check.

Ask an agent to use [resolve-issue](.agents/skills/resolve-issue/SKILL.md) to take the next [ready-for-agent issue](docs/guides/github-labels.md#resolving-an-issue). Explicitly specify which GitHub actions it may take.

The complete list of aliases, keybindings and options is in the [zsh reference](docs/reference/zsh.md). The [Git reference](docs/reference/git.md) documents the Git settings.

## Documentation

| Document | Contents |
|----------|----------|
| [Documentation index](docs/README.md) | Annotated table of contents |
| [Getting started](docs/getting-started.md) | Step-by-step macOS setup |
| [Windows setup](docs/guides/windows-setup.md) | PowerShell profile and Git on Windows |
| [Machine-specific overrides](docs/guides/machine-specific-overrides.md) | Using `~/.zshrc.local`, `~/.gitconfig.local` and `~/.ssh/config.local` |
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
├── dotfiles            Diagnostics linked to ~/.local/bin/dotfiles
├── .agents/skills/     resolve-issue links to ~/.agents/skills/resolve-issue and ~/.claude/skills/resolve-issue
├── lib/settings.py     Settings validation and safe replacement
├── install.sh          macOS installer (symlinks, plugins, optional tools)
├── .github/            Issue forms, pull request template and CI workflow
├── agents/             Shared instructions for Claude Code and Codex
├── claude/             Claude Code settings and cloud setup script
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

The project uses the [MIT licence](LICENSE). The [Starship v1.28.1 plain-text-symbols preset](https://github.com/starship/starship/blob/v1.28.1/docs/public/presets/toml/plain-text-symbols.toml) in `shell/starship.toml` and its test fixture carry the [Starship ISC licence](LICENSE.starship). The [Code of Conduct](CODE_OF_CONDUCT.md) includes its own attribution and licence.
