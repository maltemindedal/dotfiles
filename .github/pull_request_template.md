## What changed and why

<!-- Describe the change and the reason for it. -->

Closes #

## Checks

From [CONTRIBUTING.md](https://github.com/maltemindedal/dotfiles/blob/main/CONTRIBUTING.md#making-a-change):

- [ ] Worked in an unlinked checkout and reviewed the staged diff
- [ ] `sh tests/check.sh`
- [ ] `.agents/skills/verify-dotfiles/scripts/verify.sh all`
- [ ] CI passed or, if it could not run, the same script passed locally with `VERIFY_STRICT=1`
- [ ] Recorded revision, results, failures, skips and relevant notes
- [ ] Identified SSH, agent permission and GitHub policy changes for owner review
- [ ] Added or updated a case in `tests/` if this changes what `install.sh` or `.zshrc` does
- [ ] Updated the docs that describe the change
