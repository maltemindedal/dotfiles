#!/bin/sh
# Tests for .agents/skills/verify-dotfiles/scripts/verify.sh. A stub shellcheck on
# PATH fails on any file argument that does not exist, so the cases check which
# files verify.sh hands to shellcheck without needing shellcheck. Needs bash.
#
#   sh tests/verify_test.sh
set -eu
# Keep direct runs from initialising or committing in a calling hook's repo.
if [ "${1:-}" != isolated ]; then
  exec env -i PATH="$PATH" sh "$0" isolated
fi

REPO="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP"
fails=0

pass() { printf 'ok   %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; fails=$((fails + 1)); }

if ! command -v bash >/dev/null; then
  pass "verify.sh: skipped, no bash"
  exit 0
fi

mkdir "$TMP/bin"
cat > "$TMP/bin/shellcheck" <<'EOF'
#!/bin/sh
while [ $# -gt 0 ]; do
  case $1 in
    -S) shift ;;
    -*) ;;
    *) [ -f "$1" ] || { echo "$1: does not exist" >&2; exit 2; } ;;
  esac
  shift
done
EOF
chmod +x "$TMP/bin/shellcheck"

# From each subdirectory, run verify.sh lint by a relative path, as a contributor does.
for dir in tests shell docs; do
  rel=../.agents/skills/verify-dotfiles/scripts/verify.sh
  if (cd "$REPO/$dir" && env -i HOME="$TMP" PATH="$TMP/bin:/usr/bin:/bin" \
    DOTFILES_VERIFY_ARTIFACTS="$TMP/art-$dir" bash "$rel" lint) > "$TMP/out" 2>&1; then
    pass "verify.sh lint: passes when run from $dir/"
  else
    fail "verify.sh lint: passes when run from $dir/ (resolve paths before cd): $(grep -h . "$TMP/art-$dir"/lint.stderr 2>/dev/null | head -1)"
  fi
done

