# Machine-specific overrides

Use local override files to add settings for one machine, such as secrets, absolute paths, and work-specific aliases, without modifying tracked files.

Both config files in this repository load an optional local file that is not tracked in git.

## zsh: `~/.zshrc.local`

`shell/.zshrc` sources `~/.zshrc.local` if it exists. The local file loads after the aliases, nvm, fzf, and zoxide setup but before the zsh plugins and Starship. It can override any alias or variable defined in `.zshrc`.

```sh
# ~/.zshrc.local
export OPENAI_API_KEY="..."
alias work='cd ~/Developer/work'
```

If an installer appends a machine-specific script to the linked `~/.zshrc`, move that addition to `~/.zshrc.local` and guard the optional file. For example, use this for Vite+.

```sh
if [ -f "$HOME/.config/vite-plus/env" ]; then
  . "$HOME/.config/vite-plus/env"
fi
```

Claude Code copies aliases from this file into the agent's shell. To keep an alias out of agent shells, define it inside `if [[ -o interactive ]]; then ... fi`, as `.zshrc` does.

Run `reload`, an alias for `exec zsh`, to apply the changes.

## Git: `~/.gitconfig.local`

`git/.gitconfig` ends with:

```ini
[include]
    path = ~/.gitconfig.local
```

Keys in the included file override earlier values. On macOS `install.sh` creates the file if needed and sets `gpg.ssh.allowedSignersFile` if neither the file nor its active includes set the key. A fresh installation uses the following default.

```ini
[gpg "ssh"]
    allowedSignersFile = ~/.ssh/allowed_signers
```

To point Git at another file, change the value; `install.sh` leaves a value that is already set.

On Windows, follow [Windows setup](windows-setup.md) to add the two Windows keys without replacing an existing include.

To use a different identity for a work machine:

```ini
[user]
    email = you@work.example
    signingkey = key::ssh-ed25519 AAAA...
```
