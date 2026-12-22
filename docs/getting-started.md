# Getting started (macOS)

This tutorial sets up zsh, the Starship prompt, Git with SSH commit signing, and the Claude Code, Codex and Cursor CLI config on a fresh macOS machine. It takes about 10 to 15 minutes, most of it waiting for Homebrew.

## Prerequisites

- macOS with zsh as the login shell (the default since macOS Catalina).
- [Homebrew](https://brew.sh) installed at `/opt/homebrew` (Apple Silicon default). `shell/.zshrc` hard-codes this prefix for completions and nvm. `shell/.zprofile`, linked as `~/.zprofile`, runs Homebrew's `shellenv` command, so you can skip the commands the Homebrew installer prints under "Next steps".
- `git` (ships with Xcode Command Line Tools).

> Close Codex and Cursor and review both agent policies before running `./install.sh --tools` from the stable checkout. The manual steps below cover a fresh installation. `cp -n` leaves existing files unchanged.

## 1. Clone the repository

```sh
git clone https://github.com/maltemindedal/dotfiles ~/Developer/dotfiles
cd ~/Developer/dotfiles
```

You can clone the repository anywhere. The rest of this tutorial uses `$PWD`, so the location does not matter.

## 2. Link the shell, Git and agent config

Run the manual block from the checkout after reviewing the agent policies. It skips links to the intended files and stops at other occupied destinations, including dangling links. Earlier links can remain. Inspect any conflict, keep a private backup under an unused name and rerun the block when ready.

The installer backs up existing files and directories automatically. If a backup with the same timestamp exists, the installer tries `.1.bak`, `.2.bak` and so on. This also applies to merged settings. Moving an existing target aside requires Python 3 with `ctypes`. The installer checks for the helper before changing settings. Both backup and recovery use exclusive rename. If the filesystem lacks support or another writer claims the chosen name, installation stops. Check both paths before retrying. Fresh links need no helper.

The installer checks each new link. If linking fails after a backup, it tries to restore the original file, directory or link when the path is vacant. If another file or link has appeared, it stops and reports the backup path. Check both paths before retrying.

```sh
(
  set -eu
  for dir in ~/.local ~/.local/bin ~/.agents ~/.agents/skills ~/.claude ~/.claude/skills ~/.config ~/.codex ~/.ssh; do
    if [ -L "$dir" ]; then
      printf 'Check linked directory %s\n' "$dir" >&2
      exit 1
    fi
  done
  link_new() {
    if [ -L "$2" ] && [ "$1" -ef "$2" ]; then return 0; fi
    if [ -e "$2" ] || [ -L "$2" ]; then
      printf 'Already occupied %s\n' "$2" >&2
      exit 1
    fi
    ln -s "$1" "$2"
  }
  mkdir -p ~/.local/bin ~/.agents/skills ~/.claude/skills ~/.config ~/.codex
  link_new "$PWD/dotfiles" ~/.local/bin/dotfiles
  link_new "$PWD/.agents/skills/resolve-issue" ~/.agents/skills/resolve-issue
  link_new "$PWD/.agents/skills/resolve-issue" ~/.claude/skills/resolve-issue
  link_new "$PWD/shell/.zshrc" ~/.zshrc
  link_new "$PWD/shell/.zprofile" ~/.zprofile
  link_new "$PWD/shell/starship.toml" ~/.config/starship.toml
  link_new "$PWD/git/.gitconfig" ~/.gitconfig
  link_new "$PWD/git/.gitignore_global" ~/.gitignore_global
  link_new "$PWD/claude/settings.json" ~/.claude/settings.json
  link_new "$PWD/agents/AGENTS.md" ~/.claude/CLAUDE.md
  link_new "$PWD/agents/AGENTS.md" ~/.codex/AGENTS.md
  [ -d ~/.ssh ] || mkdir -m 700 ~/.ssh
  chmod go-w "$PWD/ssh/config"
  link_new "$PWD/ssh/config" ~/.ssh/config
)
```

By default `ssh/config` makes every SSH connection use `~/.ssh/id_ed25519_git`, add it to the agent on first use and keep its passphrase in the login keychain. ssh refuses a config that group or others can write, hence the `chmod`.

`claude/settings.json` holds Claude Code's permissions and sandbox settings, and turns off all commit and PR attribution, the session link included. Claude Code writes changes you make in `/config` through the link, so they show up in `git status`. The repo does not track `~/.claude/settings.local.json`.

`agents/AGENTS.md` holds the global agent instructions. Claude Code reads it as `~/.claude/CLAUDE.md` and Codex as `~/.codex/AGENTS.md`, so both agents get the same text.

`git pull` in the repo updates your live config through the symlinks. There is no sync step.

The Codex and Cursor CLI configs are not linked, because the Codex app and the Cursor CLI write their own state and host paths into them. On a new Mac, copy them into place:

```sh
mkdir -p ~/.codex ~/.cursor
cp -n "$PWD/codex/config.toml" ~/.codex/config.toml
cp -n "$PWD/cursor/cli-config.json" ~/.cursor/cli-config.json
```

`cp -n` leaves an existing file alone. `install.sh` merges the repo's settings into it and backs up the old file to `<name>.<timestamp>.bak` before writing any changes.

For Codex, the installer sets only `project_doc_max_bytes` to 65536. Manage desktop preferences in Codex. The installer leaves them alone and `dotfiles doctor` ignores them.

### Recovery and policy review

Review `claude/settings.json` and `cursor/cli-config.json`. The defaults disable both sandboxes. A fresh install links Claude settings and copies the Cursor file. Future pulls immediately change linked Claude settings. Replacing an existing Claude settings file or a Cursor link, or applying missing or changed Cursor permissions, approval, web search, sandbox or network settings, needs explicit approval. The installer rechecks parent directories and Claude settings before linking. If local Claude settings appear after the initial check, installation stops unless you authorised replacement. Earlier changes can remain. Compare both files privately. Only then add `--apply-policy` to the install command. It authorises both policies and replaces tracked lists, including the empty Cursor deny list.

Changed regular files need Python 3.9 or later. For Codex use Python 3.11+ or install `tomli` for the selected interpreter. The installer updates a decimal root integer or inserts it above the file. It refuses unsupported syntax and checks the parsed result. Cursor needs `jq` for recursive merging. Unknown fields survive. Missing `jq` leaves the existing file alone and reports an incomplete install with exit 0. Malformed files or conflicting types stop installation.

Only one installer may run per home. Close apps and editors first. The lock cannot stop an app writing between the last check and replacement. If an interruption leaves `~/.dotfiles-install.lock`, confirm no installer is running and remove only the empty directory with `rmdir ~/.dotfiles-install.lock`.

For a first copy, the installer stages the file privately in the destination directory and checks its contents before moving an existing link. It uses a hard link to publish the complete file without replacing a newly arrived target. If publication fails after moving a link, it tries to restore the link while the target is vacant. Check the target and any reported backup before retrying.

The installer validates both planned edits before publishing either. For each changed regular file it writes and checks both versions in a private directory. It publishes the verified original as a numbered backup and replaces the live file in one rename. If the filesystem cannot create a hard link for the backup, the original stays in place. A later failure can leave earlier changes in place. Keep the output private. To recover, close writers, check for newer edits, move the current target aside to an unused name and restore the corresponding verified backup at its original path. Preserve links as links and keep every signer entry. Run `dotfiles doctor` to review drift before retrying.

## 3. Install the zsh plugins

`shell/.zshrc` sources two plugins from `~/.zsh/plugins/` if they exist:

For a new installation, use the revisions in `install.sh`. The installer fetches each commit into a private staging directory. It checks the revision and requires a non-empty, tracked startup file that is not a symlink. Git must report no changes to tracked `*.zsh` files. If verification fails, the plugin stays in the reported staging directory for inspection. Earlier changes can remain in place. Existing installations stay in place, including local changes. An incomplete plugin directory stops the install. Review any drift warning before starting a new shell.

The installer clears repository-specific Git variables before changing the home. If Git cannot list them, installation stops. For manual setup, use a fresh terminal outside any Git hook and start with both destinations absent. Run the following in a subshell from the checkout.

```sh
(
  set -eu
  mkdir -p ~/.zsh/plugins
  for name in zsh-autosuggestions zsh-syntax-highlighting; do
    dir="$HOME/.zsh/plugins/$name"
    pin=$(awk -v name="$name" '$1 == "plugin" && $2 == name {print $3}' install.sh)
    [ -n "$pin" ]
    [ ! -e "$dir" ] && [ ! -L "$dir" ] || exit 1
    stage=$(mktemp -d "$HOME/.zsh/plugins/.$name.XXXXXXXX")
    echo "Preparing $name at $pin in $stage"
    git -C "$stage" init -q
    git -C "$stage" remote add origin "https://github.com/zsh-users/$name"
    git -C "$stage" fetch --depth 1 origin "$pin"
    git -C "$stage" checkout -q --detach "$pin"
    [ -f "$stage/$name.zsh" ]
    [ ! -L "$stage/$name.zsh" ]
    [ -s "$stage/$name.zsh" ]
    [ "$(git -C "$stage" rev-parse --verify HEAD)" = "$pin" ]
    git -C "$stage" ls-files --error-unmatch -- "$name.zsh"
    git -C "$stage" diff --quiet HEAD -- '*.zsh'
    [ ! -e "$dir" ] && [ ! -L "$dir" ] || exit 1
    mv "$stage" "$dir"
  done
)
```

To update an existing plugin, review the upstream changes and the local working tree first. Preserve the old directory under an unused name and rerun the installer from the stable checkout. Do not discard local changes.

## 4. Install the optional tools

Every tool below is optional. Missing tools do not prevent the shell from starting, but their commands and integrations remain unavailable. Install them all to enable every optional feature:

```sh
brew install starship fzf zoxide fd eza bat zsh-completions nvm uv gh
chmod go-w "$(brew --prefix)/share"
```

Homebrew leaves its `share` directory group-writable. `compinit` treats that as insecure and aborts, because `zsh-completions` lives inside it, so the `chmod` removes the write permission. `./install.sh --tools` runs it even if `brew install` fails, then exits 1.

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

Run `dotfiles doctor` from any directory to check the installed links, both zsh plugins, managed settings, Git SSH signing configuration and signer entry, working tree and isolated shell snapshot. It checks the checkout that contains the command, even when a Git hook supplies another repository or index. It warns about linked parent directories and symlinks at `~/.ssh/allowed_signers` or `~/.gitconfig.local`. An unsafe local Git include stops the check before Git runs. It reports changed keys without printing their values or listing local filenames from Git. Run `git status --short` privately in the dotfiles checkout to inspect those paths. A warning about the installer link or plugin list means the declarations need review before you can rely on that check. A plugin warning means the directory is missing or linked, its revision differs from the pin or a tracked `*.zsh` file has changed. An untracked `*.zsh` or compiled `*.zwc` file also counts, because zsh can run it. Changed documentation and other untracked files do not. It skips the snapshot if its script or `shell/.zshrc` differs from the committed version. It exits 1 on drift or an incomplete check. It uses Python 3.9 or later and needs Python 3.11 or the `tomli` module to read TOML. It never signs a commit or repairs files. The signing check can warn until you finish step 6. Use a regular signers file with an absolute path or a `~/` path that Git expands. The check rejects relative paths so that changing directory cannot change the result.

## 6. Set up commit signing

`.gitconfig` signs every commit and tag with the SSH key whose public half it holds in `user.signingkey`. `install.sh` does the rest of the setup except the private key:

```sh
printf '%s namespaces="git" %s\n' "$(git config -f git/.gitconfig user.email)" \
  "$(git config -f git/.gitconfig user.signingkey | sed 's/^key:://')"
```

That command prints the signer line. `install.sh` appends it to `~/.ssh/allowed_signers` when that file lacks the identical line, and keeps every other line, so add the line by hand only if you skip the script. The installer checks `~/.ssh/allowed_signers` and `~/.gitconfig.local` before changing settings and again before writing. It stops if either path is a symlink or a read fails. Close other writers first. If the second check fails, earlier changes can remain. Inspect both paths and their parent directories before retrying.

`git log --show-signature` uses the file selected by `gpg.ssh.allowedSignersFile`. The installer sets that key only if `~/.gitconfig.local` and its active includes leave it unset. An invalid included file stops installation before any settings or links change. Check conditional includes in each relevant repository before installing. The installer only sees conditions active where you run it. To set the default manually when the key is absent, run the following command.

```sh
git config --file ~/.gitconfig.local gpg.ssh.allowedSignersFile '~/.ssh/allowed_signers'
```

The private key is the one step left. Restore it from your backup to `~/.ssh/id_ed25519_git`, then:

```sh
chmod 600 ~/.ssh/id_ed25519_git
/usr/bin/ssh-add --apple-use-keychain ~/.ssh/id_ed25519_git
```

`ssh-add` asks for the passphrase once and stores it in the login keychain, from which `.zshrc` loads the key after each reboot. Until the key is there, `install.sh` prints a notice on stderr and commits fail to sign.

Put other machine-specific settings in `~/.gitconfig.local`, `~/.zshrc.local` and `~/.ssh/config.local`. See [Machine-specific overrides](guides/machine-specific-overrides.md).

## 7. Turn off attribution in the Grok Build app

Cursor became Grok Build on 30 November 2026, and the Cursor app became the Grok Build desktop app. The app keeps its attribution setting in its own storage, not in a file this repo can install. Open **Grok Build Settings**, then **Source Control**, and turn off **Attribution**. Cursor versions before the rename have **Commit Attribution** and **PR Attribution** under **Git & Pull Requests**.

`cursor/cli-config.json` turns attribution off only for the legacy Cursor CLI. The `grok` terminal app reads `~/.grok/config.toml`, which has no attribution key, and cloud agents have no setting for it. Some agent paths also add the commit trailer with the settings off. The `commit-msg` hook in `git/.gitconfig` deletes Cursor's trailer from every commit made on this machine. It cannot reach commits that cloud agents make on remote machines, commits made with `--no-verify`, a trailer in a form the hook does not know, or the `Made with Cursor` footer in a PR body.

The repo does not track the app's other settings, `~/.grok/config.toml`, `~/.cursor/mcp.json` or `~/.agents/skills`.

## Next steps

- Look up aliases and keybindings in the [zsh reference](reference/zsh.md).
- Understand the design in the [architecture overview](architecture/overview.md).
- Follow [Windows setup](guides/windows-setup.md) to configure a Windows machine.
