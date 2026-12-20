#!/bin/sh
# Exercise the installed command against an isolated checkout and home.
set -eu
# Keep inherited Git paths and index overrides out of the fixture.
if [ "${1:-}" != isolated ]; then
  exec env -i PATH="$PATH" sh "$0" isolated
fi
REPO="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
if ! command -v python3 >/dev/null; then
  echo "skip dotfiles doctor needs python3"
  exit 0
fi
export HOME="$TMP/home"
root="$TMP/repo"
mkdir -p "$root/tests" "$HOME/.codex" "$HOME/.cursor" "$HOME/.ssh"
cp "$REPO/dotfiles" "$REPO/install.sh" "$root/"
cp "$REPO/tests/snapshot_test.sh" "$root/tests/"
cp -R "$REPO/lib" "$REPO/shell" "$REPO/git" "$REPO/ssh" "$REPO/agents" "$REPO/claude" "$REPO/codex" "$REPO/cursor" "$REPO/.agents" "$root/"
git init -q -b test/doctor "$root"
git -C "$root" config status.branch true
git -C "$root" add shell/.zshrc tests/snapshot_test.sh
git -C "$root" -c user.name=Fixture -c user.email="$(git config -f "$root/git/.gitconfig" user.email)" \
  commit -qm "test: initialise the doctor fixture"
printf '*\n!private-local-path\n' > "$root/.git/info/exclude"
sed -En 's|^[[:blank:]]*link[[:blank:]]+([^[:blank:]]+)[[:blank:]]+"\$HOME/([^"]+)"[[:blank:]]*(#.*)?$|\1 \2|p' "$root/install.sh" |
  while read -r src dst; do
    mkdir -p "$HOME/$(dirname "$dst")"
    ln -s "$root/$src" "$HOME/$dst"
  done
# shellcheck disable=SC2088  # Git expands the literal tilde when reading a path.
git config -f "$HOME/.gitconfig.local" gpg.ssh.allowedSignersFile '~/.ssh/allowed_signers'
printf '%s namespaces="git" %s\n' "$(git config -f "$root/git/.gitconfig" user.email)" \
  "$(git config -f "$root/git/.gitconfig" user.signingkey | sed 's/^key:://')" > "$HOME/.ssh/allowed_signers"
cat > "$HOME/.codex/config.toml" <<'EOF'
project_doc_max_bytes = 65536
[desktop]
conversationDetailMode = "STEPS_COMMANDS"
preventSleepWhileRunning = true
[desktop.other]
foo = true
[desktop."quoted"]
[desktop . spaced]
[projects.example]
trust_level = "trusted"
EOF
sed 's/"vimMode": false/"vimMode": false, "local": true/
1a\
  "host": "private-value",
' "$root/cursor/cli-config.json" > "$HOME/.cursor/cli-config.json"
doctor="$HOME/.local/bin/dotfiles"
for mode in test heavy; do
  if "$doctor" "$mode" -- touch "$TMP/ran" 2> "$TMP/usage"; then exit 1; fi
  grep -qx 'usage: dotfiles doctor' "$TMP/usage"
  test ! -e "$TMP/ran"
done
baseline=0
if "$doctor" doctor > "$TMP/out"; then
  echo "ok   healthy installation, including unrelated app state"
elif [ "$(grep '^WARN' "$TMP/out")" = "WARN Codex unchecked (requires Python 3.11+ or tomli)" ]; then
  baseline=1
  echo "skip Codex comparison needs a TOML parser"
else
  cat "$TMP/out"
  exit 1
fi

# A hook or CI job can export its own repository and temporary index.
caller="$TMP/caller"
git init -q -b test/caller "$caller"
touch "$caller/private-caller-path"
hook_status=0
(cd "$caller" && GIT_DIR="$caller/.git" GIT_WORK_TREE="$caller" GIT_INDEX_FILE="$caller/.git/index" \
  "$doctor" doctor) > "$TMP/hook" 2> "$TMP/hook.err" || hook_status=$?
