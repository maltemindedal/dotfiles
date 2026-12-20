#!/bin/sh
# github/sync-labels.sh must create missing labels, correct changed ones, leave
# matching and extra labels alone, and change nothing with --check. Each case
# runs the script with a stub gh that logs its calls. No network.
#
#   sh tests/sync_labels_test.sh
set -eu

REPO="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fails=0
TAB=$(printf '\t')

pass() { printf 'ok   %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; fails=$((fails + 1)); }
expect() { # expect <description> <got> <expected>
  if [ "$2" = "$3" ]; then pass "$1"; else
    fail "$1"
    printf '     got:\n%s\n     expected:\n%s\n' "$(printf '%s\n' "$2" | sed 's/^/     |/')" "$(printf '%s\n' "$3" | sed 's/^/     |/')"
  fi
}

if ! command -v python3 >/dev/null; then
  echo 'skip GitHub sync needs Python 3'
  exit 0
fi
mkdir "$TMP/bin"
cp "$REPO/tests/fixtures/gh" "$TMP/bin/gh"
chmod +x "$TMP/bin/gh"
for cmd in sh dirname python3; do ln -s "$(command -v "$cmd")" "$TMP/bin/$cmd"; done
export GH_HOST=github.com STUB_DIR="$TMP" TMPDIR="$TMP"
STUB_LOG="$TMP/log"
cp "$REPO/github/repo-settings.json" "$TMP/repo"
# The stub repo already has every label right, except one with a wrong colour and
# one missing, plus a label of its own.
CANON=$(grep -v '^#' "$REPO/github/labels.tsv")
FIRST=$(printf '%s\n' "$CANON" | sed -n 1p | cut -f1)
SECOND=$(printf '%s\n' "$CANON" | sed -n 2p | cut -f1)
drifted() {
  printf '%s\n' "$CANON" | sed -n "1s/${TAB}[0-9a-f]\{6\}${TAB}/${TAB}000000$TAB/p; 3,\$p"
  printf 'frontend\td4c5f9\tOnly this repo has it\n'
}
capture() {
  python3 -c 'import json, sys
print(json.dumps([dict(zip(("name","color","description"),line.rstrip("\n").split("\t"))) for line in sys.stdin]))' > "$TMP/labels"
}
run() { # run <args...>; sets out and code
  : > "$STUB_LOG"
  code=0
  out=$(PATH="$TMP/bin" sh "$REPO/github/sync-labels.sh" "$@" 2>&1) || code=$?
}

# --- labels.tsv is well formed ---
bad=$(printf '%s\n' "$CANON" | grep -vE "^[^${TAB}]+${TAB}[0-9a-f]{6}${TAB}[^${TAB}]+\$" || true)
expect "labels.tsv: every line is name, lowercase hex colour and description" "$bad" ""
expect "labels.tsv: no name appears twice" \
  "$(printf '%s\n' "$CANON" | cut -f1 | tr '[:upper:]' '[:lower:]' | sort | uniq -d)" ""

GUIDE="$REPO/docs/guides/github-labels.md"
expect "github-labels guide: its table lists every label in labels.tsv, in order" \
  "$(sed -n 's/^| `\([^`]*\)` | .*/\1/p' "$GUIDE")" "$(printf '%s\n' "$CANON" | cut -f1)"

# --- --check reports and changes nothing ---
drifted | capture
run --check me/one
expect "--check exits 1 when a repo differs" "$code" 1
expect "--check lists the changed and the missing label" "$out" "DIFF me/one
     update $FIRST
     create $SECOND"
expect "--check creates no labels" "$(cat "$STUB_LOG")" ""

run me/one
expect "read-only default" "$code" 1
expect "default makes no writes" "$(cat "$STUB_LOG")" ""
run --apply me/one
expect "sync exits 0" "$code" 0
expect "only changed and missing labels" "$(cut -d' ' -f1-2 "$STUB_LOG")" "PATCH repos/me/one/labels/$FIRST
POST repos/me/one/labels"
expect "creates expected label" "$(tail -1 "$STUB_LOG" | grep -c "$SECOND")" 1
run --apply me/one
expect "repeat has no drift" "$code" 0
expect "repeat makes no writes" "$(cat "$STUB_LOG")" ""
expect "sync leaves a repo's own labels alone" "$(grep -c frontend "$TMP/labels")" 1

# --- a repo that matches is left alone ---
{ printf '%s\n' "$CANON"; printf 'frontend\td4c5f9\tOnly this repo has it\n'; } | capture
run --check me/one
expect "--check exits 0 when every label matches" "$code" 0
expect "--check prints ok for a matching repo" "$out" "ok   me/one"
run
expect "no arguments: checks every repo gh api lists" "$out" "ok   me/one
ok   me/two"
run someone
expect "OWNER: syncs that owner's repos" "$out" "ok   someone/repo"
expect "a matching repo gets no label calls" "$(cat "$STUB_LOG")" ""

# Two pending updates can still look identical after another writer intervenes.
for mode in concurrent switch; do
  { drifted; printf '%s\t123456\tpending\n' "$SECOND"; } | capture
  STUB_MODE=$mode run --apply me/one
  unset STUB_MODE
  expect "REMOTE-03: stop on $mode" "$code" 1
  expect "REMOTE-03: no second label write" "$(cut -d' ' -f1-2 "$STUB_LOG")" "PATCH repos/me/one/labels/$FIRST"
  if [ "$mode" = concurrent ]; then
    expect "REMOTE-03: preserve the concurrent label edit" "$(grep -c 'concurrent edit' "$TMP/labels")" 1
  fi
done

# --- failures ---
for mode in duplicate-key zero-id missing-login bad-colour; do
  drifted | capture
  STUB_MODE=$mode run --apply me/one
  unset STUB_MODE
  expect "REMOTE-02: $mode fails" "$code" 1
  expect "REMOTE-02: $mode makes no writes" "$(cat "$STUB_LOG")" ""
done
drifted | capture
STUB_MODE=fail run --apply me/one
unset STUB_MODE
expect "a failed label change exits 1" "$code" 1
case $out in *"FAIL me/one"*) pass "a failed label change prints FAIL" ;; *) fail "a failed label change prints FAIL: $out" ;; esac
run --apply
expect "reject fleet write" "$code" 2
run --apply me
expect "reject owner write" "$code" 2
run --apply me/one me/two
expect "reject multiple writes" "$code" 2
run me/one/extra
expect "a malformed argument exits 2" "$code" 2
expect "a malformed argument makes no gh call" "$(cat "$STUB_LOG")" ""

echo
if [ "$fails" -eq 0 ]; then echo "all sync-labels tests passed"; else echo "$fails sync-labels test(s) failed"; exit 1; fi
