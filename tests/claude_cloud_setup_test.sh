#!/bin/sh
# Cloud setup copies the shared instructions without installing
# plugins or skills. Exercise zsh setup and attribution in an isolated home.
#
#   sh tests/claude_cloud_setup_test.sh
set -eu

REPO="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fails=0
BASH_BIN="$(command -v bash)"

pass() { printf 'ok   %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; fails=$((fails + 1)); }

BIN="$TMP/bin"
mkdir "$BIN"
for tool in cat mkdir tail sed mktemp cmp ln mv rm rmdir jq; do
  if command -v "$tool" > /dev/null 2>&1; then ln -s "$(command -v "$tool")" "$BIN/$tool"; fi
done

printf '%s\n' '#!/bin/sh' 'echo "$*" >> "$HOME/claude.log"' > "$BIN/claude"
chmod +x "$BIN/claude"

run_setup() { # run_setup <name>
  name="$1"
  home="$TMP/$name/home"
  mkdir -p "$home"
  if HOME="$home" PATH="$BIN" "$BASH_BIN" "$REPO/claude/cloud-setup.sh" > "$TMP/$name/out" 2>&1; then
    pass "$name: exits 0"
  else
    fail "$name: exits 0"
    sed 's/^/     |/' "$TMP/$name/out"
  fi
  if cmp -s "$REPO/agents/AGENTS.md" "$home/.claude/CLAUDE.md"; then
    pass "$name: copies the shared instructions"
  else
    fail "$name: copies the shared instructions"
  fi
}

expect_out() { # expect_out <name> <line>
  if grep -qxF "$2" "$TMP/$1/out"; then pass "$1: prints '$2'"; else
    fail "$1: prints '$2'"
    sed 's/^/     |/' "$TMP/$1/out"
  fi
}

run_setup works
expect_out works "zsh: apt-get not on PATH, skipping"

imports_ok=1
for f in $(sed -n 's|^@~/\.claude/||p' "$TMP/works/home/.claude/CLAUDE.md"); do
  [ -s "$TMP/works/home/.claude/$f" ] || imports_ok=0
done
if [ "$imports_ok" -eq 1 ]; then pass "works: every CLAUDE.md import is written"; else fail "works: every CLAUDE.md import is written"; fi

cp -R "$TMP/works/home/.claude" "$TMP/first-run"
HOME="$TMP/works/home" PATH="$BIN" "$BASH_BIN" "$REPO/claude/cloud-setup.sh" > /dev/null 2>&1
if diff -r "$TMP/first-run" "$TMP/works/home/.claude" > /dev/null; then pass "works: a second run changes nothing"; else fail "works: a second run changes nothing"; fi

if [ -e "$TMP/works/home/claude.log" ] || [ -e "$TMP/works/home/.claude/skills" ]; then
  fail "works: leaves plugin and skill installation to the user"
else
  pass "works: leaves plugin and skill installation to the user"
fi
if [ ! -e "$TMP/works/home/.claude/rules" ]; then
  pass "works: leaves Claude rules to the user"
else
  fail "works: leaves Claude rules to the user"
fi

stub_apt() { # stub_apt <exit code>
  printf '%s\n' '#!/bin/sh' "echo \"\${DEBIAN_FRONTEND:-} \$*\" >> \"\$HOME/apt.log\"" "exit $1" > "$BIN/apt-get"
  chmod +x "$BIN/apt-get"
}

unset DEBIAN_FRONTEND   # the stub logs it, to show the script sets it for the install
stub_apt 0
run_setup zsh-missing
expect_out zsh-missing "zsh: installed"
if [ "$(cat "$TMP/zsh-missing/home/apt.log")" = " update
noninteractive -o Dpkg::Options::=--force-confold install -y zsh" ]; then
  pass "zsh-missing: updates apt, then installs zsh without a conffile prompt"
else
  fail "zsh-missing: updates apt, then installs zsh without a conffile prompt"
fi

stub_apt 1
run_setup apt-fails
expect_out apt-fails "zsh: could not install, skipping:"

stub_apt 0
printf '%s\n' '#!/bin/sh' > "$BIN/zsh"
chmod +x "$BIN/zsh"
run_setup zsh-present
expect_out zsh-present "zsh: already installed"
if [ -e "$TMP/zsh-present/home/apt.log" ]; then fail "zsh-present: does not call apt-get"; else pass "zsh-present: does not call apt-get"; fi
rm -f "$BIN/zsh" "$BIN/apt-get"

expect_settings() { # expect_settings <name> <exact settings.json content>
  if [ "$(cat "$TMP/$1/home/.claude/settings.json" 2>/dev/null)" = "$2" ]; then pass "$1: settings.json is as expected"; else
    fail "$1: settings.json is as expected"
    sed 's/^/     |/' "$TMP/$1/home/.claude/settings.json" 2>/dev/null || true
  fi
}

if [ -x "$BIN/jq" ]; then
  expect_out works "settings: turned off commit and PR attribution in $TMP/works/home/.claude/settings.json"
  expect_settings works '{
  "attribution": {
    "commit": "",
    "pr": "",
    "sessionUrl": false
  },
  "includeCoAuthoredBy": false
}'

  mkdir -p "$TMP/merge/home/.claude"
  printf '%s\n' '{"model": "opus", "enabledPlugins": {"example@local": true}, "attribution": {"commit": "x"}, "includeCoAuthoredBy": true}' > "$TMP/merge/home/.claude/settings.json"
  run_setup merge
  expect_settings merge '{
  "model": "opus",
  "enabledPlugins": {
    "example@local": true
  },
  "attribution": {
    "commit": "",
    "pr": "",
    "sessionUrl": false
  },
  "includeCoAuthoredBy": false
}'

  # CLOUD-01: protect local files and unrelated fields on repeated setup.
  dir="$TMP/preserve/home/.claude"
  mkdir -p "$dir"
  echo 'local instructions' > "$dir/CLAUDE.md"
  echo '{"attribution":{"keep":true,"pr":"local"},"preferences":[true]}' > "$dir/settings.json"
  cp "$dir/settings.json" "$TMP/before"
  run_setup preserve
  if jq -e '.attribution.keep and .attribution.pr == "" and .preferences == [true]' "$dir/settings.json" >/dev/null &&
     cmp -s "$TMP/before" "$dir"/settings.json.*.bak &&
     grep -qx 'local instructions' "$dir"/CLAUDE.md.*.bak; then
    pass "CLOUD-01: preserves existing files and unowned fields"
  else
    fail "CLOUD-01: missing backup or unowned field"
  fi
  cp -R "$dir" "$TMP/preserved"
  run_setup preserve
  if ! diff -r "$TMP/preserved" "$dir" >/dev/null; then fail "preserve: rerun changed files"; fi

  for invalid in '' 'null' '{} {}' '{"a":1,"a":2}' '{"attribution":"custom"}'; do
    dir="$TMP/invalid/home/.claude"
    mkdir -p "$dir"
    printf '%s\n' "$invalid" > "$dir/settings.json"
    run_setup invalid
    expect_settings invalid "$invalid"
    expect_out invalid "settings: could not update $dir/settings.json, skipping attribution"
  done

  dir="$TMP/links/home/.claude"
  mkdir -p "$dir"
  echo '{"local":true}' > "$TMP/local"
  ln -s "$TMP/local" "$dir/settings.json"
  ln -s "$TMP/missing" "$dir/CLAUDE.md"
  HOME="$TMP/links/home" PATH="$BIN" "$BASH_BIN" "$REPO/claude/cloud-setup.sh" > "$TMP/links/out" 2>&1
  if [ -L "$dir/settings.json" ] && [ -L "$dir/CLAUDE.md" ] &&
     [ ! -e "$TMP/missing" ] && grep -qxF '{"local":true}' "$TMP/local"; then
    pass "links: leaves both referents untouched"
  else
    fail "links: setup wrote through a link"
  fi

  dir="$TMP/interrupted/home/.claude"
  mkdir -p "$dir"
  echo '{"version":1}' > "$dir/settings.json"
  echo 'old instructions' > "$dir/CLAUDE.md"
  mkdir "$TMP/fail-bin"
  printf '%s\n' '#!/bin/sh' 'exit 1' > "$TMP/fail-bin/mv"
  chmod +x "$TMP/fail-bin/mv"
  HOME="$TMP/interrupted/home" PATH="$TMP/fail-bin:$BIN" "$BASH_BIN" "$REPO/claude/cloud-setup.sh" > "$TMP/interrupted/out" 2>&1
  expect_settings interrupted '{"version":1}'
  if ! grep -qx 'old instructions' "$dir/CLAUDE.md"; then fail "interrupted: lost instructions"; fi
  expect_out interrupted "setup: could not write $dir/CLAUDE.md, skipping"

  mkdir -p "$TMP/bad/home/.claude"
  printf '%s\n' 'not json' > "$TMP/bad/home/.claude/settings.json"
  run_setup bad
  expect_out bad "settings: could not update $TMP/bad/home/.claude/settings.json, skipping attribution"
  expect_settings bad 'not json'
else
  echo "skip jq not on PATH, attribution merge not tested"
fi

rm -f "$BIN/jq"
run_setup no-jq
expect_out no-jq "settings: jq not on PATH, skipping attribution"
if [ -e "$TMP/no-jq/home/.claude/settings.json" ]; then fail "no-jq: does not create settings.json"; else pass "no-jq: does not create settings.json"; fi

echo
if [ "$fails" -eq 0 ]; then echo "all claude cloud-setup tests passed"; else echo "$fails claude cloud-setup test(s) failed"; exit 1; fi
