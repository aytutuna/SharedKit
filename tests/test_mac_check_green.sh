#!/usr/bin/env bash
# Runs mac/check_green.sh against a stand-in gh that answers from FAKE_COMPARE, FAKE_STATUS and FAKE_CHECKS.
set -u
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/gh" <<'GH'
#!/usr/bin/env bash
case $2 in
  */compare/*) echo "$FAKE_COMPARE" ;;
  */status) printf '%b' "$FAKE_STATUS" ;;
  */check-runs) printf '%b' "$FAKE_CHECKS" ;;
esac
GH
chmod +x "$tmp/gh"

fails=0
expect() { # <pass|stop> <label> <compare> <status> <checks> [ignore]
  FAKE_COMPARE=$3 FAKE_STATUS=$4 FAKE_CHECKS=$5 PATH="$tmp:$PATH" bash "$here/../mac/check_green.sh" o/r abc1234 mac/test "${6:-}" >/dev/null 2>&1
  got=$?
  if { [ "$1" = pass ] && [ "$got" != 0 ]; } || { [ "$1" = stop ] && [ "$got" = 0 ]; }; then echo "FAIL $2"; fails=$((fails + 1)); else echo "ok   $2"; fi
}
green='windows\tcompleted\tsuccess\nandroid\tcompleted\tskipped\n'
expect pass "green main" behind 'mac/test success\n' "$green"
expect stop "off main" ahead 'mac/test success\n' "$green"
expect stop "mac tests red" behind 'mac/test failure\n' "$green"
expect stop "no mac tests" behind '' "$green"
expect stop "red check" behind 'mac/test success\n' 'windows\tcompleted\tfailure\n'
expect stop "check still running" behind 'mac/test success\n' 'windows\tin_progress\t\n'
expect pass "apple check ignored" behind 'mac/test success\n' 'windows\tcompleted\tsuccess\nmacos\tcompleted\tfailure\n' '^(macos|ios)$'
expect stop "no checks" behind 'mac/test success\n' ''
exit $((fails > 0))
