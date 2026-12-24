---
name: verify-dotfiles
description: Verify the macOS/Windows dotfiles (zsh, Git config, install.sh, PowerShell profile). Runs the documented gate (tests/check.sh), shellcheck, install.sh's argument contract and, when pwsh exists, the PowerShell profile parse. Use before every commit or PR, because CI repeats the strict run but is advisory and may be unavailable.
---

# verify-dotfiles

Surface: shell config a user installs with `./install.sh` and then lives in. There is no app to launch; the "drive" is the test suites (they install into a temp `$HOME` with stub `git`/`brew` and start zsh under `env -i`) plus the extra checks below.

## Local checks

- For a quick gate, run `sh tests/check.sh`. Inspect failures and any `skip` lines.
- For complete coverage, put `shellcheck` and `pwsh` on PATH and run `VERIFY_STRICT=1 .agents/skills/verify-dotfiles/scripts/verify.sh all`. If you use the Docker commands below instead, record their results separately. The native run still shows the skips.

On macOS a sandbox can cause Git to print a `DARWIN_USER_TEMP_DIR` warning on stderr and fail installer assertions. A blocked private agent socket skips signing. Keep stderr and the assertions intact. Rerun the same revision in an approved local environment with temporary directory access and a private test socket. Follow SECURITY.md for isolation.

## Helper

`.agents/skills/verify-dotfiles/scripts/verify.sh <doctor|gate|lint|install|pwsh|cleanup|all>`, from anywhere in the repo. Evidence: `<name>.cmd/.stdout/.stderr/.exit` under `/tmp/dotfiles-verify/<run-id>/`. The verifier and the gate clear repository-specific Git variables from the calling shell before selecting the checkout or running tests. Each invocation gets a unique directory. `status.txt` records the starting commit, branch and working tree status. Use `DOTFILES_VERIFY_ROOT` to change the parent directory. Set `DOTFILES_VERIFY_RUN` to one directory name or `DOTFILES_VERIFY_ARTIFACTS` to a path under a trusted parent. An existing directory gets a fresh `retry.*` subdirectory. Read the `artifacts:` line for the actual location. The verifier rejects linked run directories and linked roots. Use directories you own. New evidence is private to the current account. Review and redact it before sharing.

`RESULT: PASS (<step>)` means every requested check passed. With `VERIFY_STRICT` unset or set to `0`, skips alone give `RESULT: PASS with SKIP (...)` and exit 0. With `VERIFY_STRICT=1` they give `RESULT: INCOMPLETE (...)` and exit 1. Other values give usage and exit 2. Strict mode covers the requested step only, so strict `gate` does not require the separate `lint` and `pwsh` steps.

A failed check always takes precedence with `RESULT: FAIL (...)` and exit 1. Report failures and skips separately. Read `*.skip` for reasons and `gate.stdout` for the affected suites.

- `doctor` (read-only): `sh`, `zsh`, `git` present (needed); shellcheck optional.
- `gate`: `sh tests/check.sh` (zsh -n on `.zshrc` and `.zprofile`, both gitconfigs, every `tests/*_test.sh` suite, `tests/lint.sh`). Needs exit 0, `all checks passed`, no `FAIL` line. The summary repeats notes and skipped cases from `gate.stdout`. Notes are informational. Takes 10 s to 2 min.
- `lint`: `shellcheck -S warning install.sh tests/*.sh` and this helper. SKIP without shellcheck (`apt-get install shellcheck` or `brew install shellcheck`; Docker alternative below).
- `install`: `install.sh --help` exits 0 with usage, an unknown flag exits 2 with usage on stderr. It never runs a real install: that would link into your `$HOME`.
- `pwsh`: parses `shell/Microsoft.PowerShell_profile.ps1`, requires exit 0 and a parse error count of 0. SKIP without `pwsh`.
- `all`: doctor, then the rest. Doctor failing stops the run.

## Launch and cleanup

Nothing long-lived starts. The suites clean their own temp dirs; `cleanup` only reports where the evidence is. Never run `./install.sh` without `--help` against a real `$HOME` to verify: use `tests/install_test.sh`.

## Proof standard

Paste the `RESULT:` line and each check's PASS/SKIP into the PR body. CI is advisory and may not have run, so record the local result there. A SKIP is unverified, not a pass.

## Feature map

See `features/README.md`.

## Missing native tools

- To start the real shell with the real tools: `ZDOTDIR="$PWD/shell" TERM=dumb zsh -i -c exit; echo "exit $?"; rm -f shell/.zcompdump`. Expect exit 0. Two `can't change option: zle` lines and Starship's `TERM=dumb` error are normal.
- No zsh on a Linux container: `apt-get update && DEBIAN_FRONTEND=noninteractive apt-get -o Dpkg::Options::=--force-confold install -y zsh`.
- If native tools are missing, run these checks with Docker and record the results separately.
  - Run ShellCheck with `docker run --rm -v "$PWD:/mnt:ro" -w /mnt koalaman/shellcheck:stable -S warning install.sh tests/*.sh .agents/skills/verify-dotfiles/scripts/verify.sh`
  - Parse `shell/Microsoft.PowerShell_profile.ps1` and expect `0`: `docker run --rm --platform linux/amd64 -v "$PWD:/repo:ro" mcr.microsoft.com/powershell:latest pwsh -NoProfile -Command '$t=$null;$e=$null;[void][System.Management.Automation.Language.Parser]::ParseFile("/repo/shell/Microsoft.PowerShell_profile.ps1",[ref]$t,[ref]$e);$e.Count'`
