#!/bin/sh
# github/sync-settings.sh must create a missing ruleset, rewrite one that
# differs, set repo settings that differ, leave matching repos and other
# rulesets alone, skip the ruleset where the plan has none, and change nothing
# with --check. Each case runs the script with a stub gh that logs its writes.
# No network. Needs jq, like the script.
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

mkdir "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/bin/sh
case "$1 $2" in
  "api --paginate") printf 'me/one\nme/two\n'; exit ;;
  "repo list") printf '%s/repo\n' "$3"; exit ;;
  "api -X")
    printf '%s %s %s\n' "$3" "$4" "$(jq -c . "$6")" >> "$STUB_LOG"
    exit "${STUB_WRITE_FAILS:-0}" ;;
esac
case "$1 $2" in
  "api "*/rulesets/*) cat "$STUB_RULESET" ;;
  "api "*/rulesets*)
    if [ -n "${STUB_NO_PLAN-}" ]; then
      echo '{"message":"Upgrade to GitHub Pro or make this repository public to enable this feature.","status":"403"}'
      exit 1
    fi
    cat "$STUB_LIST" ;;
  "api repos/"*) cat "$STUB_REPO" ;;
  *) echo "unexpected gh call: $*" >&2; exit 9 ;;
esac
STUB
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH" STUB_LOG="$TMP/log" STUB_REPO="$TMP/repo" STUB_LIST="$TMP/list" STUB_RULESET="$TMP/ruleset"

RULESET="$REPO/github/ruleset.json"
NAME=$(jq -r .name "$RULESET")
run() { # run <args...>; sets out and code
  : > "$STUB_LOG"
  code=0
  out=$(sh "$REPO/github/sync-settings.sh" "$@" 2>&1) || code=$?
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
expect "no arguments: syncs every repo gh api lists" "$out" "ok   me/one
ok   me/two"
run someone
expect "OWNER: syncs that owner's repos" "$out" "ok   someone/repo"
expect "a matching repo gets no writes" "$(cat "$STUB_LOG")" ""

# --- drift: a setting off and the ruleset changed ---
matching
jq '.delete_branch_on_merge = false' "$STUB_REPO" > "$TMP/x" && mv "$TMP/x" "$STUB_REPO"
jq '.bypass_actors = [{actor_id: 5, actor_type: "RepositoryRole", bypass_mode: "always"}]' "$STUB_RULESET" > "$TMP/x" && mv "$TMP/x" "$STUB_RULESET"
run --check me/one
expect "--check exits 1 when the repo differs" "$code" 1
expect "--check lists the setting and the ruleset" "$out" "DIFF me/one
     set delete_branch_on_merge
     update ruleset $NAME"
expect "--check makes no writes" "$(cat "$STUB_LOG")" ""
run me/one
expect "sync exits 0" "$code" 0
expect "sync patches the settings and puts the ruleset by its id, nothing else" "$(cut -d' ' -f1-2 "$STUB_LOG")" "PATCH repos/me/one
PUT repos/me/one/rulesets/42"
expect "sync sends the canonical ruleset" "$(sed -n 2p "$STUB_LOG" | cut -d' ' -f3- | jq -S -c .)" "$(jq -S -c . "$RULESET")"

# --- a missing ruleset is created ---
matching
echo '[{"id": 7, "name": "Release tags", "source_type": "Repository"}]' > "$STUB_LIST"
run me/one
expect "a missing ruleset is created" "$out" "sync me/one
     create ruleset $NAME"
expect "creating posts to the repo's rulesets" "$(cut -d' ' -f1-2 "$STUB_LOG")" "POST repos/me/one/rulesets"

# --- a plan without rulesets ---
matching
STUB_NO_PLAN=1 run --check me/one
unset STUB_NO_PLAN # a prefix assignment to a function call outlives it in sh
expect "no rulesets on the plan: exits 0 and says why" "$code $out" "0 ok   me/one
     no ruleset: GitHub has none for private repos on a free plan"

# --- failures ---
matching
echo '[]' > "$STUB_LIST"
STUB_WRITE_FAILS=1 run me/one
expect "a failed write exits 1" "$code" 1
case $out in "FAIL me/one"*) pass "a failed write prints FAIL" ;; *) fail "a failed write prints FAIL: $out" ;; esac
run me/one/extra
expect "a malformed argument exits 2" "$code" 2
expect "a malformed argument makes no gh call" "$(cat "$STUB_LOG")" ""

echo
if [ "$fails" -eq 0 ]; then echo "all sync-settings tests passed"; else echo "$fails sync-settings test(s) failed"; exit 1; fi
