# Getting started (macOS)

This tutorial sets up zsh, the Starship prompt, Git with SSH commit signing, and the Claude Code, Codex and Cursor CLI config on a fresh macOS machine. It takes about 10 to 15 minutes, most of it waiting for Homebrew.

## Prerequisites

- macOS with zsh as the login shell (the default since macOS Catalina).
- [Homebrew](https://brew.sh) installed at `/opt/homebrew` (Apple Silicon default). `shell/.zshrc` hard-codes this prefix for completions and nvm. `shell/.zprofile`, linked as `~/.zprofile`, runs Homebrew's `shellenv` command, so you can skip the commands the Homebrew installer prints under "Next steps".
- `git` (ships with Xcode Command Line Tools).

> Run `./install.sh --tools` to complete steps 2 through 4. The manual steps below show what it does.

## 1. Clone the repository

```sh
git clone https://github.com/maltemindedal/dotfiles ~/Developer/dotfiles
cd ~/Developer/dotfiles
```

You can clone the repository anywhere. The rest of this tutorial uses `$PWD`, so the location does not matter.

## 2. Link the shell, Git and agent config

Before running the manual commands, move existing files, directories and links at the destinations aside. Skip links that already point at the right target. The installer backs up existing files and directories automatically.

```sh
mkdir -p ~/.local/bin ~/.agents/skills ~/.claude/skills
ln -sf "$PWD/dotfiles" ~/.local/bin/dotfiles
ln -sfn "$PWD/.agents/skills/resolve-issue" ~/.agents/skills/resolve-issue
ln -sfn "$PWD/.agents/skills/resolve-issue" ~/.claude/skills/resolve-issue
ln -sf "$PWD/shell/.zshrc" ~/.zshrc
ln -sf "$PWD/shell/.zprofile" ~/.zprofile
mkdir -p ~/.config && ln -sf "$PWD/shell/starship.toml" ~/.config/starship.toml
ln -sf "$PWD/git/.gitconfig" ~/.gitconfig
ln -sf "$PWD/git/.gitignore_global" ~/.gitignore_global
mkdir -p ~/.claude ~/.codex
ln -sf "$PWD/claude/settings.json" ~/.claude/settings.json
ln -sf "$PWD/agents/AGENTS.md" ~/.claude/CLAUDE.md
ln -sf "$PWD/agents/AGENTS.md" ~/.codex/AGENTS.md
mkdir -p ~/.claude/rules
ln -sf "$PWD/claude/rules/pstack-models.md" ~/.claude/rules/pstack-models.md
ln -sf "$PWD/claude/rules/poteto-mode.md" ~/.claude/rules/poteto-mode.md
ln -sf "$PWD/claude/rules/before-a-pr.md" ~/.claude/rules/before-a-pr.md
[ -d ~/.ssh ] || mkdir -m 700 ~/.ssh
chmod go-w "$PWD/ssh/config"
ln -sf "$PWD/ssh/config" ~/.ssh/config
```

`ssh/config` makes every SSH connection use `~/.ssh/id_ed25519_git`, add it to the agent on first use and keep its passphrase in the login keychain. ssh refuses a config that group or others can write, hence the `chmod`.

`claude/settings.json` holds Claude Code's permissions, sandbox and plugin settings, and turns off all commit and PR attribution, the session link included. Claude Code writes changes you make in `/config` through the link, so they show up in `git status`. The repo does not track `~/.claude/settings.local.json`.

`agents/AGENTS.md` holds the global agent instructions. Claude Code reads it as `~/.claude/CLAUDE.md` and Codex as `~/.codex/AGENTS.md`, so both agents get the same text.

`git pull` in the repo updates your live config through the symlinks. There is no sync step.

The Codex and Cursor CLI configs are not linked, because the Codex app and the Cursor CLI write their own state and host paths into them. On a new Mac, copy them into place:

```sh
mkdir -p ~/.codex ~/.cursor
cp -n "$PWD/codex/config.toml" ~/.codex/config.toml
cp -n "$PWD/cursor/cli-config.json" ~/.cursor/cli-config.json
```

`cp -n` leaves an existing file alone. `install.sh` merges into an existing file instead: the keys and tables the repo file names replace the live ones, and the rest of the live file stays. It backs up the old file to `<name>.<timestamp>.bak` first, and writes nothing when the result is already the live file. The Cursor merge needs `jq`, which recent macOS versions ship in `/usr/bin`; without it, `install.sh` warns and leaves an existing file alone. Both files turn off agent attribution in commits and PRs. A change you make to one of those keys in the app is undone by the next `./install.sh`, so make it in the repo file too.

## 3. Install the zsh plugins

`shell/.zshrc` sources two plugins from `~/.zsh/plugins/` if they exist:

```sh
mkdir -p ~/.zsh/plugins
git clone https://github.com/zsh-users/zsh-autosuggestions ~/.zsh/plugins/zsh-autosuggestions
git clone https://github.com/zsh-users/zsh-syntax-highlighting ~/.zsh/plugins/zsh-syntax-highlighting
```

## 4. Install the optional tools

Every tool below is optional. Missing tools do not prevent the shell from starting, but their commands and integrations remain unavailable. Install them all to enable every optional feature:

```sh
brew install starship fzf zoxide fd eza bat zsh-completions nvm uv gh
chmod go-w "$(brew --prefix)/share"
```

Homebrew leaves its `share` directory group-writable. `compinit` treats that as insecure and aborts, because `zsh-completions` lives inside it, so the `chmod` removes the write permission.

See the [zsh reference](reference/zsh.md#optional-tools) for what each tool enables. `.gitconfig` uses `gh` as the GitHub credential helper; run `gh auth login` once after installing it.

## 5. Reload the shell

```sh
exec zsh
```

You should see the Starship prompt. Check that the config loaded:

```sh
alias gs               # prints gs='git status'
git config user.name   # prints Malte Mindedal
```

Run `dotfiles doctor` from any directory to check the installed links, managed settings, Git SSH signing configuration and signer entry, working tree and isolated shell snapshot. It reports changed keys without printing values. It skips the snapshot if its script or `shell/.zshrc` differs from the committed version. It exits 1 on drift or an incomplete check. It uses Python 3.9 or later and needs Python 3.11 or the `tomli` module to read TOML. It never signs a commit or repairs files. The signing check can warn until you finish step 6.

## 6. Set up commit signing

`.gitconfig` signs every commit and tag with the SSH key whose public half it holds in `user.signingkey`. `install.sh` does the rest of the setup except the private key:

```sh
printf '%s namespaces="git" %s\n' "$(git config -f git/.gitconfig user.email)" \
  "$(git config -f git/.gitconfig user.signingkey | sed 's/^key:://')"
```

That command prints the signer line. `install.sh` appends it to `~/.ssh/allowed_signers` when that file lacks the identical line, and keeps every other line, so add the line by hand only if you skip the script. `git log --show-signature` reads that file through `gpg.ssh.allowedSignersFile`, which `install.sh` sets in `~/.gitconfig.local` when it is unset:

```sh
git config --file ~/.gitconfig.local gpg.ssh.allowedSignersFile '~/.ssh/allowed_signers'
```

The private key is the one step left. Restore it from your backup to `~/.ssh/id_ed25519_git`, then:

```sh
chmod 600 ~/.ssh/id_ed25519_git
/usr/bin/ssh-add --apple-use-keychain ~/.ssh/id_ed25519_git
```

`ssh-add` asks for the passphrase once and stores it in the login keychain, from which `.zshrc` loads the key after each reboot. Until the key is there, `install.sh` prints a notice on stderr and commits fail to sign.

Put other machine-specific settings in `~/.gitconfig.local` and `~/.zshrc.local`. See [Machine-specific overrides](guides/machine-specific-overrides.md).

## 7. Turn off attribution in the Grok Build app

Cursor became Grok Build on 30 November 2026, and the Cursor app became the Grok Build desktop app. The app keeps its attribution setting in its own storage, not in a file this repo can install. Open **Grok Build Settings**, then **Source Control**, and turn off **Attribution**. Cursor versions before the rename have **Commit Attribution** and **PR Attribution** under **Git & Pull Requests**.

`cursor/cli-config.json` turns attribution off only for the legacy Cursor CLI. The `grok` terminal app reads `~/.grok/config.toml`, which has no attribution key, and cloud agents have no setting for it. Some agent paths also add the commit trailer with the settings off. The `commit-msg` hook in `git/.gitconfig` deletes Cursor's trailer from every commit made on this machine. It cannot reach commits that cloud agents make on remote machines, commits made with `--no-verify`, a trailer in a form the hook does not know, or the `Made with Cursor` footer in a PR body.

The repo does not track the app's other settings, `~/.grok/config.toml`, `~/.cursor/mcp.json` or `~/.agents/skills`.

## Next steps

- Look up aliases and keybindings in the [zsh reference](reference/zsh.md).
- Understand the design in the [architecture overview](architecture/overview.md).
- Follow [Windows setup](guides/windows-setup.md) to configure a Windows machine.
