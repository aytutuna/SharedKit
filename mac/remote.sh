#!/usr/bin/env bash
# Runs on the Mac, started by run.sh under the repo and Mac-wide locks.
#   remote.sh <repo> <sha> <job>
set -euo pipefail

repo=$1 sha=$2 job=$3
SHAREDKIT=$(cd "$(dirname "$0")/.." && pwd)
export SHAREDKIT
export CARGO_HOME=$HOME/tools/rust/cargo RUSTUP_HOME=$HOME/tools/rust/rustup
export PATH=$CARGO_HOME/bin:$HOME/tools/xcodegen-2.46.0/xcodegen/bin:$PATH
export CARGO_TARGET_DIR=$HOME/ci/target/$repo
export MAC_CI=1 MAC_CI_REPO=$repo MAC_CI_SHA=$sha

dir=$HOME/ci/$repo
if [ ! -d "$dir/.git" ]; then
  mkdir -p "$HOME/ci"
  git clone -q "https://github.com/aytutuna/$repo.git" "$dir"
fi
cd "$dir"
# Build caches and generated projects stay between runs.
printf '.scratch/\nkit/\n*.xcodeproj/\n' > .git/info/exclude
git fetch -q origin "$sha"
git checkout -q -f --detach "$sha"
git clean -fdq
[ "$(git rev-parse HEAD)" = "$sha" ]
[ -f scripts/mac_ci.sh ] || { echo "$repo has no scripts/mac_ci.sh at ${sha:0:7}" >&2; exit 2; }

echo "$(xcodebuild -version | tr '\n' ' ')on macOS $(sw_vers -productVersion)"

case $job in
  testflight*|macappstore*|upload*)
    export APPLE_TEAM_ID=8XT2U634Z4 APPSTORE_KEY_ID=696573LMJ6 APPSTORE_ISSUER_ID=c991ec7f-acf5-4ce0-8e02-d65d57f87d2d
    APPSTORE_PRIVATE_KEY=$(cat "$HOME/.appstore/AuthKey_$APPSTORE_KEY_ID.p8")
    export APPSTORE_PRIVATE_KEY
    counter=$HOME/ci/$repo.$job.build
    last=$(cat "$counter" 2>/dev/null || echo 0)
    n=$(( (last > MAC_BUILD_BASE ? last : MAC_BUILD_BASE) + 1 ))
    echo "$n" > "$counter"
    export MAC_BUILD_NUMBER=$n
    echo "build number $n"
    ;;
esac

bash scripts/mac_ci.sh "$job"
