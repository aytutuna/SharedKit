#!/usr/bin/env bash
# Stops an upload or package build unless the commit is on main, the tree is clean and every named
# workflow succeeded for that exact commit.
#   check_main_green.sh [-r owner/name] [-s sha] <workflow.yml>...
# The repo defaults to GITHUB_REPOSITORY and the commit to GITHUB_SHA, else HEAD. Needs gh signed in
# (in a workflow: GH_TOKEN with actions: read). The newest run of a workflow decides, so a rerun
# replaces the failure it fixes.
set -euo pipefail

repo=${GITHUB_REPOSITORY:-}
sha=${GITHUB_SHA:-}
while getopts "r:s:" opt; do
  case $opt in
    r) repo=$OPTARG ;;
    s) sha=$OPTARG ;;
    *) exit 2 ;;
  esac
done
shift $((OPTIND - 1))
[ $# -gt 0 ] || { echo "usage: check_main_green.sh [-r owner/name] [-s sha] <workflow.yml>..." >&2; exit 2; }
[ -n "$repo" ] || { echo "no repository: pass -r owner/name" >&2; exit 2; }

if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  head=$(git rev-parse HEAD)
  sha=${sha:-$head}
  if [ "$sha" != "$head" ]; then
    echo "Refusing: the checkout is at ${head:0:7}, not ${sha:0:7}." >&2
    exit 1
  fi
  if [ -n "$(git status --porcelain)" ]; then
    echo "Refusing: the working tree has changes, so the build would not be ${sha:0:7}." >&2
    exit 1
  fi
fi
[ -n "$sha" ] || { echo "no commit: pass -s sha" >&2; exit 2; }
short=${sha:0:7}

# "behind" means the commit is in main's history, "identical" that it is main's tip.
state=$(gh api "repos/$repo/compare/main...$sha" --jq .status)
if [ "$state" != identical ] && [ "$state" != behind ]; then
  echo "Refusing: $short is not on main ($state)." >&2
  exit 1
fi

for workflow in "$@"; do
  json=$(gh run list -R "$repo" --workflow "$workflow" --commit "$sha" --limit 1 --json status,conclusion)
  status=$(printf '%s' "$json" | sed -n 's/.*"status":"\([^"]*\)".*/\1/p')
  conclusion=$(printf '%s' "$json" | sed -n 's/.*"conclusion":"\([^"]*\)".*/\1/p')
  if [ -z "$status" ]; then
    echo "Refusing: $workflow has not run for $short." >&2
    exit 1
  fi
  if [ "$status" != completed ] || [ "$conclusion" != success ]; then
    echo "Refusing: $workflow for $short is not green ($status ${conclusion:-none})." >&2
    exit 1
  fi
done
echo "$short is on main and its runs are green: $*"
