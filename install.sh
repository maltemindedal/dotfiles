#!/bin/sh
# Symlink the macOS dotfiles, agent and SSH config into $HOME, set up SSH commit
# signing and install the zsh plugins.
# Idempotent: safe to re-run after `git pull`. A real file or directory already at a
# link's location is moved aside to <name>.<timestamp>.bak rather than deleted.
#
#   ./install.sh          symlinks + plugins
#   ./install.sh --tools  additionally `brew install` the optional CLI tools
set -eu

# Check the arguments before changing anything.
usage() { echo "usage: $0 [--tools] [--apply-policy]"; }
TOOLS='' POLICY=no
case "$#:${1:-}" in
  1:-h | 1:--help) usage; exit 0 ;;
esac
for arg in "$@"; do
  case "$arg" in
    --tools) [ -z "$TOOLS" ] || { usage >&2; exit 2; }; TOOLS=1 ;;
    --apply-policy) [ "$POLICY" = no ] || { usage >&2; exit 2; }; POLICY=yes ;;
    *) usage >&2; exit 2 ;;
  esac
done

# A calling hook can redirect even git -C to a different worktree or index.
# Discover and clear its repository context before changing the home.
# The old ~/.gitconfig may be invalid until the installer backs it up.
git_vars=$(GIT_CONFIG_GLOBAL=/dev/null git rev-parse --local-env-vars) || exit 1
while IFS= read -r name; do
  case $name in GIT_*) unset "$name" ;; esac
done <<EOF
$git_vars
EOF

REPO="$(CDPATH='' cd "$(dirname "$0")" && pwd)"
STAMP="$(date +%Y%m%d%H%M%S)"

# Neither POSIX mv nor macOS mv -n protects every kind of destination.
move_exclusive() { python3 -IB "$REPO/lib/move.py" "$@"; }

backup() {
  # Two changes in one second can share a timestamp. A dangling link also occupies a name.
  destination="$1.$STAMP.bak"
  suffix=0
  while [ -e "$destination" ] || [ -L "$destination" ]; do
    suffix=$((suffix + 1))
    destination="$1.$STAMP.$suffix.bak"
  done
  move_exclusive "$1" "$destination" || fail "Could not back up $1 to $destination"
  echo "backed up $1 to $destination"
}

fail() { echo "$*" >&2; exit 1; }

# Only cooperating installers share this lock. Close both apps before installing.
case ${HOME:?} in /|*/|[!/]*) fail "Use an absolute home directory without a trailing slash." ;; esac
LOCK="$HOME/.dotfiles-install.lock"
(umask 077 && mkdir "$LOCK") || fail "Check for another installer before removing $LOCK."
trap 'rmdir "$LOCK"' EXIT
trap 'exit 1' HUP INT TERM

