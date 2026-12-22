#!/bin/sh
# Tests for install.sh. Each case runs the installer against a throwaway $HOME with
# stub `git` and `brew` commands on PATH, so it touches neither the real home
# directory nor the network.
#
#   sh tests/install_test.sh
set -eu

REPO="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fails=0

pass() { printf 'ok   %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; fails=$((fails + 1)); }
check() { # check <description> <command...>
  desc=$1; shift
  if "$@"; then pass "$desc"; else fail "$desc"; fi
}

# Only environment discovery and config operations reach Git. Plugin operations use stubs.
mkdir "$TMP/stubs" "$TMP/stubs-nobrew"
cat > "$TMP/stubs/git" <<'EOF'
#!/bin/sh
echo "git $*" >> "$STUB_LOG"
if [ "$*" = "rev-parse --local-env-vars" ]; then
  case $HOME in */no-context) exit 1 ;; esac
  exec "$REAL_GIT" "$@"
fi
if [ -n "${GIT_DIR-}${GIT_WORK_TREE-}${GIT_INDEX_FILE-}${GIT_COMMON_DIR-}${GIT_OBJECT_DIRECTORY-}" ]; then
  echo "unexpected caller context" >> "$STUB_LOG"
  exit 1
fi
case "$HOME:$*" in
  */lookup-error:*" --get gpg.ssh.allowedSignersFile") exit 128 ;;
esac
[ "$1" = config ] && exec "$REAL_GIT" "$@"
[ "$1" = -C ] || exit 1
# The doctor needs real clones. Fetch them from local copies of the plugins.
case $HOME in
  */ownership) exec "$REAL_GIT" -c "url.${HOME%/*}/upstream/.insteadOf=https://github.com/zsh-users/" "$@" ;;
esac
dir=$2
case $3 in
  init) mkdir "$dir/.git" ;;
  remote) echo "${6##*/}" > "$dir/.git/name" ;;
  fetch) echo "$8" > "$dir/.git/revision" ;;
  checkout)
    entry="$dir/$(cat "$dir/.git/name").zsh"
    case $HOME in
      */plugin-link) ln -s "$dir/.git/name" "$entry" ;;
      */plugin-empty) : > "$entry" ;;
      *) echo : > "$entry" ;;
    esac
    case $HOME in */plugin-wrong) echo other > "$dir/.git/revision" ;; esac
    ;;
  rev-parse) cat "$dir/.git/revision" ;;
  ls-files) case $HOME in */plugin-untracked) exit 1 ;; esac ;;
  diff) case $HOME in */plugin-dirty) exit 1 ;; esac ;;
  *) exit 1 ;;
esac
EOF
cat > "$TMP/stubs/brew" <<'EOF'
#!/bin/sh
echo "brew $*" >> "$STUB_LOG"
if [ "$1" = --prefix ]; then echo "$HOME/homebrew"; exit 0; fi
case $HOME in */tools-failed) exit 7 ;; esac
EOF
chmod +x "$TMP/stubs/git" "$TMP/stubs/brew"
cp "$TMP/stubs/git" "$TMP/stubs-nobrew/git"
if command -v python3 >/dev/null; then ln -s "$(command -v python3)" "$TMP/stubs/python3"; fi

# new_home <name>: create an empty home directory and print its path.
new_home() { mkdir "$TMP/$1" && printf '%s\n' "$TMP/$1"; }

# run_install <home> [args...]: run $INSTALL from an unrelated cwd with a clean
# environment and the stubs in $BIN, then $SYS, on PATH. Output goes to <home>.out
# and <home>.err; the exit status is returned.
BIN="$TMP/stubs" SYS=/usr/bin:/bin INSTALL="$REPO/install.sh" REAL_GIT="$(command -v git)"
run_install() {
  h=$1; shift
  (cd "$TMP" && env -i HOME="$h" PATH="$BIN:$SYS" STUB_LOG="$h.log" REAL_GIT="$REAL_GIT" \
    sh "$INSTALL" "$@") > "$h.out" 2> "$h.err"
}