if [ "$hook_status" -ne "$baseline" ] || ! cmp -s "$TMP/out" "$TMP/hook"; then
  echo "FAIL DIAG-02: inherited repository paths changed the diagnosis"
  exit 1
fi
echo "ok   DIAG-02: caller repository and index do not affect the diagnosis"

# A relative lookup must not trust a matching file in the caller's directory.
# Bound the pipe case so a regression cannot leave the gate waiting for input.
python3 - "$doctor" "$caller" "$baseline" <<'PYTEST'
import os
from pathlib import Path
import subprocess
import sys

doctor, caller, baseline = sys.argv[1:]
home = Path.home()
config = home / ".gitconfig.local"
before = config.read_bytes()
custom = Path(caller) / "private-signers"
custom.write_bytes((home / ".ssh/allowed_signers").read_bytes())
pipe = Path(caller) / "private-pipe"
os.mkfifo(pipe)
failures = []
try:
    for label, path, valid in (
        ("absolute", str(custom), True),
        ("relative", custom.name, False),
        ("newline", str(custom) + "\n", False),
        ("pipe", str(pipe), False),
    ):
        subprocess.run(["git", "config", "-f", config, "gpg.ssh.allowedSignersFile", path],
                       check=True)
        try:
            result = subprocess.run([doctor, "doctor"], cwd=caller, capture_output=True,
                                    timeout=10)
        except subprocess.TimeoutExpired:
            failures.append(label + " timed out")
            continue
        output = result.stdout + result.stderr
        expected = b"ok   Git SSH" if valid else b"WARN Git SSH"
        if (result.returncode != (int(baseline) if valid else 1)
                or expected not in output or b"private-" in output or b"Traceback" in output):
            failures.append(label)
finally:
    config.write_bytes(before)
if failures:
    sys.exit("FAIL DIAG-04: incorrect signers checks for " + ", ".join(failures))
print("ok   DIAG-04: only a regular signers file at an absolute path can pass")
PYTEST

# The installer refuses linked parents and linked signing files even if
# the redirected files have exactly the expected contents.
for name in .claude .cursor .ssh; do
  mv "$HOME/$name" "$TMP/private-$name"
  ln -s "$TMP/private-$name" "$HOME/$name"
done
if "$doctor" doctor > "$TMP/parents" 2>&1 ||
   ! grep -q '^WARN ~/.claude/settings.json' "$TMP/parents" ||
   ! grep -q '^WARN Cursor settings' "$TMP/parents" ||
   ! grep -q '^WARN Git SSH' "$TMP/parents" ||
   grep -q 'private-' "$TMP/parents"; then
  echo "FAIL DIAG-05: linked parents should warn without printing their destinations"
  exit 1
fi
for name in .claude .cursor .ssh; do
  mv "$HOME/$name" "$TMP/link-$name"
  mv "$TMP/private-$name" "$HOME/$name"
done
for name in .ssh/allowed_signers .gitconfig.local; do
  mv "$HOME/$name" "$TMP/private-override"
  ln -s "$TMP/private-override" "$HOME/$name"
  if "$doctor" doctor > "$TMP/signing-link" 2>&1 ||
     ! grep -q '^WARN Git SSH' "$TMP/signing-link" ||
     grep -q 'private-override' "$TMP/signing-link"; then
    echo "FAIL DIAG-05: linked $name should warn without printing its destination"
    exit 1
  fi
  mv "$HOME/$name" "$TMP/link-$(basename "$name")"
  mv "$TMP/private-override" "$HOME/$name"
done
echo "ok   DIAG-05: managed links, settings and signing files reject redirected paths"

