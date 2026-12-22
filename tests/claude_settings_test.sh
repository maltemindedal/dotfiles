#!/bin/sh
# Tests for claude/settings.json, the live Claude Code settings on the owner's Mac.
# Permission paths use gitignore syntax, so git evaluates the deny rules against
# paths in a scratch directory that stands in for the home. Needs git and jq.
#
#   sh tests/claude_settings_test.sh
# shellcheck disable=SC2016  # jq and sed programs hold literal $ on purpose
set -eu
# Keep direct runs away from a calling hook's repository.
if [ "${1:-}" != isolated ]; then
  exec env -i PATH="$PATH" sh "$0" isolated
fi

REPO="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
SETTINGS="$REPO/claude/settings.json"
if ! command -v jq >/dev/null; then
  echo "skip claude settings: needs jq"
  exit 0
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fails=0

pass() { printf 'ok   %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; fails=$((fails + 1)); }

# --- Agents may edit worktrees but not the linked files of the live checkout ---
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
git init -q "$TMP/home"
# A ~/ or // rule is anchored. A bare Edit matches every path.
jq -r '.permissions.deny // [] | .[] | select(test("^Edit($|\\()"))
  | if . == "Edit" then "**" else .[5:-1] | sub("^(~|/)/"; "/") end' "$SETTINGS" > "$TMP/home/.gitignore"
denied() { git -C "$TMP/home" check-ignore -q --no-index "$1"; }

CHECKOUT=Developer/dotfiles
SOURCES=$(sed -n '/^links() {/,/^}/s/^[[:space:]]*link[[:space:]]\{1,\}\([^[:space:]]*\).*/\1/p' "$REPO/install.sh" | sort -u)
open=
for source in $SOURCES; do
  # A new file beside a linked one is covered as well.
  case $source in */*) other=${source%%/*}/new ;; *) other=$source ;; esac
  for path in "$source" "$other"; do
    denied "$CHECKOUT/$path" || open="$open $path"
  done
done
if [ -z "$SOURCES" ]; then fail "deny: every linked source: found no links in install.sh"
elif [ -n "$open" ]; then fail "deny: agents can edit linked sources in the live checkout; add an Edit rule for:$open"
else pass "deny: agents cannot edit any linked source in the live checkout"; fi

# A ~/ rule has no exceptions, so one that covers these would block every worktree.
blocked=
for path in "$CHECKOUT/" "$CHECKOUT/.claude/" "$CHECKOUT/.claude/worktrees/task/new"; do
  if denied "$path"; then blocked="$blocked $path"; fi
done
for source in $SOURCES; do
  path=$CHECKOUT/.claude/worktrees/task/$source
  if denied "$path"; then blocked="$blocked $path"; fi
done
if [ -n "$blocked" ]; then fail "deny: a rule blocks the checkout root or its worktrees:$blocked"
else pass "deny: the checkout root and its worktrees stay editable"; fi

# --- Saved effort levels ---
# Levels are saved per exact model ID, so the opus alias needs an entry for each new model.
if jq -e '.modelSettings["claude-opus-5-6"].effortLevel == "high"' "$SETTINGS" >/dev/null; then
  pass "effort: claude-opus-5-6, the current opus alias, runs at high"
else
  fail "effort: claude-opus-5-6, the current opus alias, runs at high"
fi

# --- No leftovers ---
if jq -e '(.extraKnownMarketplaces // {}) == {} or (.enabledPlugins // {}) != {}' "$SETTINGS" >/dev/null; then
  pass "plugins: registers no marketplace while no plugin is enabled"
else
  fail "plugins: registers no marketplace while no plugin is enabled"
fi
if jq -e 'has("feedbackDrafts") | not' "$SETTINGS" >/dev/null; then
  pass "settings: leaves out feedbackDrafts, which Claude Code removed"
else
  fail "settings: leaves out feedbackDrafts, which Claude Code removed"
fi

echo
if [ "$fails" -eq 0 ]; then echo "all claude settings tests passed"; else echo "$fails claude settings test(s) failed"; exit 1; fi