links_ok() { # links_ok <home>: every target is a symlink into the repo
  [ "$(readlink "$1/.local/bin/dotfiles")" = "$REPO/dotfiles" ] &&
    [ "$(readlink "$1/.agents/skills/resolve-issue")" = "$REPO/.agents/skills/resolve-issue" ] &&
    [ "$(readlink "$1/.claude/skills/resolve-issue")" = "$REPO/.agents/skills/resolve-issue" ] &&
    [ "$(readlink "$1/.zshrc")" = "$REPO/shell/.zshrc" ] &&
    [ "$(readlink "$1/.zprofile")" = "$REPO/shell/.zprofile" ] &&
    [ "$(readlink "$1/.config/starship.toml")" = "$REPO/shell/starship.toml" ] &&
    [ "$(readlink "$1/.gitconfig")" = "$REPO/git/.gitconfig" ] &&
    [ "$(readlink "$1/.gitignore_global")" = "$REPO/git/.gitignore_global" ] &&
    [ "$(readlink "$1/.claude/settings.json")" = "$REPO/claude/settings.json" ] &&
    [ "$(readlink "$1/.claude/CLAUDE.md")" = "$REPO/agents/AGENTS.md" ] &&
    [ "$(readlink "$1/.codex/AGENTS.md")" = "$REPO/agents/AGENTS.md" ] &&
    [ "$(readlink "$1/.ssh/config")" = "$REPO/ssh/config" ]
}
count() { grep -c "$1" "$2" || true; }
status_is() { # status_is <status> <command...>
  want=$1; shift
  "$@" && got=0 || got=$?
  [ "$got" -eq "$want" ]
}
files_are() { # files_are <expected-content> <file>
  [ "$(cat "$2"; echo .)" = "$1
." ]
}
empty_dir() { [ -z "$(ls -A "$1")" ]; }
tree() { (cd "$1" && ls -lAR . && find . -type f -exec cksum {} + | sort); } # names, modes, links, bytes
real_git() { h=$1; shift; env -i HOME="$h" PATH=/usr/bin:/bin git "$@"; }       # no stub, as after install
only_owner_writes() { [ "$(ls -ld "$1" | cut -c6,9)" = -- ]; } # no group or other w
SIGNER='112257731+maltemindedal@users.noreply.github.com namespaces="git" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFA3pXNX8+eytg4LDUun+1i1tXJ8e5LFNgbk+MSa+lHs'
NO_KEY='No signing key at ~/.ssh/id_ed25519_git, so git cannot sign commits. Restore the private key there, then run: chmod 600 ~/.ssh/id_ed25519_git && /usr/bin/ssh-add --apple-use-keychain ~/.ssh/id_ed25519_git'

# A calling Git hook must not redirect plugin operations or config reads.
hook_install() {
  (cd "$TMP" && env -i HOME="$H" PATH="$BIN:$SYS" STUB_LOG="$H.log" REAL_GIT="$REAL_GIT" \
    GIT_DIR="$TMP/caller/.git" GIT_WORK_TREE="$TMP/caller" GIT_COMMON_DIR="$TMP/caller/.git" \
    GIT_INDEX_FILE="$TMP/caller/index" GIT_OBJECT_DIRECTORY="$TMP/caller/objects" \
    sh "$INSTALL") > "$H.out" 2> "$H.err"
}
H=$(new_home hook)
check "PLUGIN-01: install under inherited Git paths" hook_install
check "PLUGIN-01: no Git operation inherits the caller's repository" test "$(count '^unexpected caller' "$H.log")" -eq 0
check "PLUGIN-01: both plugins checked out" test "$(count ' checkout -q --detach ' "$H.log")" -eq 2
H=$(new_home no-context)
check "PLUGIN-01: stop if Git cannot report local variables" status_is 1 run_install "$H"
check "PLUGIN-01: failed Git discovery preserves the home" empty_dir "$H"

# A successful checkout command alone does not establish a usable plugin.
for scenario in wrong dirty empty link untracked; do
  H=$(new_home "plugin-$scenario")
  check "PLUGIN-02: rejects the $scenario checkout" status_is 1 run_install "$H"
  check "PLUGIN-02: reports the staging path ($scenario)" \
    grep -q 'Could not verify zsh-autosuggestions.*in .*/\.zsh-autosuggestions\.' "$H.err"
  check "PLUGIN-02: keeps the $scenario checkout out of shell startup" test ! -e "$H/.zsh/plugins/zsh-autosuggestions"
done

# --- Fresh install ---
H=$(new_home fresh)
check "fresh: exits 0" run_install "$H"
check "fresh: links all twelve targets into the repo" links_ok "$H"
for name in zsh-autosuggestions zsh-syntax-highlighting; do
  pin=$(awk -v name="$name" '$1 == "plugin" && $2 == name {print $3}' "$INSTALL")
  check "fresh: full revision for $name" test "${#pin}" = 40
  check "fresh: fetches $name from upstream" grep -qF "remote add origin https://github.com/zsh-users/$name" "$H.log"
  check "fresh: fetches the pinned $name" files_are "$pin" "$H/.zsh/plugins/$name/.git/revision"
  check "fresh: checks out the pinned $name" grep -qF "checkout -q --detach $pin" "$H.log"
  check "fresh: publishes $name" test -f "$H/.zsh/plugins/$name/$name.zsh"
done
check "fresh: does not run brew" [ "$(count '^brew' "$H.log")" -eq 0 ]
check "fresh: prints one line per link" [ "$(count ' -> ' "$H.out")" -eq 12 ]
check "fresh: on stderr, only the missing signing key notice" [ "$(cat "$H.err")" = "$NO_KEY" ]
check "fresh: creates ~/.ssh readable only by its owner" test "$(ls -ld "$H/.ssh" | cut -c1-10)" = drwx------
check "fresh: writes allowed_signers with the signer from git/.gitconfig" [ "$(cat "$H/.ssh/allowed_signers")" = "$SIGNER" ]
# shellcheck disable=SC2088  # Git expands the literal tilde when reading a path.
check "fresh: sets allowedSignersFile in ~/.gitconfig.local" \
  [ "$(real_git "$H" config -f "$H/.gitconfig.local" --get gpg.ssh.allowedSignersFile)" = '~/.ssh/allowed_signers' ]
check "fresh: copies the Codex config" cmp -s "$H/.codex/config.toml" "$REPO/codex/config.toml"
check "fresh: raises the Codex project doc limit" grep -qx 'project_doc_max_bytes = 65536' "$H/.codex/config.toml"
check "fresh: copies the Cursor CLI config" cmp -s "$H/.cursor/cli-config.json" "$REPO/cursor/cli-config.json"
check "fresh: turns off Cursor CLI commit and PR attribution" \
  test "$(sed -n '/^  "attribution": {/,/^  }/p' "$H/.cursor/cli-config.json")" = '  "attribution": {
    "attributeCommitsToAgent": false,
    "attributePRsToAgent": false
  },'
real_git "$H" init -q "$H/repo"
check "installed: a new repo ignores .DS_Store through the global ignore" \
  real_git "$H" -C "$H/repo" check-ignore -q .DS_Store
check "installed: git has a user.email" test -n "$(real_git "$H" config --global user.email)"
check "installed: git signs with ssh" test "$(real_git "$H" config --global gpg.format)" = ssh
check "installed: git finds allowed_signers through ~/.gitconfig.local" \
  test "$(real_git "$H" config --global --includes --type=path gpg.ssh.allowedSignersFile)" = "$H/.ssh/allowed_signers"
