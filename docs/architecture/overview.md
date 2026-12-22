# Architecture overview

## What this is

The repository stores configuration files for zsh, PowerShell, Starship, Git, and the Claude Code, Codex and Cursor CLI agents. It has no build step or package manager. [`install.sh`](../../install.sh) creates the macOS links and merges the two agent configs that their apps also write, while the [Windows setup](../guides/windows-setup.md) uses `File.Copy` with overwriting disabled. [Getting started](../getting-started.md) documents the macOS setup.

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
  AGENTS.md                           → ~/.claude/CLAUDE.md     (macOS)
                                      → ~/.codex/AGENTS.md      (macOS)
claude/
  settings.json                       → ~/.claude/settings.json (macOS)
  cloud-setup.sh                      Claude Code cloud setup script, not a dotfile
codex/
  config.toml                         merged into ~/.codex/config.toml (macOS)
cursor/
  cli-config.json                     merged into ~/.cursor/cli-config.json (macOS)
github/
  labels.tsv                          labels every GitHub repo carries, not a dotfile
  sync.py                         shared read, plan, apply and verification logic
  sync-labels.sh                      applies labels.tsv to the repos, not a dotfile
  ruleset.json                        branch ruleset every GitHub repo carries, not a dotfile
  repo-settings.json                  settings every GitHub repo has, not a dotfile
  sync-settings.sh                    applies ruleset.json and repo-settings.json, not a dotfile
