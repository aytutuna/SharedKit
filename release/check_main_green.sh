#!/usr/bin/env bash
# Stops an upload or package build unless the commit is on main, the tree is clean and every named
# workflow succeeded for that exact commit. Only push and workflow_dispatch runs count.
#   check_main_green.sh [-r owner/name] [-s sha] <workflow.yml>...
# The repo defaults to GITHUB_REPOSITORY and the commit to GITHUB_SHA, else HEAD. Needs gh signed in
# (in a workflow: GH_TOKEN with actions: read) and must run inside the checkout. The newest run of a
# workflow decides, so a rerun replaces the failure it fixes.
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

git rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "Refusing: not inside a git checkout, so the tree cannot be checked." >&2; exit 1; }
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
short=${sha:0:7}

# "behind" means the commit is in main's history, "identical" that it is main's tip.
state=$(gh api "repos/$repo/compare/main...$sha" --jq .status)
if [ "$state" != identical ] && [ "$state" != behind ]; then
  echo "Refusing: $short is not on main ($state)." >&2
  exit 1
fi

field() { printf '%s' "$1" | sed -n 's/.*"'"$2"'":"\([^"]*\)".*/\1/p'; }

for workflow in "$@"; do
  status= conclusion= newest=
  for event in push workflow_dispatch; do
    json=$(gh run list -R "$repo" --workflow "$workflow" --commit "$sha" --event "$event" --limit 1 --json status,conclusion,createdAt)
    created=$(field "$json" createdAt)
    if [ -n "$created" ] && [[ "$created" > "$newest" ]]; then
      newest=$created
      status=$(field "$json" status)
      conclusion=$(field "$json" conclusion)
    fi
  done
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