rm -rf "$H/repo"

# --- Re-run is idempotent ---
cp "$H/.gitconfig.local" "$H.local"
check "rerun: exits 0" run_install "$H"
check "rerun: links unchanged" links_ok "$H"
check "rerun: does not fetch again" [ "$(count ' fetch --quiet' "$H.log")" -eq 2 ]
check "PLUGIN-02: clean checkouts need no review" test "$(count 'Review local plugin' "$H.err")" -eq 0
check "rerun: reports plugins already present" [ "$(count 'already present' "$H.out")" -eq 2 ]
check "rerun: leaves the copied Codex and Cursor configs up to date" [ "$(count '(up to date)$' "$H.out")" -eq 2 ]
check "rerun: makes no backups" [ "$(count 'backed up' "$H.out")" -eq 0 ]
check "rerun: adds no second signer" [ "$(cat "$H/.ssh/allowed_signers")" = "$SIGNER" ]
check "rerun: keeps allowedSignersFile" grep -q 'gpg.ssh.allowedSignersFile (kept)$' "$H.out"
check "rerun: leaves ~/.gitconfig.local byte-identical" cmp -s "$H/.gitconfig.local" "$H.local"

echo custom > "$H/.zsh/plugins/zsh-autosuggestions/.git/revision"
check "plugins: keeps a custom revision" run_install "$H"
check "plugins: reports drift" grep -q 'Review local plugin zsh-autosuggestions' "$H.err"
check "plugins: never resets an existing clone" files_are custom "$H/.zsh/plugins/zsh-autosuggestions/.git/revision"

# Reuse this copy for the recovery check and later merge fixtures.
FIX="$TMP/fixture-repo"
mkdir "$FIX"
cp -R "$REPO/lib" "$REPO/git" "$REPO/ssh" "$REPO/shell" "$REPO/claude" "$REPO/cursor" \
  "$REPO/agents" "$REPO/codex" "$REPO/.agents" "$REPO/dotfiles" "$REPO/install.sh" "$FIX/"

parser=no
if env -i HOME="$H" PATH="$BIN:$SYS" python3 -c 'import importlib.util as u
assert u.find_spec("tomllib") or u.find_spec("tomli")' 2>/dev/null; then
  parser=yes
fi
if [ "$parser" = yes ]; then
# --- Codex owns desktop preferences, including nested theme settings ---
cat > "$H/.codex/config.toml" <<'EOF'
project_doc_max_bytes = 65536

[desktop]
conversationDetailMode = "STEPS_COMMANDS"
preventSleepWhileRunning = true

[desktop.appearanceDarkChromeTheme]
contrast = 60
EOF
cp "$H/.codex/config.toml" "$H.desktop"
check "desktop: exits 0" run_install "$H"
check "desktop: preserves Codex preferences and themes" cmp -s "$H.desktop" "$H/.codex/config.toml"

# CFG-01: an assignment inside a note belongs to the app.
H=$(new_home ownership)
# Doctor must see a clean checkout even when the developer has pending edits.
mkdir "$FIX/tests"
cp "$REPO/tests/snapshot_test.sh" "$FIX/tests/"
# Pin local plugin repositories so the installer and doctor check real files.
FIXTURE_EMAIL=$(real_git "$H" config -f "$FIX/git/.gitconfig" user.email)
for name in zsh-autosuggestions zsh-syntax-highlighting; do
  dir="$TMP/upstream/$name"
  mkdir -p "$dir"
  echo "# $name" > "$dir/$name.zsh"
  real_git "$H" init -q -b main "$dir"
  real_git "$H" -C "$dir" add .
  real_git "$H" -C "$dir" -c user.name=Fixture -c user.email="$FIXTURE_EMAIL" commit -qm "$name"
  pin=$(real_git "$H" -C "$dir" rev-parse HEAD)
  sed "s/^\([[:blank:]]*plugin $name \).*/\1$pin/" "$FIX/install.sh" > "$TMP/pinned"
  cat "$TMP/pinned" > "$FIX/install.sh"
done
real_git "$H" init -q -b test/recovery "$FIX"
real_git "$H" -C "$FIX" add -f .
real_git "$H" -C "$FIX" -c user.name=Fixture \
  -c user.email="$FIXTURE_EMAIL" \
  commit -qm "test: initialise the recovery fixture"
INSTALL="$FIX/install.sh"
installed_doctor() {
  env -i PATH="$PATH" HOME="$H" "$H/.local/bin/dotfiles" doctor > "$H.doctor"
}
mkdir -p "$H/.codex" "$H/.cursor"
cat > "$H/.codex/config.toml" <<'TOML'
note = """
project_doc_max_bytes = 12

end"""
"project_doc_max_bytes" = 1  # keep this
[desktop]
project_doc_max_bytes = 3
TOML
cp "$H/.codex/config.toml" "$H.original"
sed 's/ = 1  #/ = 65536  #/' "$H/.codex/config.toml" > "$H.want"
check "CFG-01: accepts a quoted key and multiline note" run_install "$H"
check "CFG-01: changes only the root integer" cmp -s "$H.want" "$H/.codex/config.toml"
check "CFG-01: installed doctor exits successfully" installed_doctor
check "CFG-01: doctor agrees with both settings" test "$(count '^ok  .*tracked settings' "$H.doctor")" -eq 2
check "CFG-01: rerun succeeds" run_install "$H"
check "CFG-01: rerun needs no backup" test "$(count 'backed up' "$H.out")" -eq 0

