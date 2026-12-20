---
name: verify-dotfiles
description: Verify the macOS/Windows dotfiles (zsh, Git config, install.sh, PowerShell profile). Runs the documented gate (tests/check.sh), shellcheck, install.sh's argument contract and, when pwsh exists, the PowerShell profile parse. Use before every commit or PR: this repo has no CI, so this is the only record of verification.
---

# verify-dotfiles

Surface: shell config a user installs with `./install.sh` and then lives in. There is no app to launch; the "drive" is the test suites (they install into a temp `$HOME` with stub `git`/`brew` and start zsh under `env -i`) plus the checks AGENTS.md lists for files the gate misses.

## Helper

`.agents/skills/verify-dotfiles/scripts/verify.sh <doctor|gate|lint|install|pwsh|cleanup|all>`, from anywhere in the repo. Evidence: `<name>.cmd/.stdout/.stderr/.exit` under `/tmp/dotfiles-verify/<run-id>/`. The verifier and the gate clear repository-specific Git variables from the calling shell before selecting the checkout or running tests. Each invocation gets a unique directory. `status.txt` records the starting commit, branch and working tree status. Use `DOTFILES_VERIFY_ROOT` to change the parent directory. Set `DOTFILES_VERIFY_RUN` to one directory name or `DOTFILES_VERIFY_ARTIFACTS` to a path under a trusted parent. An existing directory gets a fresh `retry.*` subdirectory. Read the `artifacts:` line for the actual location. The verifier rejects linked run directories and linked roots. Use directories you own. New evidence is private to the current account. Review and redact it before sharing.

The last line is `RESULT: PASS (<step>)` only when every check passed, `RESULT: PASS with SKIP (...)` when a tool was missing or a suite skipped a case, `RESULT: FAIL (...)` with exit 1 otherwise.

- `doctor` (read-only): `sh`, `zsh`, `git` present (needed); shellcheck optional.
- `gate`: `sh tests/check.sh` (zsh -n on `.zshrc` and `.zprofile`, both gitconfigs, every `tests/*_test.sh` suite, `tests/lint.sh`). Needs exit 0, `all checks passed`, no `FAIL` line. The summary repeats notes and skipped cases from `gate.stdout`. Notes are informational. Takes 10 s to 2 min.
- `lint`: `shellcheck -S warning install.sh tests/*.sh` and this helper. SKIP without shellcheck (`apt-get install shellcheck` or `brew install shellcheck`; AGENTS.md has a Docker form).
- `install`: `install.sh --help` exits 0 with usage, an unknown flag exits 2 with usage on stderr. It never runs a real install: that would link into your `$HOME`.
- `pwsh`: parses `shell/Microsoft.PowerShell_profile.ps1`, requires exit 0 and a parse error count of 0. SKIP without `pwsh`.
- `all`: doctor, then the rest. Doctor failing stops the run.

## Launch and cleanup

Nothing long-lived starts. The suites clean their own temp dirs; `cleanup` only reports where the evidence is. Never run `./install.sh` without `--help` against a real `$HOME` to verify: use `tests/install_test.sh`.

## Proof standard

Paste the `RESULT:` line and each check's PASS/SKIP into the PR body (AGENTS.md: the PR body is the only record). A SKIP is unverified, not a pass.

## Feature map

See `features/README.md`.
