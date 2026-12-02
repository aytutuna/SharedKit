#!/usr/bin/env bash
# Stops an upload unless the commit is the tip of main, mac/test and the other named Mac statuses are green,
# the commit's ci.yml run succeeded and every other check on it passed. Runs on the PC, where gh is signed in.
#   check_green.sh <owner/repo> <sha> <status context,context> [ignore regex for check names]
# mac/test is always required. MAC_CI_WORKFLOW names the workflow file to read instead of ci.yml.
set -euo pipefail

repo=$1 sha=$2 contexts=mac/test${3:+,$3} ignore=${4:-}
workflow=${MAC_CI_WORKFLOW:-ci.yml}
short=${sha:0:7}

state=$(gh api "repos/$repo/compare/main...$sha" --jq .status)
if [ "$state" != identical ]; then
  echo "Refusing: $short is not the tip of main ($state)." >&2
  exit 1
fi

statuses=$(gh api "repos/$repo/commits/$sha/status" --jq '.statuses[] | "\(.context) \(.state)"')
IFS=, read -ra wanted <<< "$contexts"
for context in "${wanted[@]}"; do
  grep -qxF "$context success" <<< "$statuses" || { echo "Refusing: $context is not green for $short." >&2; exit 1; }
done

run=$(gh api "repos/$repo/actions/workflows/$workflow/runs?head_sha=$sha&per_page=1" --jq '.workflow_runs[0] | "\(.status) \(.conclusion)"')
[ "$run" = "completed success" ] || { echo "Refusing: the $workflow run for $short is not green ($run)." >&2; exit 1; }

counted=0
while IFS=$'\t' read -r name run result; do
  [ -n "$name" ] || continue
  if [ -n "$ignore" ] && [[ "$name" =~ $ignore ]]; then continue; fi
  counted=$((counted + 1))
  case $run/$result in
    completed/success|completed/skipped|completed/neutral) ;;
    *) echo "Refusing: check $name is $run/${result:-none} for $short." >&2; exit 1 ;;
  esac
done < <(gh api "repos/$repo/commits/$sha/check-runs" --paginate --jq '.check_runs[] | [.name, .status, .conclusion] | @tsv')
[ "$counted" -gt 0 ] || { echo "Refusing: no GitHub checks have run for $short." >&2; exit 1; }
echo "$short is the tip of main, $contexts and $workflow passed and $counted GitHub checks are green."
