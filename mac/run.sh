#!/usr/bin/env bash
# Runs one Apple job of a repo on the MacBook over SSH and posts the result as a commit status.
#   run.sh [--no-status] [--require ctx,ctx] [--ignore regex] [--base N] <repo> <sha> <job>
# The Mac fetches the repo's branches, checks that the commit is on one of them and runs the repo's
# scripts/mac_ci.sh <job> on it. The log is kept under .scratch/mac-kit (gitlib/Lazy for the Lazy apps, the
# repo's own folder otherwise) and the status context is mac/<job>.
# The jobs testflight, macappstore and upload* sign and upload. They start only for the tip of main whose
# Mac tests (mac/test always, plus --require) and ci.yml run passed, with a SharedKit that is clean and on
# origin/main; the Mac asks for the same checks again right before the upload. They run in their own clone
# of the repo, from a clean tree. --base N sets the build number to continue from when the repo has no
# GitHub workflow history to read it from.
# Needs ssh key login to the Mac and gh signed in.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
host=${MAC_HOST:-aytutuna@100.94.64.45}
owner=aytutuna
gitlib=${GITLIB:-$HOME/Desktop/gitlib}
known="test macos mac ios ios-kit ios-app testflight macappstore"

die() { echo "$*" >&2; exit 2; }

status=1 require= ignore= base_opt=
while [ $# -gt 0 ]; do
  case $1 in
    --no-status) status=; shift ;;
    --require) require=$2; shift 2 ;;
    --ignore) ignore=$2; shift 2 ;;
    --base) base_opt=$2; shift 2 ;;
    *) break ;;
  esac
done
[ $# = 3 ] || die "usage: run.sh [--no-status] [--require ctx,ctx] [--ignore regex] [--base N] <repo> <sha> <job>"
repo=$1 job=$3
[[ $repo =~ ^[A-Za-z0-9._-]+$ && $repo != .* ]] || die "Bad repo name: $repo"
[[ $job =~ ^[A-Za-z0-9._-]+$ ]] || die "Bad job name: $job"
[[ " $known " == *" $job "* ]] || die "Unknown job $job (known: $known)"
[[ $2 =~ ^[A-Za-z0-9._/-]+$ ]] || die "Bad commit: $2"
sha=$(gh api "repos/$owner/$repo/commits/$2" --jq .sha) || die "No commit $2 in $owner/$repo"

if [ -d "$gitlib/Lazy/$repo" ]; then logs=$gitlib/Lazy/.scratch/mac-kit; else logs=$gitlib/$repo/.scratch/mac-kit; fi
mkdir -p "$logs"
log=$logs/$repo-${sha:0:7}-$job-$(date +%Y%m%d-%H%M%S).log
say() { printf '%s\n' "$*" | tee -a "$log"; }

kit_sha=$(git -C "$root" rev-parse HEAD)
upload=
limit=5400
case $job in
  testflight*|macappstore*|upload*) upload=1 limit=7200 ;;
esac

green() { bash "$here/check_green.sh" "$owner/$repo" "$sha" "$require" "$ignore"; }
finish() { # <state> <text>
  say "== $2; log $log"
  if [ -n "$status" ]; then
    gh api "repos/$owner/$repo/statuses/$sha" -f state="$1" -f context="mac/$job" -f description="$2 (SharedKit ${kit_sha:0:7})" >/dev/null \
      || echo "Could not post the status" >&2
  fi
}

base=0
if [ -n "$upload" ]; then
  [ -z "$(git -C "$root" status --porcelain)" ] || die "Refusing to upload: the SharedKit tree has changes."
  git -C "$root" fetch -q origin main || die "Could not fetch SharedKit's main."
  git -C "$root" merge-base --is-ancestor HEAD origin/main || die "Refusing to upload: SharedKit ${kit_sha:0:7} is not on origin/main."
  green || exit 1
  # Build numbers go on from the last run of the retired GitHub workflow, then from the Mac's own counter.
  if [ -n "$base_opt" ]; then
    base=$base_opt
  else
    base=$(gh api "repos/$owner/$repo/actions/workflows/$job.yml/runs?per_page=1" --jq '.workflow_runs[0].run_number') || base=
  fi
  [[ $base =~ ^[0-9]+$ ]] || die "No earlier build number to continue from for $repo $job; pass --base N."
fi

kit='~/ci/_sharedkit-'$$
say "== $repo ${sha:0:7} $job on $host, SharedKit ${kit_sha:0:7}, $(date)"
git -C "$root" archive HEAD release mac | ssh -o ServerAliveInterval=30 "$host" "rm -rf $kit && mkdir -p $kit && tar -C $kit -xf -" || { finish failure "Mac $job could not start"; exit 255; }
say "waiting for the Mac locks"
q_repo=$(printf '%q' "$repo") q_job=$(printf '%q' "$job")
token=$$-$RANDOM-$(date +%s)
remote="lockf -k ~/ci/$q_repo.lock lockf -k ~/apple-ci.lock perl $kit/mac/watchdog.pl $limit nice -n 10 caffeinate -i env MAC_BUILD_BASE=$base MAC_GATE_TOKEN=$token bash $kit/mac/remote.sh $q_repo $sha $q_job; rc=\$?; rm -rf $kit; exit \$rc"

# The Mac asks for the upload checks again by printing @@GATE@@ <token> and waits for go <token> or stop <token>
# on its input. The coprocess descriptors are copied because bash closes its own when it reaps ssh, which would
# lose the end of the output; a write to a Mac that is gone must not kill this script.
trap '' PIPE
coproc MAC { ssh -o ServerAliveInterval=30 "$host" "$remote" 2>&1; }
mac_pid=$MAC_PID
exec {mac_out}<&"${MAC[0]}" {mac_in}>&"${MAC[1]}"
while IFS= read -r line <&"$mac_out"; do
  if [ "$line" = "@@GATE@@ $token" ]; then
    if green >> "$log" 2>&1; then
      say "== upload checks passed again"
      echo "go $token" >&"$mac_in" || true
    else
      say "== upload checks failed"
      echo "stop $token" >&"$mac_in" || true
    fi
  else
    printf '%s\n' "$line"
    printf '%s\n' "$line" >> "$log"
  fi
done
wait "$mac_pid"
rc=$?

if [ "$rc" = 0 ]; then finish success "Mac $job passed"; else finish failure "Mac $job failed ($rc)"; fi
exit "$rc"
