#!/bin/sh
# Tests for shell/.zshrc. Each case starts zsh against a throwaway $HOME with a clean
# environment and PATH=/usr/bin:/bin, so none of the optional tools is found and the
# real home directory is untouched. Needs zsh.
#
#   sh tests/zshrc_test.sh
# shellcheck disable=SC2016  # zsh code is passed to zsh in single quotes on purpose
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
no_stderr() { [ -z "$("$@" 2>&1 >/dev/null)" ]; }

# fresh_home <name>: create a home directory with ~/.zshrc linked to the repo copy.
fresh_home() {
  mkdir "$TMP/$1" && ln -s "$REPO/shell/.zshrc" "$TMP/$1/.zshrc" && printf '%s\n' "$TMP/$1"
}
# new_home <name>: a fresh home plus the completion dump the basic home built, so its
# first start skips the full compinit, which is most of this suite's run time. The
# compiled dump is copied last because zsh ignores one that is older than the dump.
new_home() {
  fresh_home "$1" && cp "$TMP/basic/.zcompdump" "$TMP/$1/" && cp "$TMP/basic/.zcompdump.zwc" "$TMP/$1/"
}
# zi <home> <command>: run <command> in an interactive zsh.
zi() { env -i HOME="$1" PATH=/usr/bin:/bin TERM=dumb zsh -i -c "$2"; }

# fake_node <home> <version>...: install stub Node versions where nvm keeps them.
fake_node() {
  h=$1; shift
  for v; do
    mkdir -p "$h/.nvm/versions/node/$v/bin"
    printf '#!/bin/sh\n' > "$h/.nvm/versions/node/$v/bin/node"
    chmod +x "$h/.nvm/versions/node/$v/bin/node"
  done
}
# nvm_alias <home> <name> <value>: write an nvm alias file.
nvm_alias() { mkdir -p "$(dirname "$1/.nvm/alias/$2")" && printf '%s\n' "$3" > "$1/.nvm/alias/$2"; }
# first_path <home>: print the first PATH entry of an interactive shell.
first_path() { zi "$1" 'print -r -- $path[1]'; }

# --- Startup, aliases, PATH ---
H=$(fresh_home basic)
check "startup: writes nothing to stderr" no_stderr zi "$H" true
check "startup: sourcing ~/.zshrc returns 0" env -i HOME="$H" PATH=/usr/bin:/bin zsh -c 'source ~/.zshrc'
check "startup: an interactive shell's first status is 0" zi "$H" exit
check "aliases: defined in interactive shells" test "$(zi "$H" 'alias gs')" = "gs='git status'"
check "aliases: ls falls back to ls -G without eza" test "$(zi "$H" 'alias ls')" = "ls='ls -G'"
check "PATH: prepends ~/.local/bin, bun and pnpm in order" \
  test "$(zi "$H" 'print -r -- $path[1,3]')" = "$H/.local/bin $H/.bun/bin $H/Library/pnpm/bin"
check "PATH: reloading does not duplicate entries" \
  test "$(zi "$H" 'source ~/.zshrc; print -r -- ${#${(M)path:#$HOME/.local/bin}}')" = 1