# Restore from the actual backup, then verify both drift and recovery.
mv "$H/.codex/config.toml" "$H.updated"
cp -p "$H"/.codex/config.toml.*.bak "$H/.codex/config.toml"
check "HOME-06: restore the original bytes" cmp -s "$H.original" "$H/.codex/config.toml"
check "HOME-06: doctor detects restored settings" status_is 1 installed_doctor
check "HOME-06: name the drifted key" grep -q '^WARN Codex tracked settings .*project_doc_max_bytes' "$H.doctor"
check "HOME-06: reapply the approved change" run_install "$H"
check "HOME-06: recover the verified bytes" cmp -s "$H.updated" "$H/.codex/config.toml"
check "HOME-06: doctor accepts the recovered installation" installed_doctor
INSTALL="$REPO/install.sh"

else
  echo 'skip Codex merge requires Python 3.11+ or tomli'
fi

# CFG-02: no change anywhere, including earlier link and merge targets.
H=$(new_home invalid)
mkdir -p "$H/.codex" "$H/.cursor"
echo 'model = "local"' > "$H/.codex/config.toml"
echo local > "$H/.zshrc"
refuse() {
  before=$(tree "$H")
  check "$1: rejects input" status_is 1 run_install "$H"
  check "$1: preserves home" test "$(tree "$H")" = "$before"
}
if command -v jq >/dev/null && command -v python3 >/dev/null; then
  cp "$REPO/codex/config.toml" "$H/.codex/config.toml"
  for bad in '{"host":1} {"host":2}' '{"host":1,"host":2}' '[]' '{'; do
    echo "$bad" > "$H/.cursor/cli-config.json"
    refuse "CFG-02: $bad"
  done
  echo '{"permissions":{"deny":["private-value"],"custom":true}}' > "$H/.cursor/cli-config.json"
  refuse "AUTH-01: policy change needs approval"
  check "AUTH-01: names the switch" grep -q -- '--apply-policy' "$H.err"
  echo 'model = "local"' > "$H/.codex/config.toml"
  if [ "$parser" = no ]; then cp "$REPO/codex/config.toml" "$H/.codex/config.toml"; fi
  check "AUTH-01: approved update" run_install "$H" --apply-policy
  check "AUTH-01: preserves untracked permission fields" test "$(jq -r '.permissions.custom and .permissions.deny == []' "$H/.cursor/cli-config.json")" = true
fi
if [ "$parser" = no ]; then
  echo 'model = "local"' > "$H/.codex/config.toml"
  refuse "CFG-02: missing parser"
fi
echo 'broken = [' > "$H/.codex/config.toml"
refuse "CFG-02: invalid TOML"
H=$(new_home partial-plugin)
mkdir -p "$H/.zsh/plugins/zsh-autosuggestions"
refuse "plugins: missing startup file"
H=$(new_home locked)
mkdir "$H/.dotfiles-install.lock"
refuse "HOME-01: second installer"
H=$(new_home unsafe)
mkdir "$H/.ssh"
ln -s "$H/other" "$H/.ssh/allowed_signers"
refuse "HOME-01: signer symlink"

# An included value is just as much a local override as a direct one.
H=$(new_home included-signers)
printf '%s\n' '[include]' '    path = host.inc' > "$H/.gitconfig.local"
printf '%s\n' '[gpg "ssh"]' '    allowedSignersFile = /custom/signers' > "$H/host.inc"
cp "$H/.gitconfig.local" "$H.local"
check "GIT-03: installs with an included signers path" run_install "$H"
check "GIT-03: preserves the local file byte for byte" cmp -s "$H/.gitconfig.local" "$H.local"
check "GIT-03: keeps the effective signers path" \
  test "$(real_git "$H" config --global --includes --get gpg.ssh.allowedSignersFile)" = /custom/signers
H=$(new_home broken-include)
printf '%s\n' '[include]' '    path = host.inc' > "$H/.gitconfig.local"
echo '[broken' > "$H/host.inc"
refuse "GIT-03: invalid included config"
H=$(new_home lookup-error)
printf '%s\n' '[gpg "ssh"]' '    allowedSignersFile = /custom/signers' > "$H/.gitconfig.local"
refuse "GIT-03: failed lookup cannot reset an override"

