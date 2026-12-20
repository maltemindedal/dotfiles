#!/bin/bash

CLAUDE_DIR="$HOME/.claude"

cap() {
  if command -v timeout >/dev/null 2>&1; then timeout 120 "$@"; else "$@"; fi
}

# Run in a subshell so the private staging files and traps belong to one update.
publish() (
  local file="$CLAUDE_DIR/$1" dir
  set -o pipefail
  umask 077
  [ -n "$HOME" ] && [ ! -L "$CLAUDE_DIR" ] && mkdir -p "$CLAUDE_DIR" || exit 1
  [ ! -L "$file" ] && { [ ! -e "$file" ] || [ -f "$file" ]; } || exit 1
  dir=$(mktemp -d "$CLAUDE_DIR/.setup.XXXXXXXX") || exit 1
  trap 'rm -f "$dir/before" "$dir/new"; rmdir "$dir"' EXIT
  if [ -f "$file" ]; then
    cat "$file" > "$dir/before" || exit 1
  fi
  "$2" "$dir/before" > "$dir/new" && [ -s "$dir/new" ] || exit 1
  if [ -f "$dir/before" ]; then
    [ ! -L "$file" ] && cmp -s "$file" "$dir/before" || exit 1
    if cmp -s "$dir/before" "$dir/new"; then exit 0; fi
    ln "$dir/before" "$file.${dir##*.}.bak" || exit 1
    mv "$dir/new" "$file"
  else
    # A concurrent creator wins. Never replace a file we have not read.
    ln "$dir/new" "$file"
  fi
)

instructions() { cat; }

write_file() {
  if publish "$1" instructions; then
    echo "setup: wrote $CLAUDE_DIR/$1"
  else
    echo "setup: could not write $CLAUDE_DIR/$1, skipping"
  fi
}

settings() {
  if [ -f "$1" ]; then cat "$1"; else echo '{}'; fi |
    # A single object with unique keys must round-trip every input event.
    jq --stream -es '
      . as $events | fromstream(.[])
      | select(type == "object" and [tostream] == $events)
      | select(has("attribution") == false or (.attribution | type == "object"))
      | .attribution += {commit: "", pr: "", sessionUrl: false}
      | .includeCoAuthoredBy = false'
}

disable_attribution() {
  local file="$CLAUDE_DIR/settings.json"
  if ! command -v jq >/dev/null 2>&1; then
    echo "settings: jq not on PATH, skipping attribution"
    return
  fi
  if publish settings.json settings; then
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
Use the repo's own verification entry point. Report failures and skips.

- Inspect the working tree, index and worktrees first. Isolate concurrent tasks in separate worktrees or clones. Never stash, discard or overwrite others' work. Coordinate overlapping edits.
- Use lowercase `<type>/<short-kebab-case-description>` branches (feat, fix, docs, refactor, perf, test, chore or ci). No agent names, tool prefixes or timestamps. Rename session-generated branches before first push. Otherwise rename only on request.
- Review the staged diff. Commit only this task's changes. Omit `Co-Authored-By` and agent attribution from commits and PRs.
- Merge only after all CI checks pass. Follow project rules. By default, rebase one commit that fits the repo style, squash fix-ups with a repo-style message and use a merge commit for separate changes, cited hashes or uncertainty.
EOF

exit 0
