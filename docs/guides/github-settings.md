# Keep GitHub branch protection and repo settings the same in every repo

Every repo protects its default branch with the same ruleset and deletes a pull request's branch once it is merged. [`github/ruleset.json`](../../github/ruleset.json) holds the ruleset, [`github/repo-settings.json`](../../github/repo-settings.json) holds the repo settings, and [`github/sync-settings.sh`](../../github/sync-settings.sh) applies both with the GitHub CLI.

## Requirements

- [`gh`](https://cli.github.com), logged in (`gh auth login`) as an account with admin access to the repos.
- `jq`, which macOS includes.

## Set up a new repo

After creating a repo, give it the labels and the settings:

```sh
sh github/sync-labels.sh OWNER/REPO
sh github/sync-settings.sh OWNER/REPO
```

## Check that every repo matches

```sh
sh github/sync-settings.sh --check
```

It prints `ok` for each repo that matches and `DIFF` with what it would set, create or update for each repo that does not, then exits 1 if any repo differs. It changes nothing.

## Sync the settings

```sh
sh github/sync-settings.sh
```

With no arguments the script covers every repo you own and every repo you administer in an organisation. It skips archived repos and forks. To cover other repos, name them:

```sh
sh github/sync-settings.sh xmindm                 # every repo of a user or organisation
sh github/sync-settings.sh maltemindedal/stash    # one repo
```

The script finds the ruleset by its name. It creates the ruleset where it is missing and rewrites it where its rules, target, conditions, enforcement or bypass list differ. It never deletes a ruleset, so a ruleset only one repo uses, such as one for release tags, stays. It sends the repo settings only when one of them differs.

GitHub has no rulesets or branch protection for a private repo on a free plan, such as a private repo in a free organisation. The script prints `no ruleset` with the reason for such a repo, still applies the repo settings, and does not count it as a failure.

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

1. Edit `github/ruleset.json` or `github/repo-settings.json`. The ruleset file uses the request body of GitHub's [create a repository ruleset](https://docs.github.com/en/rest/repos/rules#create-a-repository-ruleset) endpoint, and the settings file takes keys from its [update a repository](https://docs.github.com/en/rest/repos/repos#update-a-repository) endpoint.
2. Run `sh tests/sync_settings_test.sh`, then `sh github/sync-settings.sh --check` to see which repos will change, then `sh github/sync-settings.sh` to apply it.

To rename the ruleset, rename it on GitHub in each repo first, then change `name` in `ruleset.json`. Otherwise the script creates a second ruleset next to the old one.
