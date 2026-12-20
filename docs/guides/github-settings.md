# Keep GitHub branch protection and repo settings the same in every repo

The shared policy protects each default branch with the same ruleset and deletes a pull request's branch once it is merged. [`github/ruleset.json`](../../github/ruleset.json) holds the ruleset, [`github/repo-settings.json`](../../github/repo-settings.json) holds the managed boolean settings, and [`github/sync-settings.sh`](../../github/sync-settings.sh) applies both with the GitHub CLI.

## Check the settings and ruleset

Use Python 3.9+ and [GitHub CLI](https://cli.github.com/manual/gh_api) with `--paginate --slurp` support. Authenticate to github.com with read access for checks. Both commands default to read-only operation.

```sh
sh github/sync-settings.sh
sh github/sync-settings.sh --check OWNER
sh github/sync-settings.sh --check OWNER/REPO
```

With no target, the command inspects repositories you own or administer as an organisation member, skipping forks and archives. An owner query stops at the 1,000-repository limit and asks for explicit targets. Exit 0 confirms a match. Exit 1 means drift or an incomplete check. Exit 2 indicates invalid arguments.

## Apply one reviewed change set

Review the reported differences, the tracked policy, the authenticated account and the target. Use administration permission only for the approved repository. Replace the placeholder below. The command rejects an owner, a list or an omitted target for writes.

```sh
sh github/sync-settings.sh --apply OWNER/REPO
```

The command checks repository settings and all pages of local rulesets before any change. It creates a missing ruleset or adds missing protections to a compatible one. It refuses duplicate matches, different scope or bypass lists and extra rules. Review those conflicts manually. Missing ruleset access, including an unsupported plan, fails the check. It does not evaluate inherited policy.

The command refuses duplicate JSON keys, invalid repository IDs and repeated ruleset IDs. Applying changes also requires a valid account login.

Before writing, the command saves private recovery data in a temporary file and prints its path. Keep it until verification succeeds. It checks the plan again and confirms the account login before each write. After each write it verifies the result and checks that a repository update leaves the managed ruleset unchanged and a ruleset update leaves the managed settings unchanged. If the account or data changes unexpectedly, the command stops. Earlier changes may already be live. If a call fails, check the current state before retrying. Compare the record with newer changes before restoring individual values. Never run two writers against the same target.

## What the settings do

The ruleset is named `Protect default branch` and applies to each repo's default branch (`~DEFAULT_BRANCH`).

| Setting | Effect |
|---------|--------|
| `deletion` | Nobody can delete the default branch. |
| `non_fast_forward` | Nobody can force-push to the default branch, so its history cannot be rewritten. |
| `delete_branch_on_merge` | GitHub deletes a pull request's head branch after merging it. A deleted branch can be restored from the pull request. |

The ruleset has no bypass list, so it binds the owner too. This is deliberate for a solo developer working with coding agents: an agent pushes with your own `gh` or Git credentials, so anything you may bypass, it may bypass too. The ruleset blocks only the two actions that destroy history, which no agent task needs.

It leaves out these rules on purpose:

- **Required reviews.** GitHub does not let you approve your own pull request, so with no second reviewer a required approval blocks every merge.
- **Required status checks.** Each repo's CI has different job names, and a required check that never reports blocks every merge. Agents follow the rule to merge only once CI is green instead.
- **Required pull requests.** Some repos take direct pushes to the default branch, such as a workflow that commits rebuilt files. Add a `pull_request` rule to `ruleset.json` if every change should go through a pull request.
- **Signed commits and linear history.** Cloud agents may push unsigned commits, and linear history forbids merge commits, which keep a branch's commit hashes.

## Change the settings

1. Edit `github/ruleset.json` or `github/repo-settings.json`. The ruleset file uses the request body of GitHub's [create a repository ruleset](https://docs.github.com/en/rest/repos/rules#create-a-repository-ruleset) endpoint, and the settings file takes boolean keys from its [update a repository](https://docs.github.com/en/rest/repos/repos#update-a-repository) endpoint.
2. Run `sh tests/sync_settings_test.sh`, then `sh github/sync-settings.sh --check` to see which repos will change, then apply it to each approved target as above.

To rename the ruleset, rename it on GitHub in each repo first, then change `name` in `ruleset.json`. Otherwise the script creates a second ruleset next to the old one.
