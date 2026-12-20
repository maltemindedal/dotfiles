# Keep GitHub labels the same in every repo

Coding agents find work by issue label, so every repo carries the same labels. [`github/labels.tsv`](../../github/labels.tsv) lists them, and [`github/sync-labels.sh`](../../github/sync-labels.sh) applies them with the GitHub CLI.

## Check the labels

Use Python 3.9+ and [GitHub CLI](https://cli.github.com/manual/gh_api) with `--paginate --slurp` support. Authenticate to github.com with read access for checks. Both commands default to read-only operation.

```sh
sh github/sync-labels.sh
sh github/sync-labels.sh --check OWNER
sh github/sync-labels.sh --check OWNER/REPO
```

With no target, the command inspects repositories you own or administer as an organisation member, skipping forks and archives. An owner query stops at the 1,000-repository limit and asks for explicit targets. Exit 0 confirms a match. Exit 1 means drift or an incomplete check. Exit 2 indicates invalid arguments.

## Apply one reviewed change set

Review the reported differences, the tracked policy, the authenticated account and the target. Use label write permission only for the approved repository. Replace the placeholder below. The command rejects an owner, a list or an omitted target for writes.

```sh
sh github/sync-labels.sh --apply OWNER/REPO
```

The command creates missing labels and updates the colour and description of existing labels. It leaves extra labels and existing names alone.

The command refuses duplicate JSON keys, invalid repository IDs and invalid label colours. Applying changes also requires a valid account login.

Before writing, the command saves private recovery data in a temporary file and prints its path. Keep it until verification succeeds. It checks the plan again and confirms the account login before each write. After each write it verifies the result and checks that other labels still match the previous read. If the account or data changes unexpectedly, the command stops. Earlier changes may already be live. If a call fails, check the current state before retrying. Compare the record with newer changes before restoring individual values. Never run two writers against the same target.

## Add or change a label

1. Edit `github/labels.tsv`. Each line is a name, a colour as six lowercase hex digits without `#`, and a description, separated by single tabs.
2. Run `sh tests/sync_labels_test.sh` to check the file, then preview and apply it to each approved target as above.

To rename a label, rename it on GitHub in each repo first (`gh label edit OLD --name NEW -R OWNER/REPO`), which keeps it on its issues, then change the name in `labels.tsv`. Removing a line from `labels.tsv` leaves the label in place on GitHub. Delete it there by hand if no repo needs it.

## The labels

| Label | Meaning |
|-------|---------|
| `needs-triage` | Maintainer needs to evaluate this issue |
| `needs-info` | Waiting on reporter for more information |
| `ready-for-agent` | Fully specified, ready for an AFK agent |
| `ready-for-human` | Requires human implementation |
| `wontfix` | This will not be worked on |
| `blocked` | Waiting on another issue or an external dependency |
| `needs-decision` | Needs a maintainer decision before work can start |
| `priority: high` | Do this before other work |
| `priority: medium` | Normal priority |
| `priority: low` | Low priority; do not jump ahead of in-flight work |
| `security` | Security vulnerability or hardening |

## Resolving an issue

The [resolve-issue skill](../../.agents/skills/resolve-issue/SKILL.md) uses these labels to choose work. For example, ask it to “Take the next ready-for-agent issue, post a claim and release comment, implement and verify locally, then report back.” For local work on a specific issue, name the issue and assign it to the agent directly.

Conflicting labels and existing work take precedence over priority. The agent checks branches, worktrees, claims and PRs. When a project has no claim mechanism, authorised agents use a comment with a branch and unique run identifier. They recheck the issue before editing. The earliest active claim wins. The agent reports evidence and opens a PR only when authorised.
