#!/bin/sh
# github/sync-settings.sh must create a missing ruleset, rewrite one that
# differs, set repo settings that differ, leave matching repos and other
# rulesets alone, report missing ruleset access, and change nothing
# with --check. Each case runs the script with a stub gh that logs its writes.
# No network. Uses jq for fixture data.
#
#   sh tests/sync_settings_test.sh
set -eu

REPO="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
if ! command -v jq >/dev/null; then
  echo "skip jq not on PATH, sync-settings not tested"
  exit 0
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fails=0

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
STUB_REPO="$TMP/repo" STUB_RULESET="$TMP/rule" STUB_LIST="$TMP/list"
RULESET="$REPO/github/ruleset.json"
NAME=$(jq -r .name "$RULESET")
run() { # run <args...>; sets out and code
  : > "$STUB_LOG"
  code=0
  out=$(PATH="$TMP/bin" sh "$REPO/github/sync-settings.sh" "$@" 2>&1) || code=$?
}
# matching: the repo has every setting and the ruleset as GitHub returns it, with
# the fields GitHub adds, the rules in another order, and a ruleset of its own.
matching() {
  jq '. + {full_name: "me/one", allow_merge_commit: true}' "$REPO/github/repo-settings.json" > "$STUB_REPO"
  jq -n --arg name "$NAME" '[
    {id: 7, name: "Release tags", source_type: "Repository"},
    {id: 1, name: "Org rule", source_type: "Organization"},
    {id: 42, name: $name, source_type: "Repository"}
  ]' > "$STUB_LIST"
  jq '. + {id: 42, source_type: "Repository", created_at: "2026-01-01T00:00:00Z"} | .rules |= reverse' "$RULESET" > "$STUB_RULESET"
}

# --- the canonical files are what GitHub accepts ---
expect "ruleset.json: has the fields the script compares" \
  "$(jq -r 'keys_unsorted | sort | join(" ")' "$RULESET")" "bypass_actors conditions enforcement name rules target"
expect "ruleset.json: protects the default branch" "$(jq -r '.conditions.ref_name.include | join(" ")' "$RULESET")" "~DEFAULT_BRANCH"
expect "repo-settings.json: is a flat object of settings" \
  "$(jq -r 'to_entries | map(select(.value | type == "object" or type == "array")) | length' "$REPO/github/repo-settings.json")" 0

GUIDE="$REPO/docs/guides/github-settings.md"
for rule in $(jq -r '.rules[].type' "$RULESET") $(jq -r 'keys[]' "$REPO/github/repo-settings.json"); do
  case $(cat "$GUIDE") in *"\`$rule\`"*) pass "github-settings guide: explains \`$rule\`" ;; *) fail "github-settings guide: explains \`$rule\`" ;; esac
done

# --- a matching repo is left alone ---
matching
run --check me/one
expect "--check exits 0 when the repo matches" "$code" 0
expect "--check prints ok for a matching repo" "$out" "ok   me/one"
run
expect "no arguments: checks every repo gh api lists" "$out" "ok   me/one
ok   me/two"
run someone
expect "OWNER: syncs that owner's repos" "$out" "ok   someone/repo"
expect "a matching repo gets no writes" "$(cat "$STUB_LOG")" ""

# Invalid discovery must not permit even the first settings PATCH.
for mode in duplicate-key zero-id missing-login duplicate-id; do
  matching
  echo '{"delete_branch_on_merge": false}' > "$STUB_REPO"
  STUB_MODE=$mode run --apply me/one
  unset STUB_MODE
  expect "REMOTE-01: $mode fails" "$code" 1
  expect "REMOTE-01: $mode makes no writes" "$(cat "$STUB_LOG")" ""
done

# Even a change that leaves the same PUT pending invalidates the recovery record.
for mode in concurrent switch; do
  matching
  echo '{"delete_branch_on_merge": false}' > "$STUB_REPO"
  jq '.rules = [.rules[0]]' "$STUB_RULESET" > "$TMP/x" && mv "$TMP/x" "$STUB_RULESET"
  STUB_MODE=$mode run --apply me/one
  unset STUB_MODE
  expect "REMOTE-04: stop on $mode" "$code" 1
  expect "REMOTE-04: no ruleset write" "$(cut -d' ' -f1-2 "$STUB_LOG")" "PATCH repos/me/one"
  if [ "$mode" = concurrent ]; then
    expect "REMOTE-04: leave intervening ruleset edit untouched" "$(jq -c .rules "$STUB_RULESET")" '[]'
  fi
done

# --- drift: a setting off and the ruleset changed ---
matching
jq '.delete_branch_on_merge = false' "$STUB_REPO" > "$TMP/x" && mv "$TMP/x" "$STUB_REPO"
jq '.rules = [.rules[0]]' "$STUB_RULESET" > "$TMP/x" && mv "$TMP/x" "$STUB_RULESET"
run me/one
expect "default check reports drift" "$code" 1
expect "default check makes no writes" "$(cat "$STUB_LOG")" ""
run --check me/one
expect "--check lists both changes" "$out" "DIFF me/one
     set delete_branch_on_merge
     update ruleset $NAME"
expect "--check makes no writes" "$(cat "$STUB_LOG")" ""
for mode in unavailable invalid partial changed; do
  STUB_MODE=$mode run --apply me/one
  unset STUB_MODE
  expect "REMOTE-01: $mode fails" "$code" 1
  expect "REMOTE-01: $mode makes no writes" "$(cat "$STUB_LOG")" ""
done
run --apply me/one
expect "approved sync succeeds" "$code" 0
expect "only planned settings and ruleset change" "$(cut -d' ' -f1-2 "$STUB_LOG")" "PATCH repos/me/one
PUT repos/me/one/rulesets/42"
expect "sync sends the canonical ruleset" "$(sed -n 2p "$STUB_LOG" | cut -d' ' -f3- | jq -S -c .)" "$(jq -S -c . "$RULESET")"
run --apply me/one
expect "rerun makes no writes" "$(cat "$STUB_LOG")" ""
matching
jq '.rules += [{"type":"required_signatures"}]' "$STUB_RULESET" > "$TMP/x" && mv "$TMP/x" "$STUB_RULESET"
run --apply me/one
expect "stronger policy is a conflict" "$code" 1
expect "stronger policy stays intact" "$(cat "$STUB_LOG")" ""
matching
jq '. + [.[-1]]' "$STUB_LIST" > "$TMP/x" && mv "$TMP/x" "$STUB_LIST"
run --apply me/one
expect "ambiguous name fails" "$code" 1
expect "ambiguous name makes no writes" "$(cat "$STUB_LOG")" ""
matching
echo '[]' > "$STUB_LIST"
for mode in fail stale lost-response; do
  STUB_MODE=$mode run --apply me/one
  unset STUB_MODE
  if [ "$mode" = lost-response ]; then want=0; else want=1; fi
  expect "verified result after $mode" "$code" "$want"
  expect "create once after $mode" "$(cut -d' ' -f1-2 "$STUB_LOG")" "POST repos/me/one/rulesets"
done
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
if [ "$fails" -eq 0 ]; then echo "all sync-settings tests passed"; else echo "$fails sync-settings test(s) failed"; exit 1; fi