parents() {
  parent=${1%/*}
  while [ "$parent" != "$HOME" ]; do
    [ ! -L "$parent" ] && { [ ! -e "$parent" ] || [ -d "$parent" ]; } ||
      fail "Expected a directory at $parent"
    parent=${parent%/*}
  done
}

# Read only the specified files even if the old ~/.gitconfig is malformed.
read_config() { GIT_CONFIG_GLOBAL=/dev/null git config -f "$@"; }

SIGNERS="$HOME/.ssh/allowed_signers"
EMAIL="$(read_config "$REPO/git/.gitconfig" user.email)"
KEY="$(read_config "$REPO/git/.gitconfig" user.signingkey)"
SIGNER="$EMAIL namespaces=\"git\" ${KEY#key::}"
LOCAL="$HOME/.gitconfig.local"

signing_path() {
  parents "$1"
  [ ! -L "$1" ] && { [ ! -e "$1" ] || [ -f "$1" ]; } ||
    fail "Expected a regular file at $1"
}

check_signing() {
  signing_path "$SIGNERS"
  signing_path "$LOCAL"
  seed_path=yes
  if [ -f "$LOCAL" ]; then
    read_config "$LOCAL" --includes -l >/dev/null ||
      fail "Could not read ~/.gitconfig.local and its includes."
    if read_config "$LOCAL" --includes --get gpg.ssh.allowedSignersFile >/dev/null; then
      seed_path=no
    else
      [ "$?" -eq 1 ] || fail "Could not check gpg.ssh.allowedSignersFile in $LOCAL"
    fi
  fi

  # A failed read must never look like a missing signer or a newline.
  addition=$SIGNER
  if [ -s "$SIGNERS" ]; then
    if grep -xF -- "$SIGNER" "$SIGNERS" >/dev/null; then
      addition=''
    else
      [ "$?" -eq 1 ] || fail "Could not read $SIGNERS"
      last=$(tail -c 1 "$SIGNERS") || fail "Could not read the last byte of $SIGNERS"
      if [ -n "$last" ]; then
        addition="
$SIGNER"
      fi
    fi
  fi
}
check_signing

# A concurrent target must survive even if it appears during recovery.
restore_backup() {
  parents "$1"
  if ! move_exclusive "$destination" "$1"; then
    fail "Could not restore $1. Check the backup at $destination."
  fi
  printf 'Restored %s after failed installation.\n' "$1" >&2
}

link_matches() {
  [ -L "$2" ] || return 1
  # The sentinel keeps trailing newlines in the target through substitution.
  target=$(readlink -n "$2" && printf .) || fail "Could not read link at $2"
  [ "$target" = "$REPO/$1." ]
}

link() {
  [ -e "$REPO/$1" ] || fail "Missing source $1"
  parents "$2"
  if [ "$PHASE" != check ]; then
    mkdir -p "$(dirname "$2")"
    parents "$2"
  fi
  action=create
  if link_matches "$1" "$2"; then
    action=keep
  elif [ -e "$2" ] || [ -L "$2" ]; then
    if [ "$1" = claude/settings.json ] && [ "$POLICY" != yes ]; then
      fail "Review Claude settings before replacing $2 with --apply-policy."
    fi
    action=replace
    NEEDS_MOVE=yes
  fi
  if [ "$PHASE" = check ]; then return; fi

  if [ "$action" = replace ]; then backup "$2"; fi
  if [ "$action" != keep ]; then
    if ! ln -s "$REPO/$1" "$2" || ! link_matches "$1" "$2"; then
      if [ "$action" = replace ]; then restore_backup "$2"; fi
      fail "Could not install link at $2"
    fi
  fi
  printf '%-45s -> %s\n' "$2" "$1"
}

links() {
link dotfiles                "$HOME/.local/bin/dotfiles"
link .agents/skills/resolve-issue "$HOME/.agents/skills/resolve-issue"
link .agents/skills/resolve-issue "$HOME/.claude/skills/resolve-issue"
link shell/.zshrc           "$HOME/.zshrc"
link shell/.zprofile        "$HOME/.zprofile"
link shell/starship.toml    "$HOME/.config/starship.toml"
link git/.gitconfig         "$HOME/.gitconfig"
link git/.gitignore_global  "$HOME/.gitignore_global"
link claude/settings.json   "$HOME/.claude/settings.json"
link agents/AGENTS.md       "$HOME/.claude/CLAUDE.md"
link agents/AGENTS.md       "$HOME/.codex/AGENTS.md"

link ssh/config             "$HOME/.ssh/config"
}

# Verify the copy before moving a previous link. No parser is needed here.
copy_settings() (
  parent=${2%/*}
  mkdir -p "$parent"
  umask 077
  stage=$(mktemp -d "$parent/.dotfiles-XXXXXXXX")
  candidate="$stage/${2##*/}"
  trap 'rm -f "$candidate"; rmdir "$stage"' EXIT
  cp "$REPO/$1" "$candidate" || fail "Could not stage $2"
  chmod 600 "$candidate"
  cmp -s "$REPO/$1" "$candidate" || fail "Could not verify $2"

  if [ "$3" != absent ]; then
    [ -L "$2" ] && [ "$(readlink "$2" && printf .)" = "$3" ] ||
      fail "Settings link changed during installation: $2"
    backup "$2"
  fi
  # The directory form of ln reserves the exact basename without clobbering
  # a file that arrived after preflight. The trap drops the staging name.
  if ! ln "$candidate" "$parent/"; then
    if [ "$3" != absent ]; then restore_backup "$2"; fi
    fail "Could not publish $2"
  fi
  printf '%-45s <- %s (copied)\n' "$2" "$1"
)

