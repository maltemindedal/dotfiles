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

- During edits, run the smallest check that covers the change. Keep the project's full checks, hooks, fresh evidence and independent review before a PR.
- Reuse the current task's checkout and valid build outputs. Keep separate worktrees for concurrent tasks. Share the package manager's download cache, but keep writable installs, build outputs, test data and services isolated per checkout.
- Install dependencies when missing, stale or required by the project. Avoid routine clean builds and cache purges. If a cache fails, diagnose it and narrow the repair to the affected entry or checkout.
- Reuse a verified local build for compatible checks while its inputs are unchanged. Stop services you started when finished and retain the evidence the project requires.

## Parallel builds

- Keep reading, editing, small checks and reviews in parallel. Start a read-only review with the diff and tracked sources. Install dependencies only when a check needs them.
- On a local Mac with Python 3.9 or later and the runner available, use `dotfiles test -- COMMAND ...` for substantial test runs. Use `dotfiles heavy -- COMMAND ...` for large builds, costly installs and full browser or database suites. Wrap the outer foreground command once. Queue a race or stress test as a whole so its participants can run together. Keep servers outside the queue. Run normally in CI or without the prerequisites.
- Keep each project's own parallelism settings, concurrency tests and required checks. Preserve logs and report failures and skips. Treat exit 75 as a command that never started only when the runner reports `dotfiles: queue timeout, command did not start`. Otherwise report the command’s exit status.
- Check ports, database names, container names and output paths before starting services. Isolate each run or queue conflicting commands. Batch related edits and report the first useful failure with its log path.

## Before opening a pull request

For a behaviour change, do both checks below and report what each found in the PR body. Skip them for changes confined to documentation, comments or configuration text that leave behaviour unchanged.

1. Exercise the real artefact. Use the project's launch skill or script when available. Drive the page in a browser, run the affected command or call the endpoint in a suitable test environment. Unit tests alone cannot establish this. If you cannot run it, explain why and what remains unproven.
2. Start a fresh reviewer agent with the issue and the full branch diff against the base. Give it no prior reasoning or conclusions. Ask it to find breaking inputs, states, paths and missed requirements. Reproduce each finding or explain from the code why it can or cannot occur. Fix confirmed defects and request another fresh review after substantial fixes. If independent review is unavailable, disclose that in the PR body.
