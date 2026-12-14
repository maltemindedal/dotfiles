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

`install.sh` creates the symlinks for the shell, Git and Claude Code config, the pre-PR rule and the global agent instructions, links the `resolve-issue` skill for Claude Code and Codex and the `dotfiles` command in `~/.local/bin`, merges the Codex and Cursor CLI settings into `~/.codex/config.toml` and `~/.cursor/cli-config.json`, sets up SSH commit signing (appending the signer to `~/.ssh/allowed_signers` and setting `gpg.ssh.allowedSignersFile` in `~/.gitconfig.local`), clones the zsh plugins and, with `--tools`, installs the optional tools via Homebrew. It is idempotent and can be re-run after `git pull`. A real file already at a link's location, such as an existing `~/.zshrc`, is moved aside to `<name>.<timestamp>.bak`, and so is a Codex or Cursor CLI config before a merge changes it. Restoring the private signing key and the Grok Build app's attribution switch (formerly Cursor's) are manual steps. The equivalent manual steps are in [Getting started](docs/getting-started.md).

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

### Sharing a Mac during local checks

Use Python 3.9 or later and the existing `dotfiles` link, or run `./dotfiles` from this checkout.

```sh
dotfiles test -- sh tests/check.sh
dotfiles heavy --timeout 1800 -- pnpm build
```

Wrap the outer foreground command once. Use `heavy` for large builds, costly installs and full browser or database suites. It waits for earlier participants to finish and runs alone. Later tests wait behind it. Keep servers outside the queue. A background process that inherits the ticket can hold the queue open. Give each checkout its own ports, data and build outputs.

In a terminal, use Ctrl-C to interrupt the whole foreground group. The runner waits for cleanup and does not repeat the interrupt. With terminal input, send SIGINT to the group. A SIGTERM or SIGHUP sent to the wrapper alone reaches its direct child. With piped input the runner forwards cancellation to the command’s process group.

At admission, `test` counts running and queued commands for this user, including itself. With one or two it supplies no new limit. With three to five it suggests `AGENT_TEST_WORKERS=4`, and with six or more it suggests `2`. It keeps smaller positive integer hints. Only projects that read the hint adjust their defaults. Explicit project settings take priority. **Running commands cannot be resized.** Under macOS memory pressure new tests wait their turn. If the pressure reading is unavailable, the job count still works.

The default wait is 900 seconds. Use `--timeout 0` to try once. A queue timeout prints a diagnostic and exits 75 before starting the command. Otherwise the command controls the exit status. Nested calls reuse the outer admission. A non-empty `CI` or another Unix host bypasses coordination. Without the runner, use the normal project command.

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
├── dotfiles            Diagnostics and local job runner linked to ~/.local/bin/dotfiles
├── .agents/skills/     resolve-issue links to ~/.agents/skills/resolve-issue and ~/.claude/skills/resolve-issue
├── install.sh          macOS installer (symlinks, plugins, optional tools)
├── .github/            Issue forms and pull request template
├── agents/             Local job runner and shared instructions for Claude Code and Codex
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