# Change only the formatting of a real declaration and remove its link.
cp "$root/install.sh" "$TMP/original"
mv "$HOME/.zprofile" "$TMP/profile-link"
sed -E 's|^[[:blank:]]*link[[:blank:]]+shell/[.]zprofile[[:blank:]].*|  link  shell/.zprofile  "$HOME/.zprofile"  # login shell|' \
  "$TMP/original" > "$root/install.sh"
if "$doctor" doctor > "$TMP/reformatted" || ! grep -q '^WARN ~/.zprofile linked to shell/.zprofile$' "$TMP/reformatted"; then
  echo "FAIL DIAG-03: missed reformatted link"
  exit 1
fi
mv "$TMP/profile-link" "$HOME/.zprofile"

# Unknown syntax or duplicate destinations invalidate the whole link check.
for declaration in 'other_link shell/.zprofile "$HOME/.zprofile"' \
  'link shell/.zprofile "$HOME/.zshrc"' 'link shell/.zprofile "$HOME/../private-local-path"'; do
  sed -E "s|^[[:blank:]]*link[[:blank:]]+shell/[.]zprofile[[:blank:]].*|$declaration|" "$TMP/original" > "$root/install.sh"
  if "$doctor" doctor > "$TMP/invalid" || ! grep -q '^WARN Cannot read installer links' "$TMP/invalid"; then
    echo "FAIL DIAG-03: accepted an incomplete or ambiguous link list"
    exit 1
  fi
done
mv "$TMP/original" "$root/install.sh"
echo "ok   DIAG-03: checks reformatted links and refuses incomplete or ambiguous declarations"

mv "$HOME/.cursor/cli-config.json" "$TMP/live.json"
ln -s "$root/cursor/cli-config.json" "$HOME/.cursor/cli-config.json"
if "$doctor" doctor > "$TMP/linked"; then exit 1; fi
grep -q '^WARN Cursor settings must be a regular file' "$TMP/linked"
mv "$HOME/.cursor/cli-config.json" "$TMP/linked.json"
mv "$TMP/live.json" "$HOME/.cursor/cli-config.json"

touch "$root/private-local-path"
ln -sfn "$root/agents/AGENTS.md" "$HOME/.zshrc"
printf 'project_doc_max_bytes = 1\n' > "$HOME/.codex/config.toml"
printf '{"editor": {"vimMode": "private-value"}}\n' > "$HOME/.cursor/cli-config.json"
printf '\ntouch "%s"\n' "$TMP/probe" >> "$root/shell/.zshrc"
: > "$HOME/.ssh/allowed_signers"
state() { (cd "$HOME" && find . -type f -exec cksum {} + | sort && readlink .zshrc); }
state > "$TMP/before"
if "$doctor" doctor > "$TMP/out" 2>&1; then echo "FAIL drift returned success"; exit 1; fi
grep -q '^WARN ~/.zshrc' "$TMP/out"
grep -Eq '^WARN Codex (tracked settings .*project_doc_max_bytes|unchecked)' "$TMP/out"
grep -q '^WARN Cursor tracked settings .*editor.vimMode' "$TMP/out"
grep -q '^WARN Git SSH' "$TMP/out"
grep -q '^WARN Working tree' "$TMP/out"
grep -q '^WARN Local changes to shell/.zshrc (snapshot skipped)' "$TMP/out"
test ! -e "$TMP/probe"
mv "$root/shell/.zshrc" "$TMP/zshrc"
if "$doctor" doctor > "$TMP/missing" 2>&1; then exit 1; fi
grep -q '^WARN Cannot verify shell/.zshrc' "$TMP/missing"
mv "$root/install.sh" "$TMP/install"
if "$doctor" doctor > "$TMP/missing" 2>&1; then exit 1; fi
grep -q '^WARN Cannot read install.sh' "$TMP/missing"
if grep -Eq "private-value|private-local-path" "$TMP/out"; then echo "FAIL printed config values or local filenames"; exit 1; fi
state > "$TMP/after"
cmp "$TMP/before" "$TMP/after"
echo "ok   DIAG-01: drift reported without repair or config values"
