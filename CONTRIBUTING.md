# Contributing

This is a personal configuration, so there is no formal process. These conventions keep the repo coherent.

Everyone taking part is expected to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Making a change

1. Inspect `git status --short --branch`, `git diff --cached` and `git worktree list`. Work on a topic branch in an unlinked worktree or clone. Never switch branches or test an install in the checkout linked to the owner's home. Agree on ownership before touching shared files. Review any changes to the gate against its trusted base.
2. Run the project gate before each commit and PR.

   ```sh
   sh tests/check.sh
   ```

   `tests/check.sh` runs `zsh -n` on `.zshrc` and `.zprofile`, parses `.gitconfig` and `.gitconfig.windows` with `git config -l`, runs every `tests/*_test.sh` suite (each in a temp `$HOME` with stubs and no network), and runs `tests/lint.sh`, which fails on commits made on `main`, checks the commit subjects on your branch and rejects `/Users/` and `/home/` paths under `shell/`, `git/`, `ssh/`, `agents/`, `claude/`, `codex/`, `cursor/` and `github/`. It shows the output of any check that fails. Run a check on its own, such as `sh tests/zshrc_test.sh`, to see every case.

   For full coverage use Python 3.11+, jq, zsh, Git with config hooks and OpenSSH with a private test socket. Python 3.9 with `tomli` also supports the settings checks. The gate runs up to four checks at once and prints their results in the order above. Set `DOTFILES_TEST_JOBS=1 sh tests/check.sh` to run sequentially, or choose a limit from 1 to 16. Each check has its own captured output. The gate shows `skip` and `NOTE` lines even when a suite succeeds. A line starting with the word `FAIL` fails the check even if the command exits successfully. All checks finish even when one fails.

3. Run `.agents/skills/verify-dotfiles/scripts/verify.sh all` for the PR evidence. Record the revision, checks, failures, skips and relevant notes. CI runs the same script with `VERIFY_STRICT=1`, which fails on skips. CI is advisory. If it cannot run, run `VERIFY_STRICT=1 .agents/skills/verify-dotfiles/scripts/verify.sh all` locally instead. Complete missing checks for affected features before activation. Call out SSH, agent permission and GitHub policy changes for owner review.
4. When you change what `install.sh` or `.zshrc` does, add or update a case in `tests/`.
5. Update the docs that describe what you changed. Use [`docs/reference/zsh.md`](docs/reference/zsh.md) or [`docs/reference/git.md`](docs/reference/git.md). Also update [`docs/README.md`](docs/README.md) if you added a document. The docs tests fail when a reference doc, the getting started steps or the architecture layout misses a name the config defines, such as a new alias, Git key or link. They also fail when a reference table row names something the config no longer defines, or states a different value from it. They do not check that a description is right.

## Activation

Only the owner activates reviewed changes from a clean stable checkout. Preserve the previous revision and private backups first. The live links change as soon as the checkout changes. Use `reload` and `dotfiles doctor` only for the authorised live smoke test. Follow [Getting started](docs/getting-started.md#recovery-and-policy-review) to reconcile settings or restore a file. Reverting a commit cannot restore host settings, Windows copies, remote policies or the separately pasted cloud script.

## Conventions

- Anything machine-specific (absolute paths, host-specific keys) goes in `~/.zshrc.local` / `~/.gitconfig.local` / `~/.ssh/config.local`, never in tracked files. Keep secrets in the keychain. See [Machine-specific overrides](docs/guides/machine-specific-overrides.md).
- Guard optional tools in `.zshrc` with `command -v …` or a file-existence check so the shell works without them.
- Commit subjects are `<area>: <imperative, lowercase, no final period>`; `tests/lint.sh` lists the areas and fails on any other subject. Include a body explaining *why* when it isn't obvious. A body that opens with `Bug fix.` needs a regression test under `tests/` in the same commit. See `git log` for examples.
- `.gitconfig` enables SSH signing for commits.
- Record a non-obvious design choice in the Design decisions section of [`docs/architecture/overview.md`](docs/architecture/overview.md).
