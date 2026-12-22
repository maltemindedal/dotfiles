#!/bin/sh
# Replays Claude Code's shell snapshot against shell/.zshrc. The snapshot sources
# ~/.zshrc in a non-interactive zsh, copies the aliases and the functions whose
# names do not start with _, and loads the copies into each agent shell without
# the rest of .zshrc. This test does the same on a copy of .zshrc whose
# /opt/homebrew points at a fake prefix, with every optional file .zshrc tests for
# in place, then calls each copied function in a bare zsh. Needs zsh.
#
#   sh tests/snapshot_test.sh
# shellcheck disable=SC2016  # zsh code is passed to zsh in single quotes on purpose
set -eu

REPO="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fails=0

pass() { printf 'ok   %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; fails=$((fails + 1)); }

H=$TMP/home
BREW=$TMP/brew
mkdir -p "$H/.config/vite-plus" "$H/.local/bin"
cat > "$H/.config/vite-plus/env" <<'ENV'
vp() { command vp "$@"; }
ENV
printf '%s\n' '#!/bin/sh' 'echo vp "$@"' > "$H/.local/bin/vp"
chmod +x "$H/.local/bin/vp"
# Do not query or populate the real SSH agent during a diagnostic.
sed -e "s|/opt/homebrew|$BREW|g" -e 's|/usr/bin/ssh-add|true|g' "$REPO/shell/.zshrc" > "$H/.zshrc"

# The fake prefix only works if the sed above reached every Homebrew path.
want=$(grep -oF /opt/homebrew "$REPO/shell/.zshrc" | wc -l | tr -d ' ')
got=$(grep -oF "$BREW" "$H/.zshrc" | wc -l | tr -d ' ')
if [ "$want" -gt 0 ] && [ "$got" = "$want" ] && ! grep -qF /opt/homebrew "$H/.zshrc"; then
  pass "seam: all $want /opt/homebrew paths point at the fake prefix"
else
  fail "seam: all /opt/homebrew paths point at the fake prefix ($got of $want; fix the sed in tests/snapshot_test.sh)"
fi

# Create every file under ~ that .zshrc guards with -s or -f. A completion script
# registers a stub_<name> completion, so loading one outside the interactive block shows.
grep -o '\-[sf] [^] ]*' "$H/.zshrc" | cut -c4- | sort -u | while read -r f; do
  p=$(env -i HOME="$H" BUN_INSTALL="$H/.bun" zsh -fc "print -r -- $f" 2>/dev/null) || continue
  case $p in
    "$H"/*)
      [ -e "$p" ] && continue
      mkdir -p "$(dirname "$p")"
      case $p in
        */_*|*completion*) echo "compdef _stub stub_${p##*/}" ;;
        *) echo : ;;
      esac > "$p" ;;
  esac
done

# Make optional tools and plugins observable even if they start silently.
mkdir -p "$H/.local/bin"
for tool in fzf zoxide starship; do
  printf '%s\n' '#!/bin/sh' 'echo "$0" >> "$HOME/initialised"' > "$H/.local/bin/$tool"
  chmod +x "$H/.local/bin/$tool"
done
for plugin in zsh-autosuggestions zsh-syntax-highlighting; do
  mkdir -p "$H/.zsh/plugins/$plugin"
  echo 'print -r -- "$0" >> "$HOME/initialised"' > "$H/.zsh/plugins/$plugin/$plugin.zsh"
done
echo 'LOCAL_MARK=loaded' > "$H/.zshrc.local"

env -i HOME="$H" ERR="$TMP/err" PATH=/usr/bin:/bin zsh -c '
  source ~/.zshrc >/dev/null 2>"$ERR" || print -r -- "source returned $?" >> "$ERR"
  [[ $LOCAL_MARK == loaded && $path[1] == ~/.local/bin ]] || print "missing local settings or PATH" >> "$ERR"
  (( $+functions[compdef] || $+widgets[up-line-or-beginning-search] )) && print "loaded completions or widgets" >> "$ERR"
  zmodload zsh/parameter
  for k in ${(k)_comps[(I)stub_*]}; do print -r -- "registers completion $k" >> "$ERR"; done
  for f in ${(k)functions}; do
    [[ $f == _* ]] && continue
    [[ ${functions_source[$f]} == ~/.zshrc || ${functions_source[$f]} == ~/.config/vite-plus/env ]] && functions $f
  done
  alias -L' > "$TMP/snapshot" 2>/dev/null
env -i HOME="$H" PATH=/usr/bin:/bin zsh -c 'alias -L' > "$TMP/base" 2>/dev/null || true

if [ -e "$H/initialised" ] || [ -e "$H/.zcompdump" ]; then
  fail "snapshot: started interactive tools or created a completion dump"
else
  pass "snapshot: skips interactive tools, plugins and the completion dump"
fi
if [ -s "$TMP/err" ]; then
  fail "non-interactive source: no stderr and no completions (put them inside [[ -o interactive ]]): $(head -2 "$TMP/err" | tr '\n' ' ')"
else
  pass "SHELL-01: non-interactive source has no stderr or completions"
fi
extra=$(grep '^alias ' "$TMP/snapshot" | grep -vxF -f "$TMP/base" || true)
if [ -n "$extra" ]; then
  fail "non-interactive source: defines no aliases (put them inside [[ -o interactive ]]): $(printf '%s\n' "$extra" | head -3 | tr '\n' ' ')"
else
  pass "non-interactive source: defines no aliases"
fi

# Require the Vite+ wrapper and exercise every copied function independently.
env -i HOME="$H" PATH=/usr/bin:/bin zsh -fc '
  source "$1" && print -l -- ${(k)functions}
' zsh "$TMP/snapshot" > "$TMP/functions"
if ! grep -qx vp "$TMP/functions"; then fail "snapshot: missing vp"; fi
printf '%s\n' 'vp --version' > "$TMP/expected"
while IFS= read -r f; do
  if env -i HOME="$H" PATH="$H/.local/bin:/usr/bin:/bin" zsh -fc '
    source "$1" && "$2" --version
  ' zsh "$TMP/snapshot" "$f" > "$TMP/out" 2> "$TMP/stderr" &&
    [ ! -s "$TMP/stderr" ] && { [ "$f" != vp ] || cmp -s "$TMP/expected" "$TMP/out"; }; then
    pass "snapshot: copied $f works on its own and forwards --version"
  else
    fail "snapshot: $f --version failed or returned unexpected output"
    head -n 3 "$TMP/out" "$TMP/stderr"
  fi
done < "$TMP/functions"

echo
if [ "$fails" -eq 0 ]; then echo "all snapshot tests passed"; else echo "$fails snapshot test(s) failed"; exit 1; fi