# Fail reads independently of permissions, including when tests run as root.
mkdir "$TMP/signing-stubs"
cat > "$TMP/signing-stubs/grep" <<'STUB'
#!/bin/sh
case "$HOME:$*" in */signer-read:*allowed_signers) exit 2 ;; esac
exec /usr/bin/grep "$@"
STUB
cat > "$TMP/signing-stubs/tail" <<'STUB'
#!/bin/sh
case "$HOME:$*" in */signer-tail:*allowed_signers) exit 1 ;; esac
exec /usr/bin/tail "$@"
STUB
cat > "$TMP/signing-stubs/ln" <<'STUB'
#!/bin/sh
# A different writer can introduce a link after preflight.
case "$HOME:$*" in
  */signer-link:*/*.ssh/config) /bin/ln -s "$HOME/other" "$HOME/.ssh/allowed_signers" ;;
  */local-link:*/*.ssh/config) /bin/ln -s "$HOME/other" "$HOME/.gitconfig.local" ;;
esac
exec /bin/ln "$@"
STUB
chmod +x "$TMP/signing-stubs/"*
BIN="$TMP/signing-stubs:$TMP/stubs"
for scenario in read tail; do
  H=$(new_home "signer-$scenario")
  mkdir "$H/.ssh"
  printf '%s' '# local entry' > "$H/.ssh/allowed_signers"
  refuse "GIT-04: signer $scenario error"
done
for scenario in signer local; do
  H=$(new_home "$scenario-link")
  echo '# local entry' > "$H/other"
  check "GIT-04: rejects a late $scenario link" status_is 1 run_install "$H"
  check "GIT-04: preserves the $scenario link target" files_are '# local entry' "$H/other"
done
BIN="$TMP/stubs"

# --- SSH signing setup keeps what is already there ---
H=$(new_home signers)
mkdir -m 700 "$H/.ssh"
printf '%s' 'other@example.invalid namespaces="git" ssh-ed25519 AAAAother' > "$H/.ssh/allowed_signers"
printf '%s\n' '[gpg "ssh"]' '    allowedSignersFile = /elsewhere/signers' > "$H/.gitconfig.local"
: > "$H/.ssh/id_ed25519_git"
check "signers: exits 0" run_install "$H"
check "signers: keeps the other line and appends the signer on a line of its own" \
  files_are 'other@example.invalid namespaces="git" ssh-ed25519 AAAAother
'"$SIGNER" "$H/.ssh/allowed_signers"
check "signers: leaves an existing allowedSignersFile alone" \
  files_are '[gpg "ssh"]
    allowedSignersFile = /elsewhere/signers' "$H/.gitconfig.local"
check "signers: with the key present, writes nothing to stderr" [ ! -s "$H.err" ]
check "signers: rerun exits 0" run_install "$H"
check "signers: rerun adds no duplicate" \
  files_are 'other@example.invalid namespaces="git" ssh-ed25519 AAAAother
'"$SIGNER" "$H/.ssh/allowed_signers"

# --- Codex and Cursor configs are merged into the live files ---
# The tracked Codex file owns one integer. Host tables stay byte-identical.
chmod g+w,o+w "$FIX/ssh/config"
printf '%s\n' '{"editor": {"vimMode": false}, "attribution": {"attributeCommitsToAgent": false, "attributePRsToAgent": false}}' \
  > "$FIX/cursor/cli-config.json"
INSTALL="$FIX/install.sh"
baks() { find "$1" -name '*.bak' | wc -l | tr -d ' '; }

if [ "$parser" = yes ]; then
H=$(new_home merge)
mkdir -p "$H/.codex" "$H/.cursor"
LIVE_TOML='notify = ["/Users/me/notify", "turn-ended"]
model = "old-model"

[desktop]
mode = "queue"
old = 1

[marketplaces.x]
source = "/Users/me/x"

[projects."/Users/me/repo"]
trust_level = "trusted"'
printf '%s\n' "$LIVE_TOML" > "$H/.codex/config.toml"
chmod 600 "$H/.codex/config.toml"
printf '%s\n' '{"version": 1, "editor": {"vimMode": true, "extra": 1}, "attribution": {"attributeCommitsToAgent": true}}' \
  > "$H/.cursor/cli-config.json"
check "merge: exits 0" run_install "$H"
check "merge: adds the root limit and preserves all host text" \
  files_are "project_doc_max_bytes = 65536
$LIVE_TOML" "$H/.codex/config.toml"
check "merge: makes the linked ssh config writable only by its owner" only_owner_writes "$FIX/ssh/config"
check "merge: keeps the Codex config readable only by its owner" \
  test "$(ls -l "$H/.codex/config.toml" | cut -c1-10)" = -rw-------
check "merge: keeps the old Codex config as a backup" files_are "$LIVE_TOML" "$H"/.codex/config.toml.*.bak
if command -v jq >/dev/null; then
  check "merge: keeps the Cursor CLI's own keys and sets the tracked ones" \
    files_are '{
  "version": 1,
  "editor": {
    "vimMode": false,
    "extra": 1
  },
  "attribution": {
    "attributeCommitsToAgent": false,
    "attributePRsToAgent": false
  }
}' "$H/.cursor/cli-config.json"
  check "merge: reports two backups" [ "$(count 'backed up' "$H.out")" -eq 2 ]
else
  pass "merge: Cursor CLI config: skipped, jq not installed"
fi
cp "$H/.codex/config.toml" "$H.toml"
cp "$H/.cursor/cli-config.json" "$H.json"
BAKS=$(baks "$H")
check "merge rerun: exits 0" run_install "$H"
check "merge rerun: leaves the Codex config byte-identical" cmp -s "$H/.codex/config.toml" "$H.toml"
check "merge rerun: leaves the Cursor CLI config byte-identical" cmp -s "$H/.cursor/cli-config.json" "$H.json"
check "merge rerun: makes no new backup" [ "$(baks "$H")" -eq "$BAKS" ]

H=$(new_home merge-tables-only)
mkdir -p "$H/.codex"
printf '%s\n' '[projects."/Users/me/repo"]' 'trust_level = "trusted"' > "$H/.codex/config.toml"
check "merge, no live top-level keys: exits 0" run_install "$H"
check "merge, no live top-level keys: puts the tracked keys above the first table" \
  files_are 'project_doc_max_bytes = 65536
[projects."/Users/me/repo"]
trust_level = "trusted"' "$H/.codex/config.toml"

echo '[desktop]' >> "$FIX/codex/config.toml"
refuse "CFG-02: unsupported tracked table"
fi

# Without jq, an existing Cursor CLI config is left alone with a warning. The PATH
# holds only the commands install.sh needs, and no jq.
cp "$REPO/codex/config.toml" "$FIX/codex/config.toml"
mkdir "$TMP/stubs-nojq"
for c in sh cat rmdir readlink dirname basename date mkdir mv ln cp cmp awk rm chmod grep tail mktemp; do ln -s "$(command -v "$c")" "$TMP/stubs-nojq/$c"; done
cp "$TMP/stubs/git" "$TMP/stubs-nojq/git"
H=$(new_home nojq)
mkdir -p "$H/.cursor"
printf '%s\n' '{"version": 1}' > "$H/.cursor/cli-config.json"
BIN="$TMP/stubs-nojq" SYS="$TMP/stubs-nojq"
check "no jq: exits 0" run_install "$H"
BIN="$TMP/stubs" SYS=/usr/bin:/bin
check "no jq: warns on stderr" grep -q '^jq not found; skipping the merge of cursor/cli-config.json' "$H.err"
check "no jq: leaves the Cursor CLI config unchanged" files_are '{"version": 1}' "$H/.cursor/cli-config.json"
check "no jq: still installs the Codex config" grep -qx 'project_doc_max_bytes = 65536' "$H/.codex/config.toml"
INSTALL="$REPO/install.sh"

# Fail or race the copy after preflight. Use the same entry point as a fresh install.
mkdir "$TMP/copy-stubs"
cat > "$TMP/copy-stubs/cp" <<'STUB'
#!/bin/sh
for target do :; done
case $HOME in
  */copy-short) echo partial > "$target"; exit 1 ;;
  */copy-wrong) echo partial > "$target"; exit 0 ;;
  */copy-race)
    echo concurrent > "$HOME/.codex/config.toml"
    ;;
  */copy-changed)
    /bin/ln -sfn changed "$HOME/.codex/config.toml"
    ;;
  */copy-cursor)
    case $target in */cli-config.json) echo partial > "$target"; exit 1 ;; esac
    ;;
