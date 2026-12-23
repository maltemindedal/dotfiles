#!/bin/sh
# Tests for ssh/config. `ssh -G` prints the options ssh would use without
# connecting. ssh takes ~ from the account, not $HOME, so each case reads a copy
# whose Include points into a temporary directory and never opens the real ~/.ssh.
# Needs ssh.
#
#   sh tests/ssh_config_test.sh
# shellcheck disable=SC2088  # ssh -G prints IdentityFile with a literal tilde.
set -eu

REPO="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
if ! command -v ssh >/dev/null; then
  echo "skip ssh config: needs ssh"
  exit 0
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fails=0

pass() { printf 'ok   %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; fails=$((fails + 1)); }
check() { # check <description> <command...>
  desc=$1; shift
  if "$@"; then pass "$desc"; else fail "$desc"; fi
}

CONFIG=$TMP/config
sed "s|~/\.ssh/config\.local|$TMP/config.local|" "$REPO/ssh/config" > "$CONFIG"
# Stop here if the real local file could still be read.
if [ "$(grep -c '^[[:space:]]*Include' "$CONFIG")" != 1 ] || ! grep -qxF "Include $TMP/config.local" "$CONFIG"; then
  fail "local: ssh/config includes ~/.ssh/config.local and nothing else"
  exit 1
fi
pass "local: ssh/config includes ~/.ssh/config.local and nothing else"

# option <host> <name>: print the values ssh would use, in order.
option() { ssh -G -F "$CONFIG" "$1" 2>"$TMP/err" < /dev/null | sed -n "s/^$2 //p"; }
accepts() { ssh -G -F "$1" example.test > /dev/null 2>&1 < /dev/null; }
rejects() { ! accepts "$1"; }

# --- Without a local file ---
check "local: a missing file is fine" accepts "$CONFIG"
check "defaults: adds keys to the agent" test "$(option example.test addkeystoagent)" = true
check "defaults: uses the signing key" test "$(option example.test identityfile)" = '~/.ssh/id_ed25519_git'

# --- With a local file ---
cat > "$TMP/config.local" <<'LOCAL'
Host work.test
	AddKeysToAgent no
	IdentityAgent none
	IdentityFile ~/.ssh/id_work
LOCAL
chmod 600 "$TMP/config.local"
check "local: a Host block overrides the defaults" test "$(option work.test addkeystoagent)" = false
# The agent offers the keys it holds first, so the order counts only without it.
check "local: a host can skip the agent" test "$(option work.test identityagent)" = none
check "local: its key is listed before the default key" test "$(option work.test identityfile)" = '~/.ssh/id_work
~/.ssh/id_ed25519_git'
check "local: its Host block does not reach other hosts" test "$(option example.test addkeystoagent)" = true
check "local: the defaults still follow an open Host block" test "$(option example.test identityfile)" = '~/.ssh/id_ed25519_git'
chmod 620 "$TMP/config.local"
# Some clients allow group writes for a private group. Compare with a bare
# Include of the same file so the repo config cannot weaken the client policy.
printf 'Include %s\n' "$TMP/config.local" > "$TMP/control"
refuses_permissions() {
  if LC_ALL=C ssh -G -F "$CONFIG" work.test </dev/null >/dev/null 2>"$TMP/err"; then
    return 1
  fi
  grep -Fq "Bad owner or permissions on $TMP/config.local" "$TMP/err"
}
if accepts "$TMP/control"; then
  check "local: a permitted group-writable override still takes effect" test "$(option work.test identityagent)" = none
else
  check "local: preserves ssh's group-write rejection" refuses_permissions
fi
chmod 602 "$TMP/config.local"
check "local: ssh refuses a world-writable include" refuses_permissions
chmod 600 "$TMP/config.local"
check "local: restoring private permissions restores the override" test "$(option work.test identityagent)" = none
rm "$TMP/config.local"

# --- UseKeychain exists only in Apple's ssh ---
# Apple's ssh accepts UseKeychain, so rename it throughout to an option no ssh knows.
sed 's/UseKeychain/NoSuchOption/' "$CONFIG" > "$TMP/unknown"
grep -v '^IgnoreUnknown' "$TMP/unknown" > "$TMP/unguarded"
check "portable: tolerates UseKeychain where ssh does not know it" accepts "$TMP/unknown"
check "portable: the case above depends on IgnoreUnknown" rejects "$TMP/unguarded"

echo
if [ "$fails" -eq 0 ]; then echo "all ssh config tests passed"; else echo "$fails ssh config test(s) failed"; exit 1; fi
