#!/bin/sh
# Use an ephemeral agent and keys, never the owner's agent or keychain.
set -eu
if [ "${1-}" != isolated ]; then
  exec env -i PATH="$PATH" sh "$0" isolated
fi
for cmd in ssh-agent ssh-keygen ssh-add; do
  if ! command -v "$cmd" >/dev/null; then echo "skip signing needs $cmd"; exit 0; fi
done
REPO="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP" GIT_CONFIG_GLOBAL="$REPO/git/.gitconfig" GIT_CONFIG_NOSYSTEM=1
cd "$TMP"
if ! ssh-agent -a "$TMP/probe" true 2>/dev/null; then
  echo "skip signing needs a private agent socket"
  exit 0
fi
ssh-agent -a "$TMP/agent" sh -eu <<'AGENT'
git init -q -b test/signing .
ssh-keygen -q -t ed25519 -N '' -f other
ssh-keygen -q -t ed25519 -N '' -f fixture
ssh-add other
key=$(cut -d' ' -f1,2 fixture.pub)
git config user.signingkey "key::$key"
git config gpg.ssh.allowedSignersFile "$HOME/test-signers"
printf '%s namespaces="git" %s\n' "$(git config user.email)" "$key" > test-signers
if git commit --allow-empty -qm 'test: reject unrelated key' 2>/dev/null; then
  echo 'FAIL signed with unrelated key'
  exit 1
fi
ssh-add fixture
git commit --allow-empty -qm 'test: sign with fixture'
git verify-commit HEAD
echo 'ok   GIT-01: selected identity signs and verifies against a custom signers file'
AGENT