esac
exec /bin/cp "$@"
STUB
cat > "$TMP/copy-stubs/ln" <<'STUB'
#!/bin/sh
case $HOME in */copy-publish) exit 1 ;; esac
exec /bin/ln "$@"
STUB
chmod +x "$TMP/copy-stubs/cp" "$TMP/copy-stubs/ln"
BIN="$TMP/copy-stubs:$TMP/stubs"
for scenario in short wrong; do
  H=$(new_home "copy-$scenario")
  check "HOME-02: rejects a $scenario copy" status_is 1 run_install "$H"
  check "HOME-02: no partial settings or staging files" empty_dir "$H/.codex"
done
H=$(new_home copy-race)
check "HOME-02: refuses a concurrent creation" status_is 1 run_install "$H"
check "HOME-02: keeps the concurrent file" files_are concurrent "$H/.codex/config.toml"
H=$(new_home copy-changed)
mkdir "$H/.codex"
ln -s previous "$H/.codex/config.toml"
check "HOME-02: rejects a changed link" status_is 1 run_install "$H"
check "HOME-02: leaves the changed link in place" test "$(readlink "$H/.codex/config.toml" || true)" = changed
H=$(new_home copy-publish)
mkdir "$H/.codex"
ln -s previous "$H/.codex/config.toml"
check "HOME-02: failed publication" status_is 1 run_install "$H"
check "HOME-02: restores the old link" test "$(readlink "$H/.codex/config.toml" || true)" = previous
H=$(new_home copy-cursor)
mkdir "$H/.cursor"
ln -s previous "$H/.cursor/cli-config.json"
check "HOME-02: failed approved copy" status_is 1 run_install "$H" --apply-policy
check "HOME-02: previous Cursor link still in place" test "$(readlink "$H/.cursor/cli-config.json" || true)" = previous
BIN="$TMP/stubs"
check "HOME-02: retry after a failed copy" run_install "$H" --apply-policy
check "HOME-02: exact Cursor copy after retry" cmp -s "$REPO/cursor/cli-config.json" "$H/.cursor/cli-config.json"
check "HOME-02: private copy" test "$(ls -l "$H/.cursor/cli-config.json" | cut -c1-10)" = -rw-------
check "HOME-02: retry preserves original link" test -L "$H"/.cursor/cli-config.json.*.bak

# Change later destinations while the installer creates earlier links.
mkdir "$TMP/link-stubs"
cat > "$TMP/link-stubs/ln" <<'STUB'
#!/bin/sh
case "$HOME:$*" in
  */late-policy:*"/.gitignore_global") echo local > "$HOME/.claude/settings.json" ;;
  */late-parent:*"/.zshrc") /bin/ln -s "$HOME/other" "$HOME/.config" ;;
  */link-fail-*:*"/.zshrc") exit 1 ;;
  */link-missing:*"/.zshrc") exit 0 ;;
  */link-race:*"/.zshrc") echo newer > "$HOME/.zshrc"; exit 1 ;;
  */link-wrong:*"/.zshrc") exec /bin/ln -s other "$HOME/.zshrc" ;;
esac
exec /bin/ln "$@"
STUB
chmod +x "$TMP/link-stubs/ln"
BIN="$TMP/link-stubs:$TMP/stubs"
H=$(new_home late-policy)
check "AUTH-02: stop for a new Claude policy" status_is 1 run_install "$H"
check "AUTH-02: leave the new policy in place" files_are local "$H/.claude/settings.json"
check "AUTH-02: report the approval switch" grep -q -- '--apply-policy' "$H.err"
H=$(new_home late-parent)
mkdir "$H/other"
check "AUTH-02: reject a new parent link" status_is 1 run_install "$H"
check "AUTH-02: leave its destination empty" empty_dir "$H/other"

# A failed replacement should leave the old target usable when possible.
for scenario in fail-file missing; do
  H=$(new_home "link-$scenario")
  echo original > "$H/.zshrc"
  check "HOME-03: detect $scenario" status_is 1 run_install "$H"
  check "HOME-03: restore the original after $scenario" files_are original "$H/.zshrc"
  check "HOME-03: report recovery after $scenario" grep -q 'Restored .*\.zshrc' "$H.err"
