# Machine-specific overrides

Use local override files to add settings for one machine, such as absolute paths and work-specific aliases, without modifying tracked files.

The zsh, Git and SSH config files in this repository each load an optional local file that is not tracked in git.

## zsh: `~/.zshrc.local`

`shell/.zshrc` sources `~/.zshrc.local` if it exists. The local file loads after the aliases, nvm, fzf, and zoxide setup but before the zsh plugins and Starship. It can override any alias or variable defined in `.zshrc`.

```sh
# ~/.zshrc.local
if [[ -o interactive ]]; then
  alias work='cd ~/Developer/work'

  # Read the key from the login keychain and give it to this command only.
  my-tool() {
    local key
    key=$(security find-generic-password -a "$USER" -s openai-api-key -w) || return
    OPENAI_API_KEY="$key" command my-tool "$@"
  }
fi
```

### Secrets

Do not write `export OPENAI_API_KEY="..."` in this file. Non-interactive shells load it too, so every shell a coding agent starts, and every command run there, would receive the key.

Store the key once. With `-w` last, `security` prompts for it, which keeps it out of your shell history:

```sh
security add-generic-password -a "$USER" -s openai-api-key -T "" -w
```

`security` can normally read an item it created without asking. `-T ""` removes that access, so macOS asks you before each read. If you choose Always Allow, anything that runs as you, agents included, can read the key with the same command.

An `export` inside `if [[ -o interactive ]]; then ... fi` protects less. It keeps the key out of the non-interactive shells that load this file, but every process started from your terminal still inherits it, including an agent.

### Installer additions and aliases

If an installer appends a machine-specific script to the linked `~/.zshrc`, move that addition to `~/.zshrc.local` and guard the optional file. For example, use this for Vite+.

```sh
if [ -f "$HOME/.config/vite-plus/env" ]; then
  . "$HOME/.config/vite-plus/env"
fi
```

Claude Code copies aliases and functions from this file into the agent's shell. To keep them out of agent shells, define them inside `if [[ -o interactive ]]; then ... fi`, as `.zshrc` does.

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

## SSH: `~/.ssh/config.local`

`ssh/config` includes `~/.ssh/config.local` before its `Host *` defaults. `install.sh` does not create the file. ssh uses the first value it finds, so a setting here overrides the default.

```
Host work.example
	User you
	IdentityAgent none
	IdentityFile ~/.ssh/id_work
```

`IdentityFile` adds to a list instead, so `~/.ssh/id_ed25519_git` stays on it. ssh offers a listed key that the agent holds before one that is only on disk, and the agent normally holds the default key. `IdentityAgent none` skips the agent for this host, so ssh tries the local key first. `IdentitiesOnly` does not change that order. An `IgnoreUnknown` line here has no effect, because `ssh/config` sets that option first.

ssh refuses to run if group or others can write the file, so run `chmod 600 ~/.ssh/config.local` after creating it. Check the result with `ssh -G work.example`, which prints the options without connecting.