tests/                                checks for install.sh, .zshrc and the docs, not dotfiles
AGENTS.md                             guidelines for agents working in this repo, not a dotfile
```

## Design decisions

**Symlinks on macOS, copies on Windows.** `git pull` updates symlinked files. Windows symlinks need elevated privileges or Developer Mode, so the docs use copies there. The installer uses a small Python `ctypes` helper for backup and recovery. macOS `mv -n` can replace a dangling link or move the original inside a new directory. Exclusive rename (`renamex_np` on macOS and `renameat2` on Linux) checks the destination as part of the move. An unsupported operation stops installation. The installer verifies each new symlink before reporting success. A failed replacement can leave a startup file missing, so the installer tries to restore the last backup. It leaves an occupied target and its backup for manual review. There is no dotfile manager: each file has one target, so a manager would add a dependency without saving any setup work.

**Linked and merged agent config.** Claude settings are linked and take effect on checkout updates. The installer requires explicit approval before replacing local Claude settings or changing existing Cursor policy. The installer checks parent directories and the exact Claude link target again before replacement because an app can create settings after the initial check. Codex owns all state except the root `project_doc_max_bytes` integer. Cursor owns fields outside the tracked leaves. A list is one value. The installer and doctor share the strict JSON reader and typed comparisons in `lib/settings.py`. The installer uses a narrow TOML edit with a parser check and verifies the recursive `jq` result independently. This preserves local data and comments without a general TOML writer. A clean first copy needs no Python package. The shell checks the staged copy before moving an existing link. It publishes the file with a hard link under the final name and removes the staging name. This requires a filesystem that supports hard links. Deny rules in the Claude settings stop Claude Code's file tools from editing linked sources in `~/Developer/dotfiles`, where an edit is live at once, and name each folder because no exception can reopen the worktrees under a rule for the whole checkout. They are not a security boundary: arbitrary shell writes still pass, and Claude Code still saves its own settings through the link.

**One writer per home.** The installer checks targets and plans existing app edits before changing links. It serialises installers and verifies both the new settings and the backup in a private directory on the same filesystem. A hard link gives the verified backup an unused name without overwriting an earlier backup. The installer rechecks file identity and bytes before replacing each regular file. This closes the missing-file window. It cannot provide a transaction across files or exclude app writers. Close the apps first. Signers remain append-only. Check the signing paths and read both files during preflight and again after linking. A failed search or last-byte read must stop the append. These checks narrow the window for concurrent edits. They cannot exclude a writer between the final check and the write.

**Tracked configuration with local overrides.** `.zshrc`, `.gitconfig` and `ssh/config` each load an untracked local file. Absolute paths and host-specific keys such as `allowedSignersFile` and Windows `ssh.exe` paths go in `~/.zshrc.local` or `~/.gitconfig.local`, and SSH hosts in `~/.ssh/config.local`. ssh keeps the first value it finds, so its include comes before the defaults. Agent shells load `~/.zshrc.local`, so it reads secrets from the keychain for the command that needs them instead of exporting them. On macOS `install.sh` follows active includes when checking the local Git file. It seeds `allowedSignersFile` only when Git reports the key missing. A lookup error stops installation to protect existing overrides. The tracked file stays identical on every machine. `.gitconfig` stores the signing key as a literal public key for the same reason.

**One instructions file for every agent.** `agents/AGENTS.md` is the only copy of the global agent instructions. `install.sh` links it to the global path each agent reads, `~/.claude/CLAUDE.md` for Claude Code and `~/.codex/AGENTS.md` for Codex. Each project defines its own verification workflow.

**One issue skill for both agents.** The installer links the same skill directory into both user skill directories so the workflow follows the owner across repos. Two agents may share one GitHub account, so claims identify individual runs.

**Claude Code cloud.** The pasted setup script works without a checkout. It stages the shared instructions and attribution settings privately, skips links and refuses duplicate keys, empty input, multiple documents and non-object JSON inputs. It keeps unrelated fields and saves the previous contents as `<name>.<suffix>.bak` before replacing a changed file. Each update stands alone. Setup logs skipped work and exits 0 so an unavailable tool cannot block the session. Review the log for skips and paste the updated script into the environment after a change. Manage plugins and skills separately.

**Diagnostics and verification.** `dotfiles doctor` reads the link and plugin lists from the installer and compares parsed settings using the same ownership boundaries as installation. It reads the `links()` and `plugins()` bodies as data. Unsupported statements, duplicate targets or plugins, absolute paths and `..` components invalidate the list. This prevents a partial match from reporting success. The plugin check applies the installer’s rules but hashes the tracked zsh scripts itself. `git diff` can rewrite the clone’s index and run a filter from its config. It also rejects untracked zsh scripts and compiled files, because the highlighting plugin sources every highlighter it finds and zsh prefers a newer `.zwc` file. The doctor checks parent directories below the home and both managed signing paths against the installer’s rules. It checks `~/.gitconfig.local` before starting Git because repository discovery can read that include. It clears repository-specific Git variables in its own process and checks the checkout root before comparing files with `HEAD`. This keeps a calling hook’s repository out of the report. The signing check requires an absolute path after Git expansion. It checks for a regular file and opens it in non-blocking mode so a named pipe cannot stall the report. It runs the shell snapshot with a temporary home and a stub for SSH key loading. It leaves local preferences alone. The gate and verification skill also clear inherited repository variables so a calling hook cannot redirect a check or a test commit. The verification skill reserves a private directory per run. When agents reuse an explicit run name, each retry writes to a new child directory. This keeps previous results intact and prevents stale files from appearing in a fresh report. Use a trusted parent directory because agents running under the same account can still modify each other’s files.

**Advisory CI.** `.github/workflows/verify.yml` runs the strict local gate on macOS for each pull request and each push to `main`. It is not a required check. CI can be unavailable, for example during an outage or, in a private repository, when Actions minutes run out. A required check that never reports would block every merge. The strict local gate stands in then, so it must stay complete and CI must run the same command. The workflow has a read-only token and pins actions to commits. Homebrew supplies the current ShellCheck and Starship. A newer Starship preset gives a note and does not fail the gate.

**Plugin revisions.** Shell startup executes both plugin scripts. Before touching the home, the installer clears Git’s repository-specific variables in its own process. This keeps the plugin checkouts independent of any repository that launched the installer. Pin fresh installations to the upstream revisions used on the reference Mac. Check the revision and tracked zsh scripts in a private directory before the shell can source them. A failed check blocks a new installation of that plugin. On a rerun the same check warns about drift. It never resets an existing clone. Review upstream changes before changing a pin. This keeps first installs repeatable without forcing an update on another machine.

**Optional dependencies.** `.zshrc` checks for optional tools before it runs their setup code, and it checks for plugin files with `[ -f … ]`. The shell works on macOS without those tools. It exports the `FZF_*_COMMAND` variables only when `fd` exists because empty values disable the fzf widgets.

**Startup time.** `compinit` performs its security check, and looks for new completion functions, at most once a day. The completion dump is then compiled with `zcompile`, which cut startup by about a quarter (12 ms) in a Linux benchmark. The default Node version goes on `PATH` directly, and a wrapper function loads nvm itself on first use, which saves about 0.5 seconds per shell start. Homebrew's `shellenv` command runs from `.zprofile` once per login instead of from `.zshrc` for every interactive shell.

**Startup savings left out.** A Linux audit measured these options. Caching the fzf, zoxide and Starship init output would save 10 to 12 ms, but the cache goes stale after `brew upgrade` unless its key tracks the binary path. Skipping the SSH agent check would save 3 to 6 ms, but commit signing needs it. Compiling `.zshrc` or the plugins saves at most 2 ms, and every pull undoes it. Loading 100,000 history lines adds about 55 ms before the first prompt, but a lower `SAVEHIST` drops older history.

**Trusted startup code.** The `eval` and `source` lines for fzf, zoxide and Starship, and `Invoke-Expression` in the PowerShell profile, are the init lines each vendor documents. User-writable directories come first on `PATH` because they have the same trust level as `~/.zshrc` itself. The PowerShell profile does not guard Starship. Windows setup requires it, and the error tells the user it is missing. `.gitconfig` leaves `transfer.fsckObjects` unset because setting it changes behaviour without a reported problem.

**Shell snapshots.** Claude Code sources `.zshrc` without a terminal editor. Keep `PATH`, lazy nvm and `~/.zshrc.local` available there. Only interactive shells build the completion dump, bind keys, initialise fzf and zoxide, load ZLE plugins or start Starship. This keeps editor hooks and prompt code out of the snapshot.

**Load order.** Plugins wrap ZLE widgets, so they load after `compinit`, fzf, and zoxide. Autosuggestions load before syntax highlighting, and Starship loads last. `~/.zshrc.local` loads before the plugins.

**Starship without a Nerd Font.** `starship.toml` is Starship's "plain-text-symbols" preset, pinned at `tests/fixtures/starship-plain-text-symbols.toml`, so the prompt renders with any monospace font. Below a marker line it adds text symbols for the `claude_cost` and `claude_model` modules, which the preset does not cover and which default to emoji. `tests/starship_test.sh` rejects any other change.

**Global Git ignore rules.** The global ignore file lists only operating system, editor and coding agent files. Each project excludes its own build artifacts and logs, which prevents the global file from hiding tracked files such as `*.sql` migrations.

**One label set for every GitHub repo.** Coding agents pick up and triage issues by label, so `github/labels.tsv` lists the labels every repo carries and `github/sync-labels.sh` applies it with `gh`. The script only creates labels and corrects their colour and description. It never deletes or renames one, because GitHub removes a deleted label from every issue that had it, and some labels, such as Dependabot's ecosystem labels, belong to one repo only. GitHub offers default labels for new repos only to organisations, so a new personal repo gets the set when the script runs again.

**One branch ruleset with no bypass.** `github/ruleset.json` protects each repo's default branch from deletion and force-pushes, and `github/sync-settings.sh` applies it with `delete_branch_on_merge` from `github/repo-settings.json`. It uses a repository ruleset rather than classic branch protection because a ruleset is one JSON document that the script can compare and replace whole, and it can target `~DEFAULT_BRANCH` in every repo. The bypass list is empty because coding agents push with the owner's credentials, so a bypass for the owner is a bypass for every agent. It requires no reviews, status checks or pull requests: a solo owner cannot approve their own pull request, check names differ by repo, and some repos take direct pushes from workflows. The script requires a unique name and compatible scope. It refuses to remove unmanaged rules or overwrite a different bypass list.

**Read before applying GitHub changes.** Both sync commands default to inspection. An explicit `--apply OWNER/REPO` limits writes to one reviewed target. The shell entry points share a Python planner because comparing typed, paginated responses and checking each write in shell can hide parsing failures. Reject duplicate JSON keys and inconsistent discovery data before writing. A valid account login, a private recovery record and a fresh plan precede the first write. The planner rechecks the login before each write. Each write must leave exactly the remaining planned actions and preserve the other records in the snapshot. Another administrator can change a pending target without changing the planned action. Comparing both catches that case. A failed response triggers a read, never a blind retry. GitHub offers no transaction across these calls. Run only one administrator at a time.

**Cursor's trailer is stripped by a hook in Git config.** Cursor adds `Co-authored-by: Cursor <cursoragent@cursor.com>` in its own tooling, so a rule cannot stop it, and on some paths it ignores the `attribution` keys in `cursor/cli-config.json`. A `commit-msg` hook set with `hook.<name>.event` in `.gitconfig` deletes the trailer and runs alongside each repo's own hooks. A global `core.hooksPath` would have replaced every repo's `.git/hooks`. The hook filters into a unique temporary file beside the message so an existing `.tmp` file survives. A failed filter stops the commit and leaves the original message in place. Git before 2.54 ignores the keys. The tests still run the command directly on those versions.

**Signing setup without the private key.** `install.sh` appends the signer line built from `git/.gitconfig` to `~/.ssh/allowed_signers` instead of linking that file, because it also holds lines the repo does not track. At startup, zsh asks the agent for public identities. When the agent responds, one Git config read checks the expected literal key, including local overrides. This avoids skipping the keychain load when only an unrelated identity is present. The installer never creates or fetches a key. It prints a notice when `~/.ssh/id_ed25519_git` is missing.

## Verification and release

The [safety contracts](../../tests/contracts.tsv) link stable IDs to focused tests. The gate checks the mapping. The individual suites exercise behaviour. Contributors run the gate locally on each change and record it on each PR. CI repeats the strict gate as an advisory check. There is no nightly job. On dependency changes, repeat affected native checks in a disposable environment. Before activation, verify a second install, recovery, shell startup and signing. Review separate delivery paths independently.

```mermaid
flowchart TD
    A[Unlinked workspace] --> B[Offline gate and owner review]
    B --> C[Stable macOS checkout]
    C --> D[Live links]
    C --> E[Approved settings merge]
    E --> F[Doctor and recovery check]
    D --> F
    B --> G[Windows copies]
    B --> H[Cloud script copy]
    B --> I[GitHub preview]
    I --> J[Approved single repository]
    J --> K[Read back changes]
```

## Git identity and signing flow

```mermaid
flowchart LR
    A[~/.gitconfig<br/>tracked] -->|include| B[~/.gitconfig.local<br/>untracked]
    A -->|user.signingkey = literal pubkey| C[ssh-keygen sign]
    B -->|gpg.ssh.allowedSignersFile| D[git log --show-signature]
    F[~/.ssh/allowed_signers<br/>appended by install.sh] --> D
    A -->|credential.helper| E[gh auth git-credential]
```