done
H=$(new_home link-fail-directory)
mkdir "$H/.zshrc"
echo saved > "$H/.zshrc/inside"
check "HOME-03: linking over a directory fails" status_is 1 run_install "$H"
check "HOME-03: recover the entire directory" files_are saved "$H/.zshrc/inside"
H=$(new_home link-fail-symlink)
ln -s previous "$H/.zshrc"
check "HOME-03: linking over a dangling link fails" status_is 1 run_install "$H"
check "HOME-03: restore the dangling link itself" test "$(readlink "$H/.zshrc" || true)" = previous
for scenario in race wrong; do
  H=$(new_home "link-$scenario")
  echo original > "$H/.zshrc"
  check "HOME-03: stop on $scenario at the target" status_is 1 run_install "$H"
  check "HOME-03: preserve backup after $scenario" files_are original "$H"/.zshrc.*.bak
  if [ "$scenario" = race ]; then
    check "HOME-03: preserve the new file" files_are newer "$H/.zshrc"
  else
    check "HOME-03: preserve the unexpected link" test "$(readlink "$H/.zshrc" || true)" = other
  fi
done
BIN="$TMP/stubs"
H=$(new_home newline-policy)
mkdir "$H/.claude"
ln -s "$REPO/claude/settings.json
" "$H/.claude/settings.json"
refuse "AUTH-02: trailing newline changes the Claude link"

# --- Existing symlinks are replaced ---
H=$(new_home relink)
mkdir -p "$H/.config"
ln -s /nonexistent "$H/.zshrc"
ln -s /nonexistent "$H/.config/starship.toml"
check "relink: exits 0" run_install "$H"
check "relink: replaces stale symlinks" links_ok "$H"
check "relink: preserves foreign symlinks" test -L "$H"/.zshrc.*.bak

# --- Existing files and directories are moved aside, not lost ---
H=$(new_home existing)
mkdir -p "$H/.config" "$H/.claude/skills/resolve-issue" "$H/.local/bin" "$H/.agents/skills"
echo personal > "$H/.claude/skills/resolve-issue/SKILL.md"
echo original > "$H/.local/bin/dotfiles"
echo previous > "$H/.local/bin/agents"
mkdir -p "$H/.claude/rules"
echo personal > "$H/.claude/rules/before-a-pr.md"
echo saved > "$H/.agents/skills/resolve-issue"
echo 'my zshrc' > "$H/.zshrc"
echo 'my zprofile' > "$H/.zprofile"
echo 'my gitconfig' > "$H/.gitconfig"
mkdir "$H/.gitignore_global"
echo 'my file' > "$H/.gitignore_global/inside"
echo '{"theme": "dark"}' > "$H/.claude/settings.json"
refuse "AUTH-01: protect local Claude policy"
check "existing: exits 0" run_install "$H" --apply-policy
check "existing: links all twelve targets into the repo" links_ok "$H"
check "existing: keeps the old ~/.zshrc as a backup" grep -qsx 'my zshrc' "$H"/.zshrc.*.bak
check "existing: keeps the old ~/.zprofile as a backup" grep -qsx 'my zprofile' "$H"/.zprofile.*.bak
check "existing: keeps the old ~/.gitconfig as a backup" grep -qsx 'my gitconfig' "$H"/.gitconfig.*.bak
check "existing: moves a directory out of the way intact" test -f "$H"/.gitignore_global.*.bak/inside
check "existing: keeps the old ~/.claude/settings.json as a backup" \
  grep -qsx '{"theme": "dark"}' "$H"/.claude/settings.json.*.bak
check "existing: preserves the old command" grep -qsx original "$H"/.local/bin/dotfiles.*.bak
check "existing: leaves an unrelated agents command in place" grep -qsx previous "$H/.local/bin/agents"
check "existing: leaves personal Claude rules in place" grep -qsx personal "$H/.claude/rules/before-a-pr.md"
check "existing: preserves the Codex skill" grep -qsx saved "$H"/.agents/skills/resolve-issue.*.bak
check "existing: preserves the Claude skill" grep -qsx personal "$H"/.claude/skills/resolve-issue.*.bak/SKILL.md
check "existing: reports each backup" [ "$(count 'backed up' "$H.out")" -eq 8 ]
check "existing: rerun makes no further backups" run_install "$H"
check "existing: rerun reports no backups" [ "$(count 'backed up' "$H.out")" -eq 0 ]

# Simulate a writer taking the selected backup name just before the move.
mkdir "$TMP/backup-stubs"
cat > "$TMP/backup-stubs/mv" <<'STUB'
#!/bin/sh
case "$HOME" in */no-move) exit 1 ;; esac
for target do :; done
case "$target" in
  "$HOME"/.zshrc.*.bak)
    case "$HOME" in
      */arrival-file) echo concurrent > "$target" ;;
      */arrival-link) ln -s elsewhere "$target" ;;
      */arrival-dir) mkdir "$target" ;;
    esac
    ;;
esac
case $0 in
  */python3) exec "$(dirname "$0")/real-python" "$@" ;;
  *) exec /bin/mv "$@" ;;
esac
STUB
chmod +x "$TMP/backup-stubs/mv"
if command -v python3 >/dev/null; then
  ln -s "$(command -v python3)" "$TMP/backup-stubs/real-python"
  ln -s mv "$TMP/backup-stubs/python3"
fi
BIN="$TMP/backup-stubs:$TMP/stubs"
H=$(new_home no-move)
echo original > "$H/.zshrc"
refuse "HOME-04: unavailable backup helper"
for scenario in file link dir; do
  H=$(new_home "arrival-$scenario")
  echo original > "$H/.zshrc"
  check "HOME-04: stop on a late $scenario" status_is 1 run_install "$H"
  check "HOME-04: keep the original in place after a late $scenario" files_are original "$H/.zshrc"
  check "HOME-04: never claim a skipped backup" test "$(count 'backed up' "$H.out")" -eq 0
  case "$scenario" in
    file) check "HOME-04: preserve the concurrent file" files_are concurrent "$H"/.zshrc.*.bak ;;
    link) check "HOME-04: preserve the dangling link" test "$(readlink "$H"/.zshrc.*.bak || true)" = elsewhere ;;
    dir) check "HOME-04: never move inside a new directory" empty_dir "$H"/.zshrc.*.bak ;;
  esac