# Query the active keymap after startup, including any optional initialisation.
bindings=$(zi "$H" 'bindkey -lL main
  for key in "^[[A" "^[[B" "^[[1;3C" "^[[1;3D" "^[[H" "^[[F" "^[[3~"; do bindkey "$key"; done')
check "keybindings: Emacs mode, history search, word motion, Home, End and Delete" \
  test "$bindings" = 'bindkey -A emacs main
"^[[A" up-line-or-beginning-search
"^[[B" down-line-or-beginning-search
"^[[1;3C" forward-word
"^[[1;3D" backward-word
"^[[H" beginning-of-line
"^[[F" end-of-line
"^[[3~" delete-char'

# Run the documented secret example with a stub for the keychain command.
H=$(new_home local-secret)
sed -n '/^```sh$/,/^```$/p' "$REPO/docs/guides/machine-specific-overrides.md" |
  sed -n '/^# ~\/.zshrc.local$/,/^```$/p' | sed '$d' > "$H/.zshrc.local"
mkdir -p "$H/.local/bin"
printf '%s\n' '#!/bin/sh' 'echo dummy-secret' > "$H/.local/bin/security"
printf '%s\n' '#!/bin/sh' 'echo "$OPENAI_API_KEY $*"' > "$H/.local/bin/my-tool"
chmod +x "$H/.local/bin/security" "$H/.local/bin/my-tool"
check "secrets: the documented example passes the key to its command" \
  test "$(zi "$H" 'my-tool "a b"')" = "dummy-secret a b"
check "secrets: the documented example stays out of agent shells" \
  test "$(env -i HOME="$H" PATH=/usr/bin:/bin zsh -c 'source ~/.zshrc; whence -w my-tool; env' | grep -c -e OPENAI_API_KEY -e 'my-tool: function')" = 0
check "secrets: the documented example leaves no key in the shell that ran it" \
  test -z "$(zi "$H" 'my-tool >/dev/null; env; set' | grep -e OPENAI_API_KEY -e dummy-secret)"

# Exercise the documented local setup with and without Vite+.
H=$(new_home vite)
sed -n '/^if .*vite-plus\/env/,/^fi$/p' "$REPO/docs/guides/machine-specific-overrides.md" > "$H/.zshrc.local"
check "local: optional Vite+ absent" no_stderr env -i HOME="$H" PATH=/usr/bin:/bin zsh -c 'source ~/.zshrc'
check "local: missing Vite+ leaves status zero" env -i HOME="$H" PATH=/usr/bin:/bin zsh -c 'source ~/.zshrc'
mkdir -p "$H/.config/vite-plus"
echo 'VITE_LOADED=yes' > "$H/.config/vite-plus/env"
check "local: optional Vite+ present" env -i HOME="$H" PATH=/usr/bin:/bin zsh -c 'source ~/.zshrc && [[ $VITE_LOADED == yes ]]'

# --- Completion dump ---
H=$(fresh_home completion)
echo 'skip_global_compinit=1' > "$H/.zshenv"   # Debian/Ubuntu: skip /etc/zsh/zshrc's compinit, as on macOS
zi "$H" true
check "completion: first start writes ~/.zcompdump" test -s "$H/.zcompdump"
check "completion: and compiles it to ~/.zcompdump.zwc" test -s "$H/.zcompdump.zwc"
check "completion: leaves no temporary files" test "$(cd "$H" && echo .zcompdump*)" = ".zcompdump .zcompdump.zwc"
check "completion: a later start loads completions" test "$(zi "$H" 'print -r -- ${+_comps[git]}')" = 1
mkdir -p "$H/.zsh/completions" && printf '#compdef fakecmd\n' > "$H/.zsh/completions/_fakecmd"
check "completion: a start within a day trusts the dump (compinit -C)" \
  test "$(zi "$H" 'print -r -- ${+_comps[fakecmd]}')" = 0
touch -t 200001010000 "$H/.zcompdump"
check "completion: a start after a day rebuilds the dump" \
  test "$(zi "$H" 'print -r -- ${+_comps[fakecmd]}')" = 1

# --- Every variable .zshrc sets ---
VARS=$(sed -n 's/^[[:space:]]*\(export \)\{0,1\}\([A-Z][A-Z0-9_]*\)=.*/\2/p' "$REPO/shell/.zshrc" | sort -u | tr '\n' ' ')
check "variables: found the variables .zshrc sets" test -n "$VARS"
# each_var <home> <zsh test on $v>: print each variable for which the test holds.
each_var() { (cd "$1" && zi "$1" "for v in $VARS; do $2 && print -r -- \$v; done; true"); }

H=$(new_home basic_vars)
empty=$(each_var "$H" '(( ${+parameters[$v]} )) && [[ -z ${(P)v} ]]')
check "variables: none is set empty when its tool is missing (set it inside the tool's guard)${empty:+: $empty}" \
  test -z "$empty"

H=$(new_home local)
for v in $VARS; do printf '%s=7\n' "$v"; done > "$H/.zshrc.local"
printf 'alias gs=custom\n' >> "$H/.zshrc.local"
lost=$(each_var "$H" '[[ ${(P)v} != 7 ]]')
check "local: ~/.zshrc.local overrides every variable (set it before the local file is sourced)${lost:+: $lost}" \
  test -z "$lost"
check "local: ~/.zshrc.local can override aliases" test "$(zi "$H" 'alias gs')" = "gs=custom"

# --- nvm default Node on PATH ---
H=$(new_home nvm_lts)
fake_node "$H" v22.1.0 v24.9.0 v24.21.0
nvm_alias "$H" default 'lts/*'
nvm_alias "$H" 'lts/*' lts/krypton
nvm_alias "$H" lts/krypton v24.21.0
check "nvm: follows default -> lts/* -> lts/krypton -> version" \
  test "$(first_path "$H")" = "$H/.nvm/versions/node/v24.21.0/bin"

H=$(new_home nvm_partial)
fake_node "$H" v9.11.2 v22.1.0 v24.9.0 v24.10.0
nvm_alias "$H" default 24
check "nvm: partial version picks the newest match numerically" \
  test "$(first_path "$H")" = "$H/.nvm/versions/node/v24.10.0/bin"

H=$(new_home nvm_node)
fake_node "$H" v9.11.2 v22.1.0 v24.10.0
nvm_alias "$H" default node
check "nvm: 'node' picks the newest installed version" \
  test "$(first_path "$H")" = "$H/.nvm/versions/node/v24.10.0/bin"

H=$(new_home nvm_system)
fake_node "$H" v24.10.0
nvm_alias "$H" default system
check "nvm: 'system' adds nothing to PATH" test "$(first_path "$H")" = "$H/.local/bin"

H=$(new_home nvm_missing)
fake_node "$H" v24.10.0
nvm_alias "$H" default v21.0.0
check "nvm: an uninstalled default adds nothing to PATH" test "$(first_path "$H")" = "$H/.local/bin"

H=$(new_home nvm_none)
fake_node "$H" v24.10.0
check "nvm: no default alias adds nothing to PATH" test "$(first_path "$H")" = "$H/.local/bin"

H=$(new_home nvm_loop)
fake_node "$H" v24.10.0
nvm_alias "$H" default a
nvm_alias "$H" a default
check "nvm: an alias loop terminates and adds nothing" test "$(first_path "$H")" = "$H/.local/bin"

H=$(new_home nvm_bad_pattern)
fake_node "$H" v24.10.0
nvm_alias "$H" default '24('
printf 'LOCAL_MARK=loaded\n' > "$H/.zshrc.local"
check "nvm: a malformed alias does not abort the rest of .zshrc" \
  test "$(zi "$H" 'print -r -- $LOCAL_MARK' 2>/dev/null)" = loaded
check "nvm: a malformed alias prints no error" no_stderr zi "$H" true

# A different identity in the agent must not prevent loading the signing key.
H=$(new_home identities)
cat > "$H/ssh-add" <<'STUB'
#!/bin/sh
if [ "$1" = -L ]; then cat "$HOME/keys"; else echo "$*" >> "$HOME/load"; fi
STUB
chmod +x "$H/ssh-add"
sed "s|/usr/bin/ssh-add|$H/ssh-add|g" "$REPO/shell/.zshrc" > "$H/test.zsh"
printf '[include]\n path = ~/.gitconfig.local\n' > "$H/.gitconfig"
printf '[user]\n signingkey = key::ssh-ed25519 expected local\n' > "$H/.gitconfig.local"
echo 'ssh-ed25519 other expected' > "$H/keys"
source_fixture() { env -i HOME="$H" PATH=/usr/bin:/bin zsh -fc 'source ~/test.zsh'; }
check "signing: source with unrelated key" source_fixture
check "signing: loads keychain for missing identity" grep -qx -- '--apple-load-keychain -q' "$H/load"
echo 'ssh-ed25519 expected other-comment' >> "$H/keys"
check "signing: source with signing key" source_fixture
check "signing: skips second load" test "$(wc -l < "$H/load" | tr -d ' ')" = 1

# Interactive tools emit zsh code, just as their real initialisers do.
H=$(new_home integrations)
mkdir -p "$H/.local/bin"
for tool in fzf zoxide starship; do
  printf '%s\n' '#!/bin/sh' "echo 'order+=($tool)'" > "$H/.local/bin/$tool"
  chmod +x "$H/.local/bin/$tool"
done
echo 'order+=(local)' > "$H/.zshrc.local"
for plugin in zsh-autosuggestions zsh-syntax-highlighting; do
  mkdir -p "$H/.zsh/plugins/$plugin"
  echo "order+=($plugin)" > "$H/.zsh/plugins/$plugin/$plugin.zsh"
done
check "startup: interactive tools, local settings, plugins and prompt load in order" \
  test "$(zi "$H" 'print -r -- $order')" = "fzf zoxide local zsh-autosuggestions zsh-syntax-highlighting starship"

# --- bun completions ---
H=$(new_home bun)
mkdir -p "$H/.bun" && printf 'BUN_COMP_MARK=loaded\n' > "$H/.bun/_bun"
check "bun: completions load in interactive shells" test "$(zi "$H" 'print -r -- $BUN_COMP_MARK')" = loaded

echo
if [ "$fails" -eq 0 ]; then echo "all .zshrc tests passed"; else echo "$fails .zshrc test(s) failed"; exit 1; fi
