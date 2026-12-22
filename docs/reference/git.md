# Git reference

Source of truth: [`git/.gitconfig`](../../git/.gitconfig), [`git/.gitconfig.windows`](../../git/.gitconfig.windows), [`git/.gitignore_global`](../../git/.gitignore_global).

## `.gitconfig` (installed as `~/.gitconfig`)

| Key | Value | Effect |
|-----|-------|--------|
| `user.name` | `Malte Mindedal` | Commit author |
| `user.email` | `112257731+maltemindedal@users.noreply.github.com` | GitHub no-reply address |
| `user.signingkey` | `key::ssh-ed25519 AAAA…` (literal public key) | Signing key; a literal key rather than a path so the file is portable. The private key must be in ssh-agent |
| `core.excludesfile` | `~/.gitignore_global` | Activates the global ignore file (see below) |
| `gpg.format` | `ssh` | Sign with SSH instead of GPG |
| `commit.gpgsign` | `true` | Sign every commit |
| `tag.gpgsign` | `true` | Sign every tag |
| `init.defaultBranch` | `main` | Default branch for `git init` |
| `push.autoSetupRemote` | `true` | First `git push` sets upstream automatically |
| `fetch.prune` | `true` | Remove stale remote-tracking branches on fetch |
| `hook "strip-cursor-trailer".event` | `commit-msg` | Run the command below as a `commit-msg` hook in every repo, alongside the repo's own hooks (Git 2.54 or later; older Git ignores it) |
| `hook "strip-cursor-trailer".command` | `f() { tmp=$(mktemp "$1.XXXXXXXX") …` | Delete Cursor's `Co-authored-by: Cursor <cursoragent@cursor.com>` and `Made-with: Cursor` trailers from the commit message. Filter into a private, unique file beside the message. Replace the message only on success. `git commit --no-verify` skips it |
| `credential "https://github.com".helper` | `` (reset) then `!gh auth git-credential` | Use GitHub CLI for credentials |
| `credential "https://gist.github.com".helper` | `` (reset) then `!gh auth git-credential` | Same, for gists |
| `include.path` | `~/.gitconfig.local` | Machine-specific overrides (see below) |

This file does not set `gpg.ssh.allowedSignersFile`, which is required for local signature verification, because the path is host-specific. On macOS `install.sh` sets it to `~/.ssh/allowed_signers` in `~/.gitconfig.local` when it is unset, and appends the line `<user.email> namespaces="git" <user.signingkey without key::>` to that file when the identical line is missing. It keeps the file's other lines.

## SSH client config (`ssh/config`, installed as `~/.ssh/config`)

`IgnoreUnknown UseKeychain` comes first so that an ssh other than Apple's skips that option instead of failing. `Include ~/.ssh/config.local` then reads the optional [machine-specific file](../guides/machine-specific-overrides.md#ssh-sshconfiglocal). ssh uses the first value it finds, so that file overrides the defaults below.

One `Host *` block applies to every host. `AddKeysToAgent yes` adds a key to the running ssh-agent on first use, `UseKeychain yes` stores and reads its passphrase in the macOS login keychain, and `IdentityFile ~/.ssh/id_ed25519_git` names the signing key, which also authenticates SSH connections. The repo holds only the public half, in `user.signingkey`.

## `.gitconfig.windows` (copied to `~/.gitconfig.local` on Windows)

| Key | Value | Effect |
|-----|-------|--------|
| `core.sshCommand` | `ssh.exe` | Use Windows OpenSSH for transport |
| `gpg.ssh.program` | `ssh-keygen.exe` | Use Windows OpenSSH for signing |

## `.gitignore_global` (installed as `~/.gitignore_global`)

`core.excludesfile` in `.gitconfig` activates it. The file contains only operating system, editor and coding agent files. Put project artifacts in each project's `.gitignore` file.

| Group | Patterns |
|-------|----------|
| macOS | `.DS_Store`, `.AppleDouble`, `.LSOverride`, `._*`, `.Spotlight-V100`, `.Trashes` |
| Windows | `Thumbs.db`, `ehthumbs.db`, `desktop.ini` |
| Editors / IDEs | `.vscode/`, `.idea/`, `*.iml`, `*.sublime-workspace`, `*.swp`, `*.swo`, `*~` |
| Coding agents | `**/.claude/.cc-writes/` |
| Local env / secrets | `.env.local` |