# Collect existing files for a single preflight. Clean installs need no parser.
merge() {
  if [ "$PHASE" = copy ]; then
    [ -n "$4" ] || return 0
    copy_settings "$2" "$3" "$4"
    return
  fi
  [ -f "$REPO/$2" ] || fail "Missing source $2"
  parents "$3"
  if [ -L "$3" ] || [ ! -e "$3" ]; then
    if [ "$1" = json ] && [ -L "$3" ] && [ "$POLICY" != yes ]; then
      fail "Review the Cursor link before replacing $3 with --apply-policy."
    fi
    previous=absent
    # Keep trailing newlines in the link text when comparing it after staging.
    if [ -L "$3" ]; then
      NEEDS_MOVE=yes
      previous=$(readlink "$3" && printf .)
    fi
    if [ "$1" = toml ]; then COPY_TOML=$previous; else COPY_JSON=$previous; fi
  elif [ ! -f "$3" ]; then
    fail "Expected a regular file at $3"
  elif cmp -s "$REPO/$2" "$3"; then
    printf '%-45s <- %s (up to date)\n' "$3" "$2"
  elif [ "$1" = json ] && ! command -v jq >/dev/null; then
    echo "jq not found; skipping the merge of $2 into $3." >&2
    SKIPPED=yes
  elif [ "$1" = toml ]; then
    TOML=$2 TOML_TARGET=$3
  else
    JSON=$2 JSON_TARGET=$3
  fi
}

settings() {
merge toml codex/config.toml      "$HOME/.codex/config.toml" "$COPY_TOML"
merge json cursor/cli-config.json "$HOME/.cursor/cli-config.json" "$COPY_JSON"
}

PLUGINS="$HOME/.zsh/plugins"
plugin_matches() { # <directory> <name> <revision>
  [ -d "$1/.git" ] &&
    [ -f "$1/$2.zsh" ] && [ ! -L "$1/$2.zsh" ] && [ -s "$1/$2.zsh" ] &&
    [ "$(git -C "$1" rev-parse --verify HEAD)" = "$3" ] &&
    git -C "$1" ls-files --error-unmatch -- "$2.zsh" >/dev/null 2>&1 &&
    git -C "$1" diff --quiet HEAD -- '*.zsh'
}

plugin() {
  dir="$PLUGINS/$1"
  url="https://github.com/zsh-users/$1"
  if [ "$PHASE" = check ]; then
    parents "$dir"
    if [ -e "$dir" ] || [ -L "$dir" ]; then
      [ -f "$dir/$1.zsh" ] || fail "Missing $dir/$1.zsh. Check the existing directory."
    fi
    return
  fi
  if [ -d "$dir" ]; then
    echo "plugin $1 already present"
    if ! plugin_matches "$dir" "$1" "$2"; then
      echo "Review local plugin $1 against $2. Left it unchanged." >&2
    fi
    return
  fi
  mkdir -p "$PLUGINS"
  # Fetch privately so an interrupted download never becomes a startup script.
  stage=$(mktemp -d "$PLUGINS/.$1.XXXXXXXX")
  echo "Preparing $1 at $2 in $stage"
  git -C "$stage" init -q
  git -C "$stage" remote add origin "$url"
  git -C "$stage" fetch --quiet --depth 1 origin "$2"
  git -C "$stage" checkout -q --detach "$2"
  plugin_matches "$stage" "$1" "$2" || fail "Could not verify $1 at $2 in $stage"
  if [ -e "$dir" ] || [ -L "$dir" ]; then fail "Plugin appeared at $dir"; fi
  mv "$stage" "$dir"
}

