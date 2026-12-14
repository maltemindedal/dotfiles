# Architecture overview

## What this is

The repository stores configuration files for zsh, PowerShell, Starship, Git, and the Claude Code, Codex and Cursor CLI agents. It has no build step or package manager. [`install.sh`](../../install.sh) wraps the macOS `ln -sfn` commands and merges the two agent configs that their apps also write, while the [Windows setup](../guides/windows-setup.md) uses `Copy-Item`. [Getting started](../getting-started.md) documents the macOS setup.

## Layout

```
dotfiles                              → ~/.local/bin/dotfiles (macOS)
.agents/skills/
  resolve-issue                       → ~/.agents/skills/resolve-issue (macOS)
                                      → ~/.claude/skills/resolve-issue (macOS)
shell/
  .zshrc                              → ~/.zshrc                (macOS)
  .zprofile                           → ~/.zprofile             (macOS)
  starship.toml                       → ~/.config/starship.toml (both)
  Microsoft.PowerShell_profile.ps1    → $PROFILE                (Windows)
git/
  .gitconfig                          → ~/.gitconfig            (both)
  .gitconfig.windows                  → ~/.gitconfig.local      (Windows)
  .gitignore_global                   → ~/.gitignore_global     (both)
ssh/
  config                              → ~/.ssh/config           (macOS)
agents/
  budget.py                           local test and build queue for dotfiles (macOS)
  AGENTS.md                           → ~/.claude/CLAUDE.md     (macOS)
                                      → ~/.codex/AGENTS.md      (macOS)
claude/
  settings.json                       → ~/.claude/settings.json (macOS)
  rules/
    before-a-pr.md                    → ~/.claude/rules/before-a-pr.md (macOS)
  cloud-setup.sh                      Claude Code cloud setup script, not a dotfile
codex/
  config.toml                         merged into ~/.codex/config.toml (macOS)
cursor/
  cli-config.json                     merged into ~/.cursor/cli-config.json (macOS)
github/
  labels.tsv                          labels every GitHub repo carries, not a dotfile
  sync-labels.sh                      applies labels.tsv to the repos, not a dotfile
  ruleset.json                        branch ruleset every GitHub repo carries, not a dotfile
  repo-settings.json                  settings every GitHub repo has, not a dotfile
  sync-settings.sh                    applies ruleset.json and repo-settings.json, not a dotfile
tests/                                checks for install.sh, .zshrc and the docs, not dotfiles
AGENTS.md                             guidelines for agents working in this repo, not a dotfile
```

## Design decisions

**Symlinks on macOS, copies on Windows.** `git pull` updates symlinked files. Windows symlinks need elevated privileges or Developer Mode, so the docs use copies there. There is no dotfile manager: each file has one target, so a manager would add a dependency without saving any setup work.

**Linked and merged agent config.** The Claude Code files hold no host state, so `install.sh` links them like the shell files. The Codex app and the Cursor CLI write host paths and their own state into their configs, so `install.sh` merges the keys and tables the repo names into the live file and keeps the rest. TOML is merged by table in `awk`, because the Command Line Tools Python 3.9 has no `tomllib`. JSON is merged by top-level key with `jq`.

**Tracked configuration with local overrides.** Both `.zshrc` and `.gitconfig` load an untracked local file. Secrets, absolute paths, and host-specific keys such as `allowedSignersFile` and Windows `ssh.exe` paths go in `~/.zshrc.local` or `~/.gitconfig.local`. On macOS `install.sh` seeds `allowedSignersFile` there when it is unset, and never changes a value already set. The tracked file stays identical on every machine. `.gitconfig` stores the signing key as a literal public key for the same reason.

**One instructions file for every agent.** `agents/AGENTS.md` is the only copy of the global agent instructions. `install.sh` links it to the global path each agent reads, `~/.claude/CLAUDE.md` for Claude Code and `~/.codex/AGENTS.md` for Codex. Both agents get the same concurrency and pre-PR checks. The Claude rule adds only the specific review instructions for Claude Code.

**Cooperative local tests.** The existing `dotfiles` command loads `agents/budget.py` on demand. A private per-user directory under `/private/tmp` lets independent checkouts share a queue without a daemon. The directory lock protects admission. Each runner holds a separate ticket lock until its command finishes. The next admission removes abandoned tickets, including those left by a crash. Tickets contain no command arguments. Heavy jobs take turns in arrival order and hold back later tests. Ordinary tests can overlap. A memory warning or critical reading makes new admissions exclusive. The queue controls when a command starts. Each project keeps its own parallelism settings so that running other checks cannot change the concurrency a suite exercises.

**Inherited file descriptors.** The child needs the caller's open logs and jobserver pipes as well as a read-only ticket to keep its place if the runner dies. After launch the runner closes its copies of the standard streams and other inherited descriptors. Otherwise a waiting runner can keep a pipe open after the child closes its writer.

