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
mkdir -p "$root/tests" "$HOME/.codex" "$HOME/.ssh"
cp "$REPO/dotfiles" "$REPO/install.sh" "$root/"
cp "$REPO/tests/snapshot_test.sh" "$root/tests/"
cp -R "$REPO/lib" "$REPO/shell" "$REPO/git" "$REPO/ssh" "$REPO/agents" "$REPO/claude" "$REPO/codex" "$REPO/.agents" "$root/"
git init -q -b test/doctor "$root"
git -C "$root" config status.branch true
git -C "$root" add shell/.zshrc tests/snapshot_test.sh
email=$(git config -f "$root/git/.gitconfig" user.email)
git -C "$root" -c user.name=Fixture -c user.email="$email" \
  commit -qm "test: initialise the doctor fixture"
# Pin two local plugin repositories. Their changed docs and untracked notes are healthy.
plugins="$HOME/.zsh/plugins"
for name in zsh-autosuggestions zsh-syntax-highlighting; do
  dir="$plugins/$name"
  mkdir -p "$dir/highlighters/main"
  echo "# $name" > "$dir/$name.zsh"
  echo "# main" > "$dir/highlighters/main/main-highlighter.zsh"
  chmod +x "$dir/highlighters/main/main-highlighter.zsh"
  echo docs > "$dir/README.md"
  git init -q -b main "$dir"
  git -C "$dir" add .
  git -C "$dir" -c user.name=Fixture -c user.email="$email" commit -qm "$name"
  echo changed >> "$dir/README.md"
  echo notes > "$dir/private-notes"
  sed "s/^\([[:blank:]]*plugin $name \).*/\1$(git -C "$dir" rev-parse HEAD)/" "$root/install.sh" > "$TMP/pinned"
  cat "$TMP/pinned" > "$root/install.sh"
done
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
host = "private-value"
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
for name in .claude .codex .ssh; do
  mv "$HOME/$name" "$TMP/private-$name"
  ln -s "$TMP/private-$name" "$HOME/$name"
done
if "$doctor" doctor > "$TMP/parents" 2>&1 ||
   ! grep -q '^WARN ~/.claude/settings.json' "$TMP/parents" ||
   ! grep -Eq '^WARN Codex (settings|unchecked)' "$TMP/parents" ||
   ! grep -q '^WARN Git SSH' "$TMP/parents" ||
   grep -q 'private-' "$TMP/parents"; then
  echo "FAIL DIAG-05: linked parents should warn without printing their destinations"
  exit 1
fi
for name in .claude .codex .ssh; do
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

# Every shell sources both plugins. Apply each change to one copy at a time
# and restore both afterwards. The other plugin must stay healthy.
cp -R "$plugins" "$TMP/plugins"
auto="$plugins/zsh-autosuggestions"
main=highlighters/main/main-highlighter.zsh
plugin_fails=0
plugin_state() { (cd "$plugins" && find . -type f -exec cksum {} + 2>/dev/null | sort); }
plugin_case() { # plugin_case <ok|WARN> <description>
  plugin_state > "$TMP/plugins-before"
  plugin_status=0
  "$doctor" doctor < /dev/null > "$TMP/plugins-out" 2>&1 || plugin_status=$?
  plugin_state > "$TMP/plugins-after"
  want=$baseline
  if [ "$1" = WARN ]; then want=1; fi
  if [ "$plugin_status" -ne "$want" ] ||
     ! grep -q "^$1 .*zsh-autosuggestions" "$TMP/plugins-out" ||
     ! grep -q '^ok .*zsh-syntax-highlighting' "$TMP/plugins-out" ||
     grep -Eq 'private-|Traceback' "$TMP/plugins-out" || [ -e "$TMP/ran" ] ||
     ! cmp -s "$TMP/plugins-before" "$TMP/plugins-after"; then
    echo "FAIL DIAG-06: expected $1 for $2"
    plugin_fails=$((plugin_fails + 1))
  fi
  chmod -R u+rwX "$plugins"
  rm -rf "$plugins" "$TMP/ran"
  cp -R "$TMP/plugins" "$plugins"
}
mv "$auto" "$TMP/private-gone"
plugin_case WARN "a missing plugin"
mv "$auto" "$TMP/private-plugin"
ln -s "$TMP/private-plugin" "$auto"
plugin_case WARN "a linked plugin directory"
mv "$auto/.git" "$TMP/private-git"
ln -s "$TMP/private-git" "$auto/.git"
plugin_case WARN "a linked Git directory"
mv "$auto/highlighters" "$TMP/private-highlighters"
ln -s "$TMP/private-highlighters" "$auto/highlighters"
plugin_case WARN "a linked directory of scripts"
mv "$auto/zsh-autosuggestions.zsh" "$TMP/private-script"
ln -s "$TMP/private-script" "$auto/zsh-autosuggestions.zsh"
plugin_case WARN "a linked startup script"
echo 'private-command' >> "$auto/$main"
plugin_case WARN "a changed script"
rm "$auto/$main"
plugin_case WARN "a deleted script"
echo 'private-command' >> "$auto/$main"
git -C "$auto" add "$main"
plugin_case WARN "a staged script change"
chmod -x "$auto/$main"
plugin_case WARN "a changed executable bit"
# zsh-syntax-highlighting sources every highlighter it finds, tracked or not.
mkdir "$auto/highlighters/private-new"
echo : > "$auto/highlighters/private-new/private-new-highlighter.zsh"
plugin_case WARN "an untracked script"
mkdir "$TMP/private-linked"
echo : > "$TMP/private-linked/linked-highlighter.zsh"
ln -s "$TMP/private-linked" "$auto/highlighters/linked"
plugin_case WARN "a linked directory of untracked scripts"
# The default macOS filesystem ignores case, and zsh can open a file by name in a
# directory that it cannot list.
mkdir "$auto/highlighters/upper"
echo : > "$auto/highlighters/upper/upper-highlighter.ZSH"
plugin_case WARN "an untracked script with an upper-case suffix"
mkdir "$auto/highlighters/hidden"
echo : > "$auto/highlighters/hidden/hidden-highlighter.zsh"
chmod 311 "$auto/highlighters/hidden"
plugin_case WARN "a directory that cannot be listed"
# zsh runs a compiled file that is newer than its script.
echo : > "$auto/zsh-autosuggestions.zsh.zwc"
plugin_case WARN "an untracked compiled script"
echo 'private-command' >> "$auto/$main"
git -C "$auto" add "$main"
git -C "$auto" replace HEAD "$(git -C "$auto" -c user.name=Fixture -c user.email="$email" commit-tree -m private "$(git -C "$auto" write-tree)")"
plugin_case WARN "a replaced commit"
mkdir "$auto/highlighters/private-new"
echo : > "$auto/highlighters/private-new/private-new.zsh"
git -C "$auto" add highlighters/private-new
plugin_case WARN "a staged new script"
git -C "$auto" rm -q --cached zsh-autosuggestions.zsh
plugin_case WARN "an untracked startup script"
git -C "$auto" -c user.name=Fixture -c user.email="$email" -c commit.gpgsign=false \
  commit -q --allow-empty -m private-commit