plugins() {
  plugin zsh-autosuggestions 85919cd1ffa7d2d5412f6d3fe437ebdbeeec4fc5
  plugin zsh-syntax-highlighting 0bfcb582e71d3abe604ce67bc0fe5a21f377507e
}

PHASE=check
NEEDS_MOVE=no
plugins
COPY_TOML='' COPY_JSON='' TOML='' JSON='' SKIPPED=''
links
settings
if [ "$NEEDS_MOVE" = yes ]; then
  move_exclusive --check || fail "Backing up existing targets needs Python 3 with exclusive rename support."
fi
set --
if [ -n "$TOML" ]; then set -- "$@" toml "$REPO/$TOML" "$TOML_TARGET"; fi
if [ -n "$JSON" ]; then set -- "$@" json "$REPO/$JSON" "$JSON_TARGET"; fi
if [ "$#" -gt 0 ]; then
  command -v python3 >/dev/null || fail "Existing settings need Python 3."
  python3 -B "$REPO/lib/settings.py" "$STAMP" "$POLICY" "$@"
fi
PHASE=copy
settings
chmod go-w "$REPO/ssh/config"
[ -d "$HOME/.ssh" ] || (umask 077 && mkdir "$HOME/.ssh")
links

# allowed_signers also holds lines this repo does not track, so append the
# signer from git/.gitconfig and never replace the file.
check_signing
if [ -n "$addition" ]; then
  signing_path "$SIGNERS"
  printf '%s\n' "$addition" >> "$SIGNERS"
  printf '%-45s <- %s (added)\n' "$SIGNERS" "$EMAIL"
else
  printf '%-45s <- %s (already there)\n' "$SIGNERS" "$EMAIL"
fi

if [ "$seed_path" = no ]; then
  printf '%-45s <- gpg.ssh.allowedSignersFile (kept)\n' "$LOCAL"
else
  signing_path "$LOCAL"
  # shellcheck disable=SC2088  # git expands ~/ in this path itself
  git config -f "$LOCAL" gpg.ssh.allowedSignersFile '~/.ssh/allowed_signers'
  printf '%-45s <- gpg.ssh.allowedSignersFile (set)\n' "$LOCAL"
fi

if [ ! -f "$HOME/.ssh/id_ed25519_git" ]; then
  echo "No signing key at ~/.ssh/id_ed25519_git, so git cannot sign commits. Restore the private key there, then run: chmod 600 ~/.ssh/id_ed25519_git && /usr/bin/ssh-add --apple-use-keychain ~/.ssh/id_ed25519_git" >&2
fi

plugins

if [ -n "$TOOLS" ]; then
  if command -v brew >/dev/null; then
    # A failed install can still leave some tools behind, so fix share/ before exiting.
    set +e
    brew install starship fzf zoxide fd eza bat zsh-completions nvm uv gh
    brew_status=$?
    set -e
    if [ "$brew_status" -ne 0 ]; then
      echo "brew install failed. The links and plugins are installed. Fix the error above, then rerun with --tools." >&2
    fi
    # Homebrew leaves share/ group-writable, and compinit aborts on a group-writable
    # parent of an fpath entry such as share/zsh-completions.
    chmod go-w "$(brew --prefix)/share"
    [ "$brew_status" -eq 0 ] || exit 1
  else
    echo "Homebrew not found; skipping --tools. See docs/getting-started.md." >&2
  fi
fi

echo
if [ -n "$SKIPPED" ]; then echo "Incomplete: Cursor settings skipped."; exit 0; fi
echo "Done. Run 'exec zsh' to reload. Machine-specific settings go in ~/.zshrc.local and ~/.gitconfig.local."
