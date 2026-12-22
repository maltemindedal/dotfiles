#!/bin/sh
# Checks the GitHub Actions workflows without a YAML parser: actions pinned to
# commits, a read-only token, and the strict gate command from AGENTS.md. Each
# check also runs on changed copies of the workflow to prove it can fail.
#
#   sh tests/workflow_test.sh
set -eu

CDPATH='' cd -- "$(dirname -- "$0")/.."
WORKFLOW=.github/workflows/verify.yml
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fails=0

pass() { printf 'ok   %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; fails=$((fails + 1)); }
check() { # check <description> <command...>
  desc=$1; shift
  if "$@"; then pass "$desc"; else fail "$desc"; fi
}
code() { grep -v '^[[:space:]]*#' "$1"; }   # the file without comment lines

# pinned <file>: every action is owner/repo@<40 hex digits> # v<version>.
pinned() {
  ! code "$1" | grep -E "uses[\"']?[[:space:]]*:" |
    grep -Evq '^ *(- )?uses: [A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)+@[0-9a-f]{40} # v[0-9][0-9.]*$'
}
# read_only <file>: one permissions key, at the top level, granting only contents: read.
read_only() {
  [ "$(code "$1" | grep -c permissions)" -eq 1 ] &&
    [ "$(code "$1" | awk '/^permissions:/ { on = 1; print; next } /^[^ ]/ { on = 0 } on && NF')" = 'permissions:
  contents: read' ]
}
# strict <file>: one step runs the documented command, and its failure fails the job.
COMMAND=$(sed -n 's/^- For complete verification, run `\([^`]*\)`.*/\1/p' AGENTS.md)
strict() {
  [ -n "$COMMAND" ] && [ "$(code "$1" | grep -c 'verify\.sh')" -eq 1 ] &&
    [ "$(code "$1" | sed -n 's/^ *\(- \)\{0,1\}run: \(.*verify\.sh.*\)/\2/p')" = "$COMMAND" ] &&
    ! code "$1" | grep -q continue-on-error
}

# triggered <file>: the gate runs on macOS for every pull request and push to main. No condition or
# shell can bypass it, and tests/lint.sh gets the history it needs.
triggered() {
  [ "$(code "$1" | awk '/^on:/ { on = 1; print; next } /^[^ ]/ { on = 0 } on && NF')" = 'on:
  push:
    branches: [main]
  pull_request:
  workflow_dispatch:' ] &&
    code "$1" | grep -Eq '^    runs-on: macos-[0-9]+$' && ! code "$1" | grep -q 'shell:' &&
    code "$1" | grep -Eq '^ +fetch-depth: 0( |$)' &&
    [ "$(code "$1" | sed -n "s/^ *\(- \)\{0,1\}[\"']\{0,1\}if[\"']\{0,1\} *: *//p")" = '${{ !success() }}' ]
}

if [ ! -f "$WORKFLOW" ]; then
  fail "$WORKFLOW exists"
  exit 1
fi
for f in .github/workflows/*.yml .github/workflows/*.yaml; do
  [ -f "$f" ] || continue
  check "CI-01: $f pins every action to a commit with a version comment" pinned "$f"
  check "CI-01: $f grants its token only contents: read" read_only "$f"
done
check "CI-02: $WORKFLOW runs the strict command from AGENTS.md" strict "$WORKFLOW"
check "CI-02: $WORKFLOW runs it for every pull request and push to main" triggered "$WORKFLOW"

# rejects <description> <check> <sed script>: the check fails on the changed copy.
rejects() {
  sed "$3" "$WORKFLOW" > "$TMP/changed.yml"
  if cmp -s "$WORKFLOW" "$TMP/changed.yml"; then fail "rejects $1: the sed script changed nothing"
  elif "$2" "$TMP/changed.yml"; then fail "rejects $1"
  else pass "rejects $1"; fi
}
rejects "an action pinned to a tag" pinned 's/@[0-9a-f]\{40\}.*/@v7/'
rejects "a shortened commit" pinned 's/\(@[0-9a-f]\{12\}\)[0-9a-f]*/\1/'
rejects "a commit without its version" pinned 's/ # v[0-9.]*$//'
rejects "a write permission" read_only 's/contents: read/contents: write/'
rejects "an added write permission" read_only 's/^  contents: read$/&\
  issues: write/'
rejects "a write permission on the job" read_only 's/^    runs-on:.*/&\
    permissions: write-all/'
rejects "a missing permissions block" read_only '/^permissions:/,/^  contents:/d'
rejects "a command that allows skips" strict 's/VERIFY_STRICT=1 //'
rejects "a command that covers one step only" strict 's/verify\.sh all/verify.sh gate/'
rejects "a gate that cannot fail the job" strict 's/^    runs-on:.*/&\
    continue-on-error: true/'
rejects "a missing pull request trigger" triggered '/^  pull_request:/d'
rejects "a filter on pull requests" triggered 's/^  pull_request:/&\
    paths-ignore: ["**"]/'
rejects "a missing push trigger" triggered '/^  push:/,/^    branches:/d'
rejects "a quoted condition" triggered 's/^    runs-on:.*/&\
    "if": false/'
rejects "a trigger with a write token" triggered 's/^  pull_request:/&\
  pull_request_target:/'
rejects "a condition on the job" triggered 's/^    runs-on:.*/&\
    if: false/'
rejects "a shell that hides a failure" triggered 's/^    runs-on:.*/&\
    defaults: { run: { shell: "bash {0} || true" } }/'
rejects "an unsupported platform" triggered 's/macos-26/ubuntu-latest/'
rejects "a shallow checkout" triggered '/fetch-depth:/d'

echo
if [ "$fails" -eq 0 ]; then echo "all workflow tests passed"; else echo "$fails workflow test(s) failed"; exit 1; fi
