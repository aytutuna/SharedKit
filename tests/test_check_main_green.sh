#!/usr/bin/env bash
# Runs the main guard against a fake gh and a throwaway git repo.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
guard=$here/../release/check_main_green.sh
tmp=$(mktemp -d)
unset GITHUB_SHA GITHUB_REPOSITORY
trap 'rm -rf "$tmp"' EXIT
export FAKE_DIR=$tmp/fake FAKE_LOG=$tmp/log PATH="$here/fakes:$PATH"
mkdir "$FAKE_DIR" "$tmp/repo"
cd "$tmp/repo"
git init -q . && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m one
sha=$(git rev-parse HEAD)

fails=0
# expect <name> <exit code> <output pattern> -- <command...>
expect() {
  local name=$1 want=$2 pattern=$3
  shift 4
  local out code
  out=$("$@" 2>&1); code=$?
  if [ "$code" != "$want" ] || ! grep -q -- "$pattern" <<<"$out"; then
    echo "FAIL $name: exit $code (want $want), output: $out"
    fails=$((fails + 1))
  else
    echo "ok   $name"
  fi
}
setup() { # <compare> <ci push json> [swift push json]
  rm -f "$FAKE_DIR"/* "$FAKE_LOG"
  echo "$1" > "$FAKE_DIR/compare"
  [ -z "${2:-}" ] || echo "$2" > "$FAKE_DIR/run-ci.yml-push"
  [ -z "${3:-}" ] || echo "$3" > "$FAKE_DIR/run-swift.yml-push"
}
run() { echo "[{\"conclusion\":\"$2\",\"createdAt\":\"$3\",\"status\":\"$1\"}]"; }
ok=$(run completed success 2026-11-28T10:00:00Z)

setup identical "$ok"
expect green-tip 0 "on main" -- "$guard" -r o/r -s "$sha" ci.yml
grep -qx "api repos/o/r/compare/main...$sha --jq .status" "$FAKE_LOG" || { echo "FAIL compare args"; fails=$((fails + 1)); }
grep -qx "run list -R o/r --workflow ci.yml --commit $sha --event push --limit 1 --json status,conclusion,createdAt" "$FAKE_LOG" && grep -qx "run list -R o/r --workflow ci.yml --commit $sha --event workflow_dispatch --limit 1 --json status,conclusion,createdAt" "$FAKE_LOG" || { echo "FAIL run list args"; fails=$((fails + 1)); }

setup behind "$ok" "$ok"
expect green-two-workflows 0 "ci.yml swift.yml" -- "$guard" -r o/r -s "$sha" ci.yml swift.yml
setup behind "$ok"
GITHUB_REPOSITORY=o/r GITHUB_SHA=$sha expect env-defaults 0 "on main" -- "$guard" ci.yml
setup ahead "$ok"
expect not-on-main 1 "not on main (ahead)" -- "$guard" -r o/r ci.yml
setup diverged "$ok"
expect diverged 1 "not on main (diverged)" -- "$guard" -r o/r ci.yml
setup identical
expect never-ran 1 "has not run" -- "$guard" -r o/r ci.yml
setup identical "$(run completed failure 2026-11-28T10:00:00Z)"
expect failed 1 "not green (completed failure)" -- "$guard" -r o/r ci.yml
setup identical "$(run in_progress '' 2026-11-28T10:00:00Z)"
expect running 1 "not green (in_progress none)" -- "$guard" -r o/r ci.yml
setup identical "$ok" "$(run completed cancelled 2026-11-28T10:00:00Z)"
expect second-workflow-fails 1 "swift.yml for .* not green" -- "$guard" -r o/r ci.yml swift.yml
setup identical "$ok"
expect other-sha 1 "checkout is at" -- "$guard" -r o/r -s 0123456789abcdef ci.yml
expect no-workflow 2 usage -- "$guard" -r o/r
expect no-repo 2 "no repository" -- env -u GITHUB_REPOSITORY "$guard" ci.yml
echo dirty > untracked.txt
expect dirty-tree 1 "working tree has changes" -- "$guard" -r o/r ci.yml
rm untracked.txt
cd "$tmp" && mkdir plain && cd plain
setup identical "$ok"
expect outside-git 1 "not inside a git checkout" -- "$guard" -r o/r -s "$sha" ci.yml
cd "$tmp/repo"
setup identical "$(run completed failure 2026-11-28T10:00:00Z)"
echo "$(run completed success 2026-11-28T11:00:00Z)" > "$FAKE_DIR/run-ci.yml-workflow_dispatch"
expect newer-dispatch-passes 0 "on main" -- "$guard" -r o/r ci.yml
setup identical "$ok"
echo "$(run completed failure 2026-11-28T11:00:00Z)" > "$FAKE_DIR/run-ci.yml-workflow_dispatch"
expect newer-dispatch-fails 1 "not green (completed failure)" -- "$guard" -r o/r ci.yml
setup identical "$(run completed failure 2026-11-28T11:00:00Z)"
echo "$ok" > "$FAKE_DIR/run-ci.yml-workflow_dispatch"
expect newer-push-fails 1 "not green (completed failure)" -- "$guard" -r o/r ci.yml

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
