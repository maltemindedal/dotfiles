# Dotfiles verification

Run the focused suite with `sh tests/<name>_test.sh`. The `gate` step includes all these suites.

| Feature | Suite | What the check proves |
| --- | --- | --- |
| Interactive shell | `zshrc`, `zprofile` | Startup, PATH, aliases, completion caching, the active keymap and all seven key sequences without optional tools |
| Claude Code snapshot | `snapshot` | Non-interactive startup stays quiet. The copied nvm function forwards arguments to a stub in a fresh shell. |
| Git | `gitconfig`, `install`, `signing` | Ignore rules, signer configuration and commit-message hooks on supported Git versions. Only temporary fixture keys sign test commits. |
| Installation | `install`, `settings` | Temporary home, links, settings merges, backup collisions and reruns. Network clones and Homebrew use stubs. |
| Diagnostics | `doctor` | Healthy and changed fixtures, isolation from a calling Git hook, read-only behaviour and redaction of setting values and local changes |
| Agent setup and GitHub | `claude_cloud_setup`, `sync_labels`, `sync_settings` | Cloud setup in temporary homes and GitHub changes through a stub CLI |
| Prompt and references | `starship`, `docs` | Preset integrity and config tables. Prompt appearance and prose require separate review. |
| Verification | `check`, `verify`, `workflow` | Concurrent runs, separate evidence, failed commands, skipped cases and the CI command, action pins and token permissions |

The separate `install` step checks argument handling. The `pwsh` step parses the Windows profile without running it. Missing optional tools appear as skips.
