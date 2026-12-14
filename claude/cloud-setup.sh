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
When available, start code work with `superpowers:using-superpowers` and finish with `superpowers:verification-before-completion`.
Use the repo's own verification entry point. Report failures and skips.

- Inspect the working tree, index and worktrees first. Isolate concurrent tasks in separate worktrees or clones. Never stash, discard or overwrite others' work. Coordinate overlapping edits.
- Use lowercase `<type>/<short-kebab-case-description>` branches (feat, fix, docs, refactor, perf, test, chore or ci). No agent names, tool prefixes or timestamps. Rename session-generated branches before first push. Otherwise rename only on request.
- Review the staged diff. Commit only this task's changes. Omit `Co-Authored-By` and agent attribution from commits and PRs.
- Merge only after all CI checks pass. Follow project rules. By default, rebase one commit that fits the repo style, squash fix-ups with a repo-style message and use a merge commit for separate changes, cited hashes or uncertainty.
EOF

exit 0
