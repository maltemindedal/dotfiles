#!/bin/sh
# Cloud setup copies the shared instructions and pre-PR rule without installing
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
for tool in cat mkdir tail sed jq; do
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
  for pair in agents/AGENTS.md:CLAUDE.md claude/rules/before-a-pr.md:rules/before-a-pr.md; do
    src=${pair%%:*} f=${pair#*:}
    if cmp -s "$REPO/$src" "$home/.claude/$f"; then pass "$name: writes $f identical to $src"; else fail "$name: writes $f identical to $src"; fi
  done
}

expect_out() { # expect_out <name> <line>
  if grep -qxF "$2" "$TMP/$1/out"; then pass "$1: prints '$2'"; else
    fail "$1: prints '$2'"
    sed 's/^/     |/' "$TMP/$1/out"
  fi
}

run_setup works
for rule in 'dotfiles test --' 'dotfiles heavy --' 'Python 3.9 or later' 'dotfiles: queue timeout, command did not start'; do
  if grep -qF "$rule" "$home/.claude/CLAUDE.md"; then
    pass "works: includes $rule"
  else
    fail "works: missing $rule"
  fi
done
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
if [ "$(ls -A "$TMP/works/home/.claude/rules")" = before-a-pr.md ]; then
  pass "works: writes only the pre-PR rule"
else
  fail "works: writes only the pre-PR rule"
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
