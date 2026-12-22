#!/bin/sh
# The commit-msg hook in git/.gitconfig strips Cursor's attribution trailers and
# keeps every other line. Each case commits in a fresh repo with git/.gitconfig as
# the global config, signing off and no ~/.gitconfig.local. The direct cases run
# on older Git too. Only Git 2.54 or later runs the hook during a commit.
#
#   sh tests/gitconfig_test.sh
set -eu
# Keep direct runs from initialising or committing in a calling hook's repo.
if [ "${1:-}" != isolated ]; then
  exec env -i PATH="$PATH" sh "$0" isolated
fi

REPO="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fails=0

pass() { printf 'ok   %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; fails=$((fails + 1)); }

HOME="$TMP/home"
GIT_CONFIG_GLOBAL="$REPO/git/.gitconfig"
GIT_CONFIG_NOSYSTEM=1
export HOME GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM
mkdir "$HOME"

git init -q "$TMP/repo"
cd "$TMP/repo"
git config commit.gpgsign false

# Exercise the exact command even on Git versions without config hooks.
hook=$(git config --get hook.strip-cursor-trailer.command)
filter_message() { sh -c "$hook \"\$@\"" sh "$1"; }
mkdir "$TMP/messages" "$TMP/bin"
file="$TMP/messages/commit message"
printf 'subject\nMade-with: Cursor\n' > "$file"
echo keep > "$file.tmp"
if filter_message "$file" && [ "$(cat "$file")" = subject ] && grep -qsx keep "$file.tmp"; then
  pass "GIT-02: filters a message without overwriting its neighbour"
else
  fail "GIT-02: filters a message without overwriting its neighbour"
fi

# macOS sed rejects a byte that is not valid UTF-8 unless it runs in the C locale.
# This suite starts without a locale, so set the one a terminal has.
printf 'caf\351\n' > "$TMP/latin1"
printf 'caf\351\nMade-with: Cursor\n' > "$file"
if (LC_ALL=en_US.UTF-8; export LC_ALL; filter_message "$file") && cmp -s "$file" "$TMP/latin1"; then
  pass "hook: strips the trailer and keeps a byte that is not UTF-8"
else
  fail "hook: strips the trailer and keeps a byte that is not UTF-8"
fi

# Fail after producing some output. No incomplete message may be published.
printf '%s\n' '#!/bin/sh' 'echo partial' 'exit 1' > "$TMP/bin/sed"
chmod +x "$TMP/bin/sed"
printf 'subject\nMade-with: Cursor\n' > "$file"
cp "$file" "$TMP/original"
echo keep > "$file.tmp"
if (PATH="$TMP/bin:$PATH"; filter_message "$file"); then
  fail "hook: failed filter returned success"
elif cmp -s "$file" "$TMP/original" && grep -qx keep "$file.tmp" &&
  [ "$(find "$TMP/messages" -type f | wc -l)" -eq 2 ]; then
  pass "hook: failed filter preserves both files and cleans up"
else
  fail "hook: failed filter changed a file or left partial output"
fi

if ! git -c hook.probe.event=commit-msg -c hook.probe.command=true hook list commit-msg 2>/dev/null | grep -qx probe; then
  echo "skip git $(git --version | sed 's/^git version //') runs no hooks set in config (needs 2.54 or later)"
  [ "$fails" -eq 0 ] || exit 1
  exit 0
fi

# message <description> <expected body> <commit message>
message() {
  git commit -q --allow-empty -F - <<EOF
$3
EOF
  got=$(git log -1 --format=%B)
  if [ "$got" = "$2" ]; then
    pass "$1"
  else
    fail "$1"
    printf '     got:\n%s\n     expected:\n%s\n' "$(printf '%s\n' "$got" | sed 's/^/     |/')" \
      "$(printf '%s\n' "$2" | sed 's/^/     |/')"
  fi
}

message "strips Co-authored-by: Cursor" 'git: test' 'git: test

Co-authored-by: Cursor <cursoragent@cursor.com>'

message "strips Made-with: Cursor" 'git: test' 'git: test

Made-with: Cursor'

message "strips the trailer in any case and keeps the body" 'git: test

Why.' 'git: test

Why.

Co-Authored-By: Cursor Agent <cursoragent@cursor.com>
made-with: Cursor'

message "keeps other trailers" 'git: test

Co-authored-by: Ada <ada@example.com>
Signed-off-by: Ada <ada@example.com>' 'git: test

Co-authored-by: Ada <ada@example.com>
Signed-off-by: Ada <ada@example.com>
Co-authored-by: Cursor <cursoragent@cursor.com>'

printf '%s\n' '#!/bin/sh' 'touch repo-hook-ran' > .git/hooks/commit-msg
chmod +x .git/hooks/commit-msg
message "strips the trailer when the repo has its own commit-msg hook" 'git: test' 'git: test

Co-authored-by: Cursor <cursoragent@cursor.com>'
if [ -f repo-hook-ran ]; then pass "the repo's own commit-msg hook still runs"; else fail "the repo's own commit-msg hook still runs"; fi

[ "$fails" -eq 0 ] || exit 1
