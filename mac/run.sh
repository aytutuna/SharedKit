#!/usr/bin/env bash
# Runs one Apple job of a repo on the MacBook over SSH and posts the result as a commit status.
#   run.sh [--no-status] [--require ctx,ctx] [--ignore regex] <repo> <sha> <job>
# The Mac fetches that exact commit into ~/ci/<repo> and runs the repo's scripts/mac_ci.sh <job>. The log
# is kept under .scratch/mac-kit (gitlib/Lazy for the Lazy apps, the repo's own folder otherwise) and the
# status context is mac/<job>. The jobs testflight, macappstore and upload* sign and upload, so they run
# only for a commit on main whose Mac tests (--require, default mac/test) and other checks passed.
# Needs ssh key login to the Mac and gh signed in.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
host=${MAC_HOST:-aytutuna@100.94.64.45}
owner=aytutuna
gitlib=${GITLIB:-$HOME/Desktop/gitlib}
status=1 require=mac/test ignore=
while [ $# -gt 0 ]; do
  case $1 in
    --no-status) status=; shift ;;
    --require) require=$2; shift 2 ;;
    --ignore) ignore=$2; shift 2 ;;
    *) break ;;
  esac
done
[ $# = 3 ] || { echo "usage: run.sh [--no-status] [--require ctx,ctx] [--ignore regex] <repo> <sha> <job>" >&2; exit 2; }
repo=$1 job=$3
sha=$(gh api "repos/$owner/$repo/commits/$2" --jq .sha) || { echo "No commit $2 in $owner/$repo" >&2; exit 2; }

if [ -d "$gitlib/Lazy/$repo" ]; then logs=$gitlib/Lazy/.scratch/mac-kit; else logs=$gitlib/$repo/.scratch/mac-kit; fi
mkdir -p "$logs"
log=$logs/$repo-${sha:0:7}-$job-$(date +%Y%m%d-%H%M%S).log

upload=
base=0
case $job in
  testflight*|macappstore*|upload*)
    upload=1
    bash "$here/check_green.sh" "$owner/$repo" "$sha" "$require" "$ignore" || exit 1
    # Build numbers go on from the last run of the retired GitHub workflow, then from the Mac's own counter.
    wf=${job%%-*}
    base=$(gh api "repos/$owner/$repo/actions/workflows/$wf.yml/runs?per_page=1" --jq '.workflow_runs[0].run_number // 0' 2>/dev/null || echo 0)
    ;;
esac

kit='~/ci/_sharedkit-'$$
{
  echo "== $repo ${sha:0:7} $job on $host, $(date)"
  tar -C "$here/.." -cf - release mac | ssh -o ServerAliveInterval=30 "$host" "rm -rf $kit && mkdir -p $kit && tar -C $kit -xf -" || exit 255
  echo "waiting for the Mac locks"
  ssh -o ServerAliveInterval=30 "$host" \
    "lockf -k ~/ci/$repo.lock lockf -k ~/apple-ci.lock caffeinate -i env MAC_BUILD_BASE=$base bash $kit/mac/remote.sh $repo $sha $job; rc=\$?; rm -rf $kit; exit \$rc"
} 2>&1 | tee "$log"
rc=${PIPESTATUS[0]}

if [ "$rc" = 0 ]; then state=success; text="Mac $job passed"; else state=failure; text="Mac $job failed ($rc)"; fi
echo "== $text; log $log"
if [ -n "$status" ]; then
  gh api "repos/$owner/$repo/statuses/$sha" -f state=$state -f context="mac/$job" -f description="$text" >/dev/null \
    || echo "Could not post the status" >&2
fi
exit "$rc"