# Force identical timestamps, even if the two invocations straddle a second.
printf '%s\n' '#!/bin/sh' 'echo 20260101-000000' > "$TMP/bin/date"
chmod +x "$TMP/bin/date"
verify="$REPO/.agents/skills/verify-dotfiles/scripts/verify.sh"
run_lint() {
  env -i HOME="$TMP" PATH="$TMP/bin:/usr/bin:/bin" DOTFILES_VERIFY_ROOT="$TMP/runs" bash "$verify" lint
}
run_lint > "$TMP/first" &
first=$!
run_lint > "$TMP/second" &
second=$!
wait "$first"
wait "$second"
set -- "$TMP/runs"/*
if [ "$#" -eq 2 ] && [ -f "$1/lint.exit" ] && [ -f "$2/lint.exit" ]; then
  pass "verify.sh: concurrent runs have separate evidence"
else
  fail "verify.sh: concurrent runs have separate evidence"
fi
# Use the same clean environment for both reads. The user's global ignore
# file may hide files such as .DS_Store in the live checkout.
env -i HOME="$TMP" PATH="$TMP/bin:/usr/bin:/bin" git -C "$REPO" \
  --no-optional-locks status --porcelain=v2 --branch > "$TMP/status"
if cmp -s "$TMP/status" "$TMP/art-tests/status.txt"; then
  pass "verify.sh: records commit, branch and working tree state"
else
  fail "verify.sh: records commit, branch and working tree state"
fi

# Repeated names must keep earlier evidence intact, even with a permissive umask.
named_lint() (
  umask 000
  env -i HOME="$TMP" PATH="$TMP/bin:/usr/bin:/bin" DOTFILES_VERIFY_ROOT="$TMP/named" \
    "$@" bash "$verify" lint
)
if named_lint DOTFILES_VERIFY_RUN=review > "$TMP/named.out" &&
  [ "$(find "$TMP/named/review" -type d -perm 0700)" = "$TMP/named/review" ] &&
  [ "$(find "$TMP/named/review" -type f ! -perm 0600)" = "" ]; then
  pass "verify.sh: private evidence under a permissive umask"
else
  fail "verify.sh: private evidence under a permissive umask"
fi
mkdir "$TMP/reuse"
echo original > "$TMP/reuse/lint.exit"
echo keep > "$TMP/previous"
ln -s "$TMP/previous" "$TMP/reuse/status.txt"
named_lint DOTFILES_VERIFY_ARTIFACTS="$TMP/reuse" > "$TMP/retry.out"
retry=$(sed -n 's/^artifacts: //p' "$TMP/retry.out")
if grep -qx original "$TMP/reuse/lint.exit" && grep -qx keep "$TMP/previous" &&
  [ -n "$retry" ] && grep -qx 0 "$retry/lint.exit" && [ -s "$retry/status.txt" ]; then
  pass "verify.sh: a retry records new evidence without overwriting prior files"
else
  fail "verify.sh: a retry records new evidence without overwriting prior files"
fi
ln -s "$TMP/reuse" "$TMP/linked"
if named_lint DOTFILES_VERIFY_ARTIFACTS="$TMP/linked/" > "$TMP/link.out" 2>&1 ||
  named_lint DOTFILES_VERIFY_ROOT="$TMP/linked" > "$TMP/root.out" 2>&1 ||
  named_lint DOTFILES_VERIFY_RUN=../escaped > "$TMP/escape.out" 2>&1 || [ -e "$TMP/escaped" ]; then
  fail "verify.sh: rejects linked destinations and escaping run names"
else
  pass "verify.sh: rejects linked destinations and escaping run names"
fi

# Use the real gate with two skipped cases, without nesting this test suite.
fixture="$TMP/fixture"
mkdir -p "$fixture/tests" "$fixture/shell" "$fixture/git"
git init -q "$fixture"
cp "$verify" "$fixture/verify.sh"
cp "$REPO/tests/check.sh" "$fixture/tests/"
touch "$fixture/shell/.zshrc" "$fixture/shell/.zprofile" "$fixture/git/.gitconfig" \
  "$fixture/git/.gitconfig.windows" "$fixture/tests/lint.sh"
printf '%s\n' 'echo "skip missing jq"' 'echo "ok   optional: skipped, missing tool"' > "$fixture/tests/example_test.sh"
fixture_verify() { # step [strict mode [PATH]]
  env -i HOME="$TMP" PATH="${3:-$TMP/bin:/usr/bin:/bin}" ${2+"VERIFY_STRICT=$2"} \
    DOTFILES_VERIFY_ARTIFACTS="$TMP/art-$1${2:+-$2}" bash "$fixture/verify.sh" "$1" > "$TMP/$1.out" 2>&1
}
# The verifier must select the checkout that contains the script.
caller="$TMP/caller"
git init -q -b test/caller "$caller"
mkdir "$caller/tests"
echo 'echo wrong-checkout > ran' > "$caller/tests/check.sh"
if env -i HOME="$TMP" PATH="$TMP/bin:/usr/bin:/bin" GIT_DIR="$caller/.git" \
  GIT_WORK_TREE="$caller" GIT_INDEX_FILE="$caller/.git/index" \
  DOTFILES_VERIFY_ARTIFACTS="$TMP/art-hook" bash "$fixture/verify.sh" gate > "$TMP/hook.out" 2>&1 &&
  [ ! -e "$caller/ran" ] && grep -q 'missing jq' "$TMP/hook.out"; then
  pass "VERIFY-01: verifier ignores the calling hook's checkout and index"
else
  fail "VERIFY-01: verifier used the calling hook's checkout or index"
fi

if fixture_verify gate && grep -q '^RESULT: PASS with SKIP (gate)' "$TMP/gate.out" &&
  grep -q 'missing jq' "$TMP/gate.out" && grep -q 'optional: missing tool' "$TMP/gate.out"; then
  pass "verify.sh: reports each skipped case in a successful gate"
else
  fail "verify.sh: reports each skipped case in a successful gate"
fi
rc=0
fixture_verify gate 1 || rc=$?
if [ "$rc" -ne 1 ] || ! grep -q '^RESULT: INCOMPLETE (gate).*VERIFY_STRICT=1' "$TMP/gate.out" ||
  ! grep -q 'missing jq' "$TMP/art-gate-1/gate.skip" ||
  ! grep -q 'optional: missing tool' "$TMP/art-gate-1/gate.skip"; then
  fail "VERIFY-02: strict gate rejects skips and keeps both reasons"
else
  pass "VERIFY-02: strict gate rejects skips and keeps both reasons"
fi
rc=0
fixture_verify gate yes || rc=$?
if [ "$rc" -eq 2 ] && grep -q 'Usage: .*VERIFY_STRICT' "$TMP/gate.out" && [ ! -e "$TMP/art-gate-yes" ]; then
  pass "verify.sh: invalid strict mode shows usage before running checks"
else
  fail "verify.sh: invalid strict mode shows usage before running checks"
fi
echo 'echo "NOTE preset differs"' > "$fixture/tests/example_test.sh"
if fixture_verify gate 1 && grep -qx '  NOTE preset differs' "$TMP/gate.out" &&
  grep -qx 'RESULT: PASS (gate)' "$TMP/gate.out"; then
  pass "verify.sh: surfaces notes without counting them as skips"
else
  fail "verify.sh: surfaces notes without counting them as skips"
fi
echo 'echo "skip missing jq"' >> "$fixture/tests/example_test.sh"
echo 'exit 1' > "$fixture/tests/bad_test.sh"
for strict in 0 1; do
  if fixture_verify gate "$strict" || ! grep -qx 'RESULT: FAIL (gate)' "$TMP/gate.out" ||
    ! grep -q 'SKIP missing jq' "$TMP/gate.out"; then
    fail "verify.sh: a failing suite takes precedence over skips (strict=$strict)"
  else
    pass "verify.sh: a failing suite takes precedence over skips (strict=$strict)"
  fi
done

# Exclude optional tools even on a fully equipped host.
mkdir "$TMP/minimal"
for tool in bash git dirname basename mkdir; do
  ln -s "$(command -v "$tool")" "$TMP/minimal/$tool"
done
for step in lint pwsh; do
  if fixture_verify "$step" 0 "$TMP/minimal" && grep -q "^RESULT: PASS with SKIP ($step)" "$TMP/$step.out" &&
    ! fixture_verify "$step" 1 "$TMP/minimal" && grep -q "^RESULT: INCOMPLETE ($step).*VERIFY_STRICT=1" "$TMP/$step.out" &&
    grep -q "^$step: .*not installed" "$TMP/art-$step-1/$step.skip"; then
    pass "verify.sh: only strict mode rejects a missing tool for $step"
  else
    fail "verify.sh: only strict mode rejects a missing tool for $step"
  fi
done

printf '%s\n' '#!/bin/sh' 'echo 0' 'exit 42' > "$TMP/bin/pwsh"
chmod +x "$TMP/bin/pwsh"
if fixture_verify pwsh || ! grep -qx 42 "$TMP/art-pwsh/pwsh.exit" ||
  ! grep -qx 'RESULT: FAIL (pwsh)' "$TMP/pwsh.out"; then
  fail "verify.sh: rejects a failed PowerShell process even if it printed zero"
else
  pass "verify.sh: rejects a failed PowerShell process even if it printed zero"
fi
printf '%s\n' '#!/bin/sh' 'echo 1' > "$TMP/bin/pwsh"
if fixture_verify pwsh; then fail "verify.sh: ignores parse errors"; else pass "verify.sh: rejects parse errors"; fi
printf '%s\n' '#!/bin/sh' 'echo 0' > "$TMP/bin/pwsh"
if fixture_verify pwsh && grep -qx 'RESULT: PASS (pwsh)' "$TMP/pwsh.out"; then
  pass "verify.sh: accepts a successful parse"
else
  fail "verify.sh: accepts a successful parse"
fi

echo
if [ "$fails" -eq 0 ]; then echo "all verify.sh tests passed"; else echo "$fails verify.sh test(s) failed"; exit 1; fi
