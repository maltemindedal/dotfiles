#!/bin/sh
# Gives GitHub repos the branch ruleset in github/ruleset.json and the repo
# settings in github/repo-settings.json, the same everywhere. It creates the
# ruleset where it is missing and rewrites it where it differs, matching it by
# name. It never deletes a ruleset, so rules a single repo needs stay. Needs gh,
# logged in with admin access to the repos, and jq.
#
#   sh github/sync-settings.sh [--check] [OWNER | OWNER/REPO]...
#
# With no arguments it syncs every repo you own and every repo you administer in
# an organisation, skipping archived repos and forks. OWNER syncs every repo of
# that user or organisation that is not archived or a fork. --check changes
# nothing: it lists what differs and exits 1 if any repo differs.
set -eu

usage() {
  sed -n '2,13s/^# \{0,1\}//p' "$0"
}

DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
RULESET="$DIR/ruleset.json"
SETTINGS="$DIR/repo-settings.json"
# The ruleset fields this script owns, in a form that compares equal whatever
# order GitHub returns them in.
SHAPE='{name, target, enforcement, conditions, rules: (.rules | sort_by(.type)), bypass_actors: (.bypass_actors | sort_by(.actor_type, .actor_id))}'
check=0

case ${1-} in
  -h|--help) usage; exit 0 ;;
  --check) check=1; shift ;;
esac
for arg in "$@"; do
  case $arg in
    -*|*/*/*|/*|*/|'') printf 'sync-settings: not an OWNER or OWNER/REPO: %s\n\n' "$arg" >&2; usage >&2; exit 2 ;;
  esac
done
command -v gh >/dev/null || { echo 'sync-settings: needs the GitHub CLI (gh)' >&2; exit 2; }
command -v jq >/dev/null || { echo 'sync-settings: needs jq' >&2; exit 2; }
for f in "$RULESET" "$SETTINGS"; do
  [ -f "$f" ] || { echo "sync-settings: missing $f" >&2; exit 2; }
done
want=$(jq -S -c "$SHAPE" "$RULESET")
name=$(jq -r .name "$RULESET")

list_repos() {
  if [ "$#" -eq 0 ]; then
    gh api --paginate 'user/repos?affiliation=owner,organization_member&per_page=100' \
      --jq '.[] | select(.archived | not) | select(.fork | not) | select(.permissions.admin) | .full_name' </dev/null
    return
  fi
  for arg in "$@"; do
    case $arg in
      */*) printf '%s\n' "$arg" ;;
      *) gh repo list "$arg" --limit 1000 --no-archived --source \
           --json nameWithOwner --jq '.[].nameWithOwner' </dev/null ;;
    esac
  done
}

# change <action> <what> [gh api args...]: record a change and, unless --check,
# make it. Sets failed when the call fails.
change() {
  action=$1 what=$2
  shift 2
  if [ "$check" -eq 0 ] && ! gh api "$@" >/dev/null </dev/null; then
    action="$action FAILED"
    failed=1
  fi
  changes="$changes
     $action $what"
}

repos=$(list_repos "$@")
[ -n "$repos" ] || { echo 'sync-settings: found no repos' >&2; exit 1; }

bad=0
for repo in $repos; do
  changes=
  failed=0
  note=

  # --- Repo settings ---
  if ! have=$(gh api "repos/$repo" </dev/null); then
    printf 'FAIL %s: could not read its settings\n' "$repo"
    bad=$((bad + 1))
    continue
  fi
  for key in $(printf '%s' "$have" | jq -r --slurpfile want "$SETTINGS" \
      '. as $have | $want[0] | to_entries[] | select($have[.key] != .value) | .key'); do
    change set "$key" -X PATCH "repos/$repo" --input "$SETTINGS"
    break # one PATCH sends every setting
  done

  # --- Branch ruleset ---
  # A private repo on a free plan has no rulesets, and GitHub answers 403 with an
  # upgrade message. That is a limit of the plan, not a failure of the sync.
  if ! rulesets=$(gh api "repos/$repo/rulesets?includes_parents=false" </dev/null 2>/dev/null); then
    case $rulesets in
      *'Upgrade to GitHub'*) note='no ruleset: GitHub has none for private repos on a free plan' ;;
      *) printf 'FAIL %s: could not read its rulesets\n' "$repo"; bad=$((bad + 1)); continue ;;
    esac
  else
    id=$(printf '%s' "$rulesets" | jq -r --arg name "$name" \
      'first(.[] | select(.source_type == "Repository" and .name == $name) | .id) // empty')
    if [ -z "$id" ]; then
      change create "ruleset $name" -X POST "repos/$repo/rulesets" --input "$RULESET"
    elif ! current=$(gh api "repos/$repo/rulesets/$id" </dev/null); then
      printf 'FAIL %s: could not read ruleset %s\n' "$repo" "$name"
      bad=$((bad + 1))
      continue
    elif [ "$(printf '%s' "$current" | jq -S -c "$SHAPE")" != "$want" ]; then
      change update "ruleset $name" -X PUT "repos/$repo/rulesets/$id" --input "$RULESET"
    fi
  fi

  if [ -z "$changes" ]; then
    printf 'ok   %s\n' "$repo"
  elif [ "$check" -eq 1 ]; then
    printf 'DIFF %s%s\n' "$repo" "$changes"
    bad=$((bad + 1))
  elif [ "$failed" -eq 1 ]; then
    printf 'FAIL %s%s\n' "$repo" "$changes"
    bad=$((bad + 1))
  else
    printf 'sync %s%s\n' "$repo" "$changes"
  fi
  [ -z "$note" ] || printf '     %s\n' "$note"
done

[ "$bad" -eq 0 ]