plugin_case WARN "a different revision with the same files"
git -C "$auto" add README.md private-notes
plugin_case ok "staged documentation"

# Git can run each of these programs when it compares files or reads the index.
printf '#!/bin/sh\ntouch "%s"\ncat\n' "$TMP/ran" > "$TMP/program"
chmod +x "$TMP/program"
for key in core.fsmonitor diff.external diff.probe.command diff.probe.textconv filter.probe.clean; do
  git -C "$auto" config "$key" "$TMP/program"
done
echo '*.zsh diff=probe filter=probe' > "$auto/.git/info/attributes"
git -C "$auto" update-index --fsmonitor < /dev/null 2>/dev/null
touch "$auto/$main"
rm -f "$TMP/ran"
plugin_case ok "programs in the plugin's Git config"
tree=$(git -C "$auto" rev-parse 'HEAD^{tree}')
rm -f "$auto/.git/objects/$(echo "$tree" | cut -c1-2)/$(echo "$tree" | cut -c3-)"
git -C "$auto" config core.repositoryformatversion 1
git -C "$auto" config extensions.partialClone origin
git -C "$auto" config remote.origin.promisor true
git -C "$auto" config remote.origin.url "$TMP"
printf '#!/bin/sh\ntouch "%s"\nexit 1\n' "$TMP/ran" > "$TMP/program"
git -C "$auto" config remote.origin.uploadpack "$TMP/program"
plugin_case WARN "a missing object without fetching it"

# A partial or ambiguous plugin list must never look like a complete check.
cp "$root/install.sh" "$TMP/original"
pin=$(git -C "$auto" rev-parse HEAD)
for edit in "s|^\([[:blank:]]*\)plugin zsh-autosuggestions|\1other_plugin zsh-autosuggestions|" \
  "s|^\([[:blank:]]*plugin\) zsh-syntax-highlighting|\1 zsh-autosuggestions|" \
  "s|$pin|$(echo "$pin" | cut -c1-12)|" 's|plugin zsh-autosuggestions|plugin ../private-plugin|' \
  's|^plugins() {|private_plugins() {|'; do
  sed "$edit" "$TMP/original" > "$root/install.sh"
  if "$doctor" doctor > "$TMP/invalid" 2>&1 || cmp -s "$TMP/original" "$root/install.sh" ||
     ! grep -q '^WARN Cannot read installer plugins$' "$TMP/invalid" || grep -q 'private' "$TMP/invalid"; then
    echo "FAIL DIAG-06: accepted an incomplete or ambiguous plugin list ($edit)"
    plugin_fails=$((plugin_fails + 1))
  fi
done
sed "s|^[[:blank:]]*plugin zsh-autosuggestions.*|plugin  zsh-autosuggestions  $pin  # reviewed|" \
  "$TMP/original" > "$root/install.sh"
plugin_case ok "a reformatted declaration"
mv "$TMP/original" "$root/install.sh"
if [ "$plugin_fails" -gt 0 ]; then exit 1; fi
echo "ok   DIAG-06: both plugins match their pinned revision and scripts without running programs"

mv "$HOME/.codex/config.toml" "$TMP/live.toml"
ln -s "$root/codex/config.toml" "$HOME/.codex/config.toml"
if "$doctor" doctor > "$TMP/linked"; then exit 1; fi
grep -Eq '^WARN Codex (settings must be a regular file|unchecked)' "$TMP/linked"
rm "$HOME/.codex/config.toml"
mv "$TMP/live.toml" "$HOME/.codex/config.toml"

touch "$root/private-local-path"
ln -sfn "$root/agents/AGENTS.md" "$HOME/.zshrc"
printf 'project_doc_max_bytes = "private-value"\n' > "$HOME/.codex/config.toml"
printf '\ntouch "%s"\n' "$TMP/probe" >> "$root/shell/.zshrc"
: > "$HOME/.ssh/allowed_signers"
state() { (cd "$HOME" && find . -type f -exec cksum {} + | sort && readlink .zshrc); }
state > "$TMP/before"
if "$doctor" doctor > "$TMP/out" 2>&1; then echo "FAIL drift returned success"; exit 1; fi
grep -q '^WARN ~/.zshrc' "$TMP/out"
grep -Eq '^WARN Codex (tracked settings .*project_doc_max_bytes|unchecked)' "$TMP/out"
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
