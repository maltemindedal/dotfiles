#!/bin/bash

CLAUDE_DIR="$HOME/.claude"

cap() {
  if command -v timeout >/dev/null 2>&1; then timeout 120 "$@"; else "$@"; fi
}

write_file() {
  local file="$CLAUDE_DIR/$1"
  if mkdir -p "${file%/*}" && cat > "$file"; then
    echo "setup: wrote $file"
  else
    echo "setup: could not write $file, skipping"
  fi
}

disable_attribution() {
  local file="$CLAUDE_DIR/settings.json" merged
  if ! command -v jq >/dev/null 2>&1; then
    echo "settings: jq not on PATH, skipping attribution"
    return
  fi
  mkdir -p "$CLAUDE_DIR" && [ -f "$file" ] || echo '{}' > "$file"
  if merged=$(jq '.attribution = {commit: "", pr: "", sessionUrl: false} | .includeCoAuthoredBy = false' "$file") &&
    printf '%s\n' "$merged" > "$file"; then
    echo "settings: turned off commit and PR attribution in $file"
  else
    echo "settings: could not update $file, skipping attribution"
  fi
}

install_zsh() {
  local log
  if command -v zsh >/dev/null 2>&1; then
    echo "zsh: already installed"
    return
  fi
  if ! command -v apt-get >/dev/null 2>&1; then
    echo "zsh: apt-get not on PATH, skipping"
    return
  fi
  # The image ships its own /etc/zsh/zshrc, so dpkg would stop at a conffile prompt.
  if log=$({
    cap apt-get update &&
      DEBIAN_FRONTEND=noninteractive cap apt-get -o Dpkg::Options::=--force-confold install -y zsh
  } 2>&1); then
    echo "zsh: installed"
  else
    echo "zsh: could not install, skipping:"
    printf '%s\n' "$log" | tail -n 5 | sed 's/^/  /'
  fi
}

install_zsh
disable_attribution

write_file CLAUDE.md <<'EOF'
When you merge a PR, choose the merge method by what its commits are.
A rule in a project CLAUDE.md, AGENTS.md or CONTRIBUTING.md takes precedence over these.
Merge only after you have checked that every CI check is green.

- Merge commit when the PR's commits are separate changes, or when a doc cites one of them by hash. It is the only method that keeps those hashes, so use it when unsure.
- Squash when the commits are fix-ups of one change. Write the combined commit message yourself, in the repo's commit format.
- Rebase for a single commit whose message already follows that format, such as a Dependabot bump.

When you create a Git branch, give it a semantic name in the form `<type>/<short-kebab-case-description>`.
Use one of these types:

- `feat/` for a new feature
- `fix/` for a bug fix
- `docs/` for a documentation change
- `refactor/` for restructured code
- `perf/` for a performance improvement
- `test/` for tests
- `chore/` for maintenance and tooling
- `ci/` for a CI/CD change

Write the name in lowercase.
Never start it with a model or harness name, and never put an agent name or a timestamp in it.
Rename an existing branch only when I ask, with one exception.
Before you first push a branch the app or CLI named when the session started, such as `claude/<name>`, `codex/<name>` or `worktree-<name>`, rename it to the semantic form with `git branch -m`.

Never add a `Co-Authored-By` or other agent-attribution trailer to a commit message or PR body, even when recent commits have one.

## Concurrent work

Inspect the working tree, staged changes and existing worktrees before editing. Preserve unrelated work. Use a separate worktree or clone for each independent concurrent task. Never stash, discard or overwrite another contributor's changes. If edits overlap, coordinate before proceeding. Inspect the staged diff before committing and include only changes for the current task.

## Local builds and tests