**One issue skill for both agents.** The installer links the same skill directory into both user skill directories so the workflow follows the owner across repos. Two agents may share one GitHub account, so claims identify individual runs.

**Claude Code cloud.** The setup script copies the shared instructions and the pre-PR rule. Manage plugins and skills separately so running setup again preserves the user’s choices.

**Diagnostics and verification.** `dotfiles doctor` reads the link list from the installer and compares parsed settings using the same ownership boundaries as installation. It runs the shell snapshot with a temporary home and a stub for SSH key loading. It leaves local preferences alone. The verification skill uses a separate temporary directory per run because parallel agents can start within the same second.

**Optional dependencies.** `.zshrc` checks for optional tools before it runs their setup code, and it checks for plugin files with `[ -f … ]`. The shell works on macOS without those tools. It exports the `FZF_*_COMMAND` variables only when `fd` exists because empty values disable the fzf widgets.

**Startup time.** `compinit` performs its security check, and looks for new completion functions, at most once a day. The completion dump is then compiled with `zcompile`, which cut startup by about a quarter (12 ms) in a Linux benchmark. The default Node version goes on `PATH` directly, and a wrapper function loads nvm itself on first use, which saves about 0.5 seconds per shell start. Homebrew's `shellenv` command runs from `.zprofile` once per login instead of from `.zshrc` for every interactive shell.

**Load order.** Plugins wrap ZLE widgets, so they load after `compinit`, fzf, and zoxide. Autosuggestions load before syntax highlighting, and Starship loads last. `~/.zshrc.local` loads before the plugins.

**Starship without a Nerd Font.** `starship.toml` is Starship's "plain-text-symbols" preset, pinned at `tests/fixtures/starship-plain-text-symbols.toml`, so the prompt renders with any monospace font. Below a marker line it adds text symbols for the `claude_cost` and `claude_model` modules, which the preset does not cover and which default to emoji. `tests/starship_test.sh` rejects any other change.

**Global Git ignore rules.** The global ignore file lists only operating system, editor and coding agent files. Each project excludes its own build artifacts and logs, which prevents the global file from hiding tracked files such as `*.sql` migrations.

**One label set for every GitHub repo.** Coding agents pick up and triage issues by label, so `github/labels.tsv` lists the labels every repo carries and `github/sync-labels.sh` applies it with `gh`. The script only creates labels and corrects their colour and description. It never deletes or renames one, because GitHub removes a deleted label from every issue that had it, and some labels, such as Dependabot's ecosystem labels, belong to one repo only. GitHub offers default labels for new repos only to organisations, so a new personal repo gets the set when the script runs again.

**One branch ruleset with no bypass.** `github/ruleset.json` protects each repo's default branch from deletion and force-pushes, and `github/sync-settings.sh` applies it with `delete_branch_on_merge` from `github/repo-settings.json`. It uses a repository ruleset rather than classic branch protection because a ruleset is one JSON document that the script can compare and replace whole, and it can target `~DEFAULT_BRANCH` in every repo. The bypass list is empty because coding agents push with the owner's credentials, so a bypass for the owner is a bypass for every agent. It requires no reviews, status checks or pull requests: a solo owner cannot approve their own pull request, check names differ by repo, and some repos take direct pushes from workflows. The script matches the ruleset by name and never deletes one, for the same reason `sync-labels.sh` never deletes a label.

**Cursor's trailer is stripped by a hook in Git config.** Cursor adds `Co-authored-by: Cursor <cursoragent@cursor.com>` in its own tooling, so a rule cannot stop it, and on some paths it ignores the `attribution` keys in `cursor/cli-config.json`. A `commit-msg` hook set with `hook.<name>.event` in `.gitconfig` deletes the trailer and runs alongside each repo's own hooks. A global `core.hooksPath` would have replaced every repo's `.git/hooks`. Git before 2.54 ignores the keys, and `tests/gitconfig_test.sh` skips there.

**Signing setup without the private key.** `install.sh` appends the signer line built from `git/.gitconfig` to `~/.ssh/allowed_signers` instead of linking that file, because it also holds lines the repo does not track. It never creates or fetches a key; it prints a notice when `~/.ssh/id_ed25519_git` is missing.

## Git identity and signing flow

```mermaid
flowchart LR
    A[~/.gitconfig<br/>tracked] -->|include| B[~/.gitconfig.local<br/>untracked]
    A -->|user.signingkey = literal pubkey| C[ssh-keygen sign]
    B -->|gpg.ssh.allowedSignersFile| D[git log --show-signature]
    F[~/.ssh/allowed_signers<br/>appended by install.sh] --> D
    A -->|credential.helper| E[gh auth git-credential]
```
