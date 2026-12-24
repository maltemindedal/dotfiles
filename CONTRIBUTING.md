# Contributing

This is a personal configuration, so there is no formal process. These conventions keep the repo coherent.

Everyone taking part is expected to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Making a change

1. Inspect `git status --short --branch`, `git diff --cached` and `git worktree list`. Work on a topic branch in an unlinked worktree or clone. Never switch branches or test an install in the checkout linked to the owner's home. Agree on ownership before touching shared files. Review any changes to the gate against its trusted base.
2. Run the project gate before each commit and PR.

   ```sh
   sh tests/check.sh
   ```

   `tests/check.sh` runs `zsh -n` on `.zshrc` and `.zprofile`, parses `.gitconfig` and `.gitconfig.windows` with `git config -l`, runs every `tests/*_test.sh` suite (each in a temp `$HOME` with stubs and no network), and runs `tests/lint.sh`, which fails on commits made on `main`, checks the commit subjects on your branch and rejects `/Users/` and `/home/` paths under `shell/`, `git/`, `ssh/`, `agents/`, `claude/`, `codex/` and `github/`. It shows the output of any check that fails. Run a check on its own, such as `sh tests/zshrc_test.sh`, to see every case.

   For full coverage use Python 3.11+, jq, zsh, Git and OpenSSH with a private test socket. Python 3.9 with `tomli` also supports the settings checks. The gate runs up to four checks at once and prints their results in the order above. Set `DOTFILES_TEST_JOBS=1 sh tests/check.sh` to run sequentially, or choose a limit from 1 to 16. Each check has its own captured output. The gate shows `skip` and `NOTE` lines even when a suite succeeds. A line starting with the word `FAIL` fails the check even if the command exits successfully. All checks finish even when one fails.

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

## Paired changes

Coordinate edits to shared files. Update these together.

- `shell/.zshrc`: a case in `tests/zshrc_test.sh`, the keybinding table in `docs/reference/zsh.md`, and `docs/architecture/overview.md` when the rationale or startup cost changes.
- `shell/.zprofile`: a case in `tests/zprofile_test.sh` and the login shell section of `docs/reference/zsh.md`.
- `install.sh`: `tests/install_test.sh`, `docs/getting-started.md` and the installation text in `README.md`.
- Keep `links()` declarative. Use one `link source "$HOME/target"` per line with simple relative paths. If the syntax changes, update `dotfiles`, `tests/doctor_test.sh` and `tests/docs_test.sh` together.
- Keep `plugins()` declarative too, with one `plugin name revision` per line and a full commit ID. If the syntax or the rules in `plugin_matches` change, update `dotfiles`, `tests/doctor_test.sh` and step 3 of `docs/getting-started.md` together.
- A link target in `install.sh`: `links_ok` and the link and backup counts in `tests/install_test.sh`, step 2 of `docs/getting-started.md`, the layouts in `docs/architecture/overview.md` and `README.md`, and `docs/guides/windows-setup.md` for files Windows also uses.
- A merged file in `install.sh` (`merge`): the merge cases in `tests/install_test.sh`, the `cp -n` line in step 2 of `docs/getting-started.md`, the `merged into` line in `docs/architecture/overview.md` and the `README.md` layout. Track only keys the user sets, not keys the app writes itself.
- The `brew install` list: the identical string in `tests/install_test.sh` and `docs/getting-started.md`, plus the optional-tool lists in `README.md` and `docs/reference/zsh.md`.
- `claude/cloud-setup.sh`: `tests/claude_cloud_setup_test.sh`.
- `.github/workflows/verify.yml` or the strict verifier command: each other and `tests/workflow_test.sh`.
- A change to `github/sync.py` needs both sync test suites and both GitHub guides. Use the fixture CLI for development. Remote writes need separate owner approval.
- `github/labels.tsv` or `github/sync-labels.sh`: `tests/sync_labels_test.sh` and `docs/guides/github-labels.md` (the test checks its label table against `labels.tsv`).
- `github/ruleset.json`, `github/repo-settings.json` or `github/sync-settings.sh`: `tests/sync_settings_test.sh`, `docs/guides/github-settings.md` (the test checks it names every rule and setting) and the ruleset design decision in `docs/architecture/overview.md`.
- `agents/AGENTS.md`: the matching heredoc in `claude/cloud-setup.sh` (the test compares them byte for byte).
- The `attribution` or `includeCoAuthoredBy` values in `claude/settings.json`: the jq filter in `disable_attribution` in `claude/cloud-setup.sh`.
- The check list in `CONTRIBUTING.md`: `.github/pull_request_template.md`.
- A new doc: its Diátaxis section in `docs/README.md` and the Documentation table in `README.md`.
- The table layout of `docs/reference/*.md`, steps 2 and 4 of `docs/getting-started.md` or the layout in `docs/architecture/overview.md`: the parsing in `tests/docs_test.sh`, which checks those tables against the config.
- **Vendored files stay verbatim.** `shell/starship.toml` is Starship's plain-text-symbols preset (pinned at `tests/fixtures/starship-plain-text-symbols.toml`), then a marker line and the `claude_cost` and `claude_model` symbols. `tests/starship_test.sh` fails on any other change. To refresh it, update the fixture with `starship preset plain-text-symbols`, then the file. Verify the source revision and refresh `LICENSE.starship` and the README reference together. `CODE_OF_CONDUCT.md` is Contributor Covenant 3.0 with only the reporting contact filled in.
- Keep the installer, `lib/settings.py`, `dotfiles` and their tests aligned. The installer owns only the root limit in `codex/config.toml`. Review policy changes before `--apply-policy`.
