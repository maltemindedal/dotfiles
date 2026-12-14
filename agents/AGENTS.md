When available, start code work with `superpowers:using-superpowers` and finish with `superpowers:verification-before-completion`.
Use the repo's own verification entry point. Report failures and skips.

- Inspect the working tree, index and worktrees first. Isolate concurrent tasks in separate worktrees or clones. Never stash, discard or overwrite others' work. Coordinate overlapping edits.
- Use lowercase `<type>/<short-kebab-case-description>` branches (feat, fix, docs, refactor, perf, test, chore or ci). No agent names, tool prefixes or timestamps. Rename session-generated branches before first push. Otherwise rename only on request.
- Review the staged diff. Commit only this task's changes. Omit `Co-Authored-By` and agent attribution from commits and PRs.
- Merge only after all CI checks pass. Follow project rules. By default, rebase one commit that fits the repo style, squash fix-ups with a repo-style message and use a merge commit for separate changes, cited hashes or uncertainty.