- Use the project's normal tools and commands with full native concurrency. Preserve diagnostic output and report failures and skips with log paths.
- Where supported, use the verifier's own options to give each concurrent run a distinct evidence path or run ID and reuse it across that run's related steps.
- During edits, run the smallest check that covers the change. Keep the project's full checks, hooks, fresh evidence and independent review before a PR.
- Reuse the current task's checkout and valid build outputs. Keep separate worktrees for concurrent tasks. Share the package manager's download cache, but keep writable installs, build outputs, test data, ports and services isolated per checkout.
- Install dependencies when missing, stale or required by the project. Avoid routine clean builds and cache purges. If a cache fails, diagnose it and narrow the repair to the affected entry or checkout.
- Reuse a verified local build for compatible checks while its inputs are unchanged. Stop services you started when finished and retain the evidence the project requires.

## Verification in each project

- At the start of a coding task, inspect the project's instructions, architecture notes, verification skill and feature map. Trace affected callers, contracts, entry points, error and recovery paths, migrations and docs. Apply the parts relevant to the change. Check each local guide against this checkout. Current project rules take priority.
- In a Git checkout with the personal helper installed, run `~/.local/bin/dotfiles verify plan <base-ref>` at the start and after edits. Use the actual integration base. It prints local guidance, changed paths, cache inputs and possible tests. Check dependencies and shared code yourself. Use the project's affected checks where available and widen coverage when uncertain. Keep all full gates. If the helper is unavailable, follow the same steps directly.
- Prepare trusted worktrees on demand before the first command that needs them. Check for setup already in progress, missing or stale installs, package manager settings, workspace paths, environment overrides and shared hooks. Run the project's documented setup automatically when needed, using `dotfiles verify setup --preset <name>` for a missing install when the local guide names a matching preset. Use `dotfiles verify setup -- <install command>` or the native command for stale or custom installs. Confirm it finished. Start only needed services with private state. Stop only processes you own.
- For bug fixes reproduce the specific symptom on the base, then exercise the same scenario on the fix. Prefer native regression tools. Otherwise use `dotfiles verify prove <clean-base-directory> -- <probe>` with an absolute path to the same executable probe outside both checkouts. On a successful observation the probe writes exactly `reproduced` or `fixed` to the file named by `DOTFILES_OBSERVATION` and exits zero. Any other failure must exit non-zero. A build error, missing prerequisite, skip or unrelated failure cannot prove a fix. For manual checks capture comparable evidence. Report any missing proof.
- Preserve both streams, exit status, test counts, skips and raw evidence. Never hide a failing exit behind a pipe. Distinguish cached downloads, builds and test results. Use `dotfiles verify cache <private-log>` to locate native diagnostics when useful. Report reuse, misses or invalidations with known reasons, and unknowns honestly. Check source, dependencies, flags, environment and toolchain. Rerun affected checks fresh for proof. Preserve and investigate conflicting outcomes.
- When performance could change, use the project's benchmark and thresholds. Otherwise compare a repeatable workload on identical fixtures, tools and cache conditions. `dotfiles verify bench <clean-base-directory> -- <command>` alternates three pairs and reports elapsed times and medians. Verify equivalent outputs and investigate regressions. Retain all samples and report noise or unmeasured costs.

## Before opening a pull request

For a behaviour change, do both checks below and report what each found in the PR body. Skip them for changes confined to documentation, comments or configuration text that leave behaviour unchanged.

1. Exercise the real artefact. Use the project's launch skill or script when available. Drive the page in a browser, run the affected command or call the endpoint in a suitable test environment. Unit tests alone cannot establish this. If you cannot run it, explain why and what remains unproven.
2. Start a fresh reviewer agent with the issue and the full branch diff against the base. Give it no prior reasoning or conclusions. Ask it to find breaking inputs, states, paths and missed requirements. Have it independently check the raw, secret-free evidence against the exact revisions, inspect skips, cache hits and missing cases, and repeat the decisive check when feasible. Report what it verified and any gaps. Reproduce each finding or explain from the code why it can or cannot occur. Fix confirmed defects and request another fresh review after substantial fixes. If independent review is unavailable, disclose that in the PR body.
EOF

write_file rules/before-a-pr.md <<'EOF'
For the independent review in the global pre-PR instructions, start a new Claude Code subagent with a fresh context. Keep the implementation conversation out of its prompt.
EOF

exit 0
