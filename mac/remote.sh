#!/usr/bin/env bash
# Runs on the Mac, started by run.sh under the repo and Mac-wide locks and the watchdog.
#   remote.sh <repo> <sha> <job>
# Upload jobs work in their own clone (~/ci/<repo>-upload) from a tree with nothing left over from earlier
# runs, and in their own Rust target folder. The commit must be on a branch of the repo itself.
set -euo pipefail

repo=$1 sha=$2 job=$3
SHAREDKIT=$(cd "$(dirname "$0")/.." && pwd)
export SHAREDKIT
# File descriptor 3 carries the PC's answers to gate.sh; the job itself reads nothing.
exec 3<&0 0</dev/null
# Only the folder run.sh made is removed, never whatever the script happens to sit in.
drop_kit() { case $SHAREDKIT in */_sharedkit-*) rm -rf "$SHAREDKIT" ;; esac; }
trap drop_kit EXIT
trap 'exit 143' HUP TERM INT

export CARGO_HOME=$HOME/tools/rust/cargo RUSTUP_HOME=$HOME/tools/rust/rustup
export PATH=$CARGO_HOME/bin:$HOME/tools/xcodegen-2.46.0/xcodegen/bin:$PATH
export MAC_CI=1 MAC_CI_REPO=$repo MAC_CI_SHA=$sha

upload=
case $job in
  testflight*|macappstore*|upload*) upload=1 ;;
esac

if [ -n "$upload" ]; then
  dir=$HOME/ci/$repo-upload
  export CARGO_TARGET_DIR=$HOME/ci/target/$repo-upload
  trap 'drop_kit; rm -rf "$CARGO_TARGET_DIR" "$dir/.scratch" "$dir/kit"' EXIT
else
  dir=$HOME/ci/$repo
  export CARGO_TARGET_DIR=$HOME/ci/target/$repo
fi

if [ ! -d "$dir/.git" ]; then
  mkdir -p "$HOME/ci"
  git clone -q "https://github.com/aytutuna/$repo.git" "$dir"
fi
cd "$dir"
# Build caches and generated projects stay between test runs.
printf '.scratch/\nkit/\n*.xcodeproj/\n' > .git/info/exclude
# Only branches of the repo itself count: a commit that is only in a fork or a pull request is refused.
git fetch -q --prune origin '+refs/heads/*:refs/remotes/origin/*'
git cat-file -e "$sha^{commit}" 2>/dev/null && [ -n "$(git branch -r --contains "$sha")" ] \
  || { echo "${sha:0:7} is not on any branch of $repo" >&2; exit 2; }
git checkout -q -f --detach "$sha"
if [ -n "$upload" ]; then
  git clean -ffdqx
  rm -rf .scratch kit "$CARGO_TARGET_DIR"
else
  git clean -fdq
fi
[ "$(git rev-parse HEAD)" = "$sha" ]
[ -f scripts/mac_ci.sh ] || { echo "$repo has no scripts/mac_ci.sh at ${sha:0:7}" >&2; exit 2; }

echo "$(xcodebuild -version | tr '\n' ' ')on macOS $(sw_vers -productVersion)"

if [ -n "$upload" ]; then
  export APPLE_TEAM_ID=8XT2U634Z4
  counter=$HOME/ci/$repo.$job.build
  last=$(cat "$counter" 2>/dev/null || echo 0)
  n=$(( (last > MAC_BUILD_BASE ? last : MAC_BUILD_BASE) + 1 ))
  echo "$n" > "$counter"
  export MAC_BUILD_NUMBER=$n
  echo "build number $n"
fi

bash scripts/mac_ci.sh "$job"
