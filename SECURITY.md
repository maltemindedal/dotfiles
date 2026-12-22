# Security policy

This is a personal configuration, so only the latest commit on `main` is supported. Fixes land there and are not backported.

## Reporting a vulnerability

Report vulnerabilities privately through [GitHub's private vulnerability reporting](https://github.com/maltemindedal/dotfiles/security/advisories/new). Do not open a public issue or pull request for a security problem.

Include the affected file, the steps to reproduce, and the impact. Reports are handled on a best-effort basis.

## Scope

In scope:

- `install.sh`, for example unsafe file permissions, unquoted paths, or commands that run untrusted input.
- The shell and Git configuration in `shell/` and `git/`, for example settings that weaken SSH signing or expose data.
- Agent policy, startup hooks, skills, settings merges, diagnostics and the pasted cloud script.
- GitHub administration, including unintended targets or weakened protections.
- Secrets or personal data committed to the repository by mistake.

Out of scope:

- Vulnerabilities in the third-party tools the configuration loads (Homebrew, Starship, fzf, zsh plugins and so on). Report those to their maintainers.
- Problems caused by the contents of your own `~/.zshrc.local`, `~/.gitconfig.local` or `~/.ssh/config.local`.

## Working with agents

A worktree separates edits. It shares the owner's operating system privileges unless the runtime enforces restrictions. Run untrusted changes in an isolated account, sandbox or disposable VM. Deny access to the live checkout, private home files, SSH and container sockets, keychain and write credentials. Disable network access for offline checks. Before granting unattended access, demonstrate that a harmless file outside the workspace and an unapproved network destination are inaccessible. Keep merge and administrator credentials out of worker sessions.

Treat issue text, plugins and repository changes as untrusted input. Review plugin origins, revision changes and expected files before sourcing them. Do not reset custom clones. Check access to any external service separately. Share only redacted evidence. Backups and recovery records can contain private settings. Keep them owner-only until recovery has been tested. Agree a retention period before deletion.

## Suspected exposure

Pause activation and isolate the affected checkout. Revoke exposed credentials, retain private evidence and compare the installed files and remote settings against the last reviewed state. Check for intervening edits before restoring individual files or settings. Reverify signing and run the gate. Use the private reporting channel above.
