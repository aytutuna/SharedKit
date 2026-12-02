#!/usr/bin/env bash
# Stops an upload unless the commit is on main, the Mac statuses it needs are green and every other
# check on it passed. Runs on the PC, where gh is signed in.
#   check_green.sh <owner/repo> <sha> <status context,context> [ignore regex for check names]
set -euo pipefail

repo=$1 sha=$2 contexts=$3 ignore=${4:-}
short=${sha:0:7}

state=$(gh api "repos/$repo/compare/main...$sha" --jq .status)
if [ "$state" != identical ] && [ "$state" != behind ]; then
  echo "Refusing: $short is not on main ($state)." >&2
  exit 1
fi

statuses=$(gh api "repos/$repo/commits/$sha/status" --jq '.statuses[] | "\(.context) \(.state)"')
IFS=, read -ra wanted <<< "$contexts"
for context in "${wanted[@]}"; do
  grep -qxF "$context success" <<< "$statuses" || { echo "Refusing: $context is not green for $short." >&2; exit 1; }
done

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
echo "$short is on main, $contexts passed and $counted GitHub checks are green."
