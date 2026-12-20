#!/bin/sh
# Exercise the gate in a tiny fixture, without recursively running real suites.
set -eu
REPO="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/repo/tests" "$TMP/bin"
cp "$REPO/tests/check.sh" "$TMP/repo/tests/check.sh"
printf '#!/bin/sh\nexit 0\n' > "$TMP/bin/zsh"
cat > "$TMP/bin/git" <<'STUB'
#!/bin/sh
if [ "$*" = "rev-parse --local-env-vars" ]; then
  printf '%s\n' GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
fi
STUB
chmod +x "$TMP/bin/"*
printf 'exit 0\n' > "$TMP/repo/tests/lint.sh"
cat > "$TMP/repo/tests/a_test.sh" <<'CASE'
# When probing concurrency, the next suite must run before this one finishes.
if [ "${PROBE:-0}" = 1 ]; then
  n=0
  while [ ! -f tests/started ]; do
    n=$((n + 1))
    [ "$n" -lt 50 ] || { echo 'next suite never started' >&2; exit 1; }
    sleep 0.1
  done
elif [ "${PROBE:-0}" = serial ]; then
  sleep 0.2
  [ ! -f tests/started ] || exit 1
fi
echo 'ok   hidden passing case'
printf 'ok   \377hidden\n'
echo 'NOTE optional preset differs'
echo 'skip optional case'
echo 'ok   optional tool: skipped, missing'
CASE
printf 'touch tests/started\n' > "$TMP/repo/tests/b_test.sh"
fails=0
check() {
  if "$@"; then printf 'ok   %s\n' "$*"; else printf 'FAIL %s\n' "$*"; fails=$((fails + 1)); fi
}
run_gate() {
  rm -f "$TMP/repo/tests/started"
  # A different working directory also checks the runner's root resolution.
  (cd "$TMP" && env PATH="$TMP/bin:/usr/bin:/bin" DOTFILES_TEST_JOBS="$1" PROBE="$2" \
    sh "$TMP/repo/tests/check.sh") > "$TMP/out" 2>&1
}
# Simulate a parent hook that supplies its own worktree and index.
cat > "$TMP/repo/tests/context_test.sh" <<'CASE'
test -z "${GIT_DIR-}${GIT_WORK_TREE-}${GIT_INDEX_FILE-}"
CASE
hook_gate() (
  export GIT_DIR="$TMP/caller/.git" GIT_WORK_TREE="$TMP/caller" GIT_INDEX_FILE="$TMP/caller/index"
  run_gate 1 0
)
check hook_gate
check run_gate "" 1
check run_gate 2 1
check run_gate 4 1
cp "$TMP/out" "$TMP/parallel"
check run_gate 1 serial
check cmp "$TMP/parallel" "$TMP/out"
check grep -qx 'all checks passed' "$TMP/out"
check grep -qx '     NOTE optional preset differs' "$TMP/out"
check grep -qx '     skip optional case' "$TMP/out"
check grep -qx '     skip optional tool: missing' "$TMP/out"
if grep -q 'hidden passing case' "$TMP/out"; then fails=$((fails + 1)); echo 'FAIL passing output leaked'; fi

# A later successful command must not hide an explicit case failure.
printf '%s\n' 'echo "FAIL first assertion"' 'echo "ok   later assertion"' > "$TMP/repo/tests/a_test.sh"
if run_gate 2 0; then
  echo 'FAIL ignored a reported failure in a zero-exit suite'; fails=$((fails + 1))
else
  check test "$?" -eq 1
  check grep -qx '     FAIL first assertion' "$TMP/out"
  check grep -qx '1 check(s) failed' "$TMP/out"
fi

printf 'echo "ok   hidden passing case"\necho "failure detail" >&2\nexit 1\n' > "$TMP/repo/tests/a_test.sh"
printf 'exit 1\n' > "$TMP/repo/tests/b_test.sh"
if run_gate 4 0; then
  echo 'FAIL failing suites returned success'; fails=$((fails + 1))
else
  check test "$?" -eq 1
fi
check grep -qx '     failure detail' "$TMP/out"
check grep -qx 'FAIL sh tests/a_test.sh' "$TMP/out"
check grep -qx 'FAIL sh tests/b_test.sh' "$TMP/out"
check grep -qx 'ok   sh tests/lint.sh' "$TMP/out"
check grep -qx '2 check(s) failed' "$TMP/out"
if grep -q 'hidden passing case' "$TMP/out"; then fails=$((fails + 1)); echo 'FAIL passing case in failure output'; fi
for jobs in 0 -1 invalid 17; do
  if run_gate "$jobs" 0; then
    echo "FAIL accepted invalid job count $jobs"; fails=$((fails + 1))
  else
    check test "$?" -eq 2
  fi
done
# A failed preset command can emit valid-looking partial output.
printf '%s\n' '#!/bin/sh' 'cat tests/fixtures/starship-plain-text-symbols.toml' 'exit 1' > "$TMP/bin/starship"
chmod +x "$TMP/bin/starship"
PATH="$TMP/bin:/usr/bin:/bin" sh "$REPO/tests/starship_test.sh" > "$TMP/preset"
check grep -q '^skip .*starship preset' "$TMP/preset"

[ "$fails" -eq 0 ]
