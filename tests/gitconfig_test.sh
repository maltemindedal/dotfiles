#!/bin/sh
# The commit-msg hook in git/.gitconfig strips Cursor's attribution trailers and
# keeps every other line. Each case commits in a fresh repo with git/.gitconfig as
# the global config, signing off and no ~/.gitconfig.local. Needs Git 2.54 or
# later for hooks set in config; skips on older Git.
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

if ! git -c hook.probe.event=commit-msg -c hook.probe.command=true hook list commit-msg 2>/dev/null | grep -qx probe; then
  echo "skip git $(git --version | sed 's/^git version //') runs no hooks set in config (needs 2.54 or later)"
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
