#!/usr/bin/env bash
# Runs mac/check_green.sh against a stand-in gh that answers from FAKE_COMPARE, FAKE_STATUS, FAKE_CI and FAKE_CHECKS.
set -u
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/gh" <<'GH'
#!/usr/bin/env bash
case $2 in
  */compare/*) echo "$FAKE_COMPARE" ;;
  */status) printf '%b' "$FAKE_STATUS" ;;
  */workflows/*/runs*) echo "$FAKE_CI" ;;
  */check-runs) printf '%b' "$FAKE_CHECKS" ;;
esac
GH
chmod +x "$tmp/gh"

fails=0
expect() { # <pass|stop> <label> <compare> <status> <checks> [ignore] [ci run]
  FAKE_COMPARE=$3 FAKE_STATUS=$4 FAKE_CHECKS=$5 FAKE_CI=${7:-completed success} PATH="$tmp:$PATH" bash "$here/../mac/check_green.sh" o/r abc1234 "" "${6:-}" >/dev/null 2>&1
  got=$?
  if { [ "$1" = pass ] && [ "$got" != 0 ]; } || { [ "$1" = stop ] && [ "$got" = 0 ]; }; then echo "FAIL $2"; fails=$((fails + 1)); else echo "ok   $2"; fi
}
green='windows\tcompleted\tsuccess\nandroid\tcompleted\tskipped\n'
expect pass "green main" identical 'mac/test success\n' "$green"
expect stop "a commit that is not on main" ahead 'mac/test success\n' "$green"
expect stop "mac tests red" identical 'mac/test failure\n' "$green"
expect stop "no mac tests" identical '' "$green"
expect stop "red check" identical 'mac/test success\n' 'windows\tcompleted\tfailure\n'
expect stop "check still running" identical 'mac/test success\n' 'windows\tin_progress\t\n'
expect pass "apple check ignored" identical 'mac/test success\n' 'windows\tcompleted\tsuccess\nmacos\tcompleted\tfailure\n' '^(macos|ios)$'
expect stop "an older commit of main" behind 'mac/test success
' "$green"
expect stop "ci.yml red" identical 'mac/test success
' "$green" '' 'completed failure'
expect stop "ci.yml not run" identical 'mac/test success
' "$green" '' 'null null'
expect stop "no checks" identical 'mac/test success\n' ''
exit $((fails > 0))
