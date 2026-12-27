# Dotfiles

The linked checkout is live. Branch changes there affect the next shell and
Git command. Work in a separate, unlinked clone or worktree. Writes through
`~/.zshrc` and `git config --global` can change tracked files.
Keep Claude Code and Codex settings local to each machine.

- Only the owner activates a reviewed change. Never run `./install.sh` without
  approval. From a worktree it can leave dangling home links. Exercise it with
  `sh tests/install_test.sh`. Follow [SECURITY.md](SECURITY.md) for isolation.
  A temporary home only protects fixtures from accidental changes.
- Get explicit approval for agent policy changes and remote writes. Use the
  fixture CLI for GitHub sync. Identify SSH, permissions and GitHub policy
  changes in the PR. Never link, replace or reorder `allowed_signers`.
  Keep host keys, secrets and other email addresses out of the repo.

## Verify

- Run `sh tests/check.sh` for a quick check.
- For complete verification, run `VERIFY_STRICT=1 .agents/skills/verify-dotfiles/scripts/verify.sh all` before each commit and PR.

CI is advisory. Record failures and skips separately. For sandbox stderr,
signing sockets or missing tools see the [verification skill](.agents/skills/verify-dotfiles/SKILL.md).
Keep assertions intact. Ask before changing host permissions.

## Before editing

- Use the [paired changes checklist](CONTRIBUTING.md#paired-changes) for
  installer, shell, GitHub, policy and doc edits. Keep behaviour, tests and
  docs in one commit. Keep `tests/contracts.tsv` IDs stable and update
  assertions with the contract.
- Claude snapshots source `.zshrc` non-interactively. Guard aliases,
  completions and stderr with `if [[ -o interactive ]]`. Copied functions
  must work without helpers or `compdef`. Startup must succeed without
  optional tools. Check each command or file first.
- Shell scripts use POSIX `sh` with `set -eu` on macOS and dash. Validate
  installer arguments before side effects. Back up existing files with
  timestamped names. Never delete them.
- Keep machine changes in local overrides. Read the [design decisions](docs/architecture/overview.md)
  before changing startup, load order, pins, CI, hardening or installation.
  Keep vendored files verbatim. Check tool behaviour before documenting it.
  Use short British English sentences without em dashes.
- The Claude cloud setup is pasted separately. After a change to it or its
  inputs, remind the owner to refresh the copy. Keep it secret-free and
  tolerant of missing tools. Pair project skills with relative Claude links.

## Commits

Use `<area>: <lowercase imperative>` without a final full stop, from
`AREAS` in `tests/lint.sh`. Never commit on main. Explain why. Bug fix bodies
open with `Bug fix.` (or the docs or data loss variant) and end with
`The new regression tests fail without this change.` Include the regression.
Use the same title style for the PR and list each check and result.