done
BIN="$TMP/stubs"

# A second backup within the same second must leave every earlier file intact.
if [ "$parser" = yes ]; then
H=$(new_home collision)
mkdir -p "$H/.codex" "$H/.cursor" "$TMP/fixed-clock"
printf '%s\n' '#!/bin/sh' 'echo 20260101010101' > "$TMP/fixed-clock/date"
chmod +x "$TMP/fixed-clock/date"
echo original > "$H/.zshrc"
echo earlier > "$H/.zshrc.20260101010101.bak"
ln -s absent "$H/.zshrc.20260101010101.1.bak"
echo 'model = "local"' > "$H/.codex/config.toml"
echo previous > "$H/.codex/config.toml.20260101010101.bak"
echo reserved > "$H/.codex/config.toml.20260101010101.new"
ln -s absent "$H/.cursor/cli-config.json"
mkdir "$H/.cursor/cli-config.json.20260101010101.bak"
BIN="$TMP/fixed-clock:$TMP/stubs"
check "collision: install succeeds" run_install "$H" --apply-policy
BIN="$TMP/stubs"
check "collision: leaves earlier backup intact" files_are earlier "$H/.zshrc.20260101010101.bak"
check "collision: preserves dangling link" test -L "$H/.zshrc.20260101010101.1.bak"
check "collision: saves current file" files_are original "$H/.zshrc.20260101010101.2.bak"
check "collision: preserves original config backup" files_are previous "$H/.codex/config.toml.20260101010101.bak"
check "collision: saves pre-merge config" files_are 'model = "local"' "$H/.codex/config.toml.20260101010101.1.bak"
check "collision: preserves existing temporary path" files_are reserved "$H/.codex/config.toml.20260101010101.new"
check "collision: leaves existing directory empty" empty_dir "$H/.cursor/cli-config.json.20260101010101.bak"
check "collision: backs up config symlink beside directory" test -L "$H/.cursor/cli-config.json.20260101010101.1.bak"

fi

# --- A relative invocation ignores CDPATH ---
# With CDPATH exported, `cd dotfiles` can land in another directory of the same name
# and print it, which would corrupt every link target.
H=$(new_home cdpath)
mkdir -p "$TMP/decoy/$(basename "$REPO")"
cdpath_install() {
  (cd "$(dirname "$REPO")" && env -i HOME="$H" PATH="$BIN:/usr/bin:/bin" STUB_LOG="$H.log" REAL_GIT="$REAL_GIT" \
    CDPATH="$TMP/decoy" sh "$(basename "$REPO")/install.sh") > "$H.out" 2> "$H.err"
}
check "cdpath: exits 0" cdpath_install
check "cdpath: links point into the repo" links_ok "$H"

# --- Arguments are checked before anything changes ---
# A home with a file, a stale link and a directory at link targets, so a stray link,
# backup or edit changes its tree.
H=$(new_home badarg)
mkdir -p "$H/.config" "$H/.gitignore_global"
echo 'my zshrc' > "$H/.zshrc"
ln -s /nonexistent "$H/.gitconfig"
BEFORE=$(tree "$H")
for args in --tool foo -x --TOOLS '' '--tools extra' 'foo --tools'; do
  # shellcheck disable=SC2086  # split on purpose: '--tools extra' is two arguments
  [ -n "$args" ] && set -- $args || set -- ''
  check "bad arguments [$args]: exits 2" status_is 2 run_install "$H" "$@"
  check "bad arguments [$args]: prints usage on stderr" grep -q '^usage:' "$H.err"
  check "bad arguments [$args]: leaves \$HOME byte-identical" test "$(tree "$H")" = "$BEFORE"
done
H=$(new_home help)
check "--help: exits 0" run_install "$H" --help
check "--help: prints usage" grep -q '^usage:' "$H.out"
check "--help: leaves \$HOME untouched" empty_dir "$H"

# --- --tools ---
H=$(new_home tools)
mkdir -p "$H/homebrew/share" && chmod 777 "$H/homebrew/share"
check "tools: exits 0" run_install "$H" --tools
check "tools: installs the optional tools with brew" \
  grep -qx 'brew install starship fzf zoxide fd eza bat zsh-completions nvm uv gh' "$H.log"
check "tools: makes Homebrew's share dir writable only by its owner" \
  only_owner_writes "$H/homebrew/share"

# Homebrew may have installed some tools, so a failure must not leave share/ insecure.
H=$(new_home tools-failed)
mkdir -p "$H/homebrew/share" && chmod 777 "$H/homebrew/share"
check "tools, failed brew install: exits 1" status_is 1 run_install "$H" --tools
check "tools, failed brew install: still makes share writable only by its owner" \
  only_owner_writes "$H/homebrew/share"
check "tools, failed brew install: reports the failure" grep -q '^brew install failed' "$H.err"
check "tools, failed brew install: never claims to be done" test "$(count '^Done' "$H.out")" -eq 0
check "tools, failed brew install: keeps the links" links_ok "$H"

H=$(new_home nobrew)
BIN="$TMP/stubs-nobrew"
check "tools without brew: exits 0" run_install "$H" --tools
BIN="$TMP/stubs"
check "tools without brew: still links" links_ok "$H"
check "tools without brew: warns on stderr" grep -q 'Homebrew not found' "$H.err"

echo
if [ "$fails" -eq 0 ]; then echo "all install.sh tests passed"; else echo "$fails install.sh test(s) failed"; exit 1; fi
