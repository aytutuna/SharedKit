#!/usr/bin/env bash
# Runs mac/run.sh with a stand-in ssh that plays the Mac (FAKE_MAC) and a stand-in gh.
set -u
# run.sh runs on the PC and needs bash 4 for coproc; the Mac's own bash is 3.2.
if [ "${BASH_VERSINFO[0]}" -lt 4 ]; then echo "skip: run.sh needs bash 4"; exit 0; fi
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat > "$tmp/bin/ssh" <<'SSH'
#!/usr/bin/env bash
case "$*" in
  *"tar -C"*) cat > /dev/null; exit 0 ;;
esac
token=$(sed -n 's/.*MAC_GATE_TOKEN=\([^ ]*\).*/\1/p' <<< "$*")
case $FAKE_MAC in
  lines) for i in $(seq 1 200); do echo "line $i"; done ;;
  fail) echo before; echo after; exit 5 ;;
  gate) echo "@@GATE@@ wrong"; echo "@@GATE@@ $token"; read -r answer; echo "answer: $answer"; [ "$answer" = "go $token" ] || exit 1 ;;
  gone) echo one; echo two; exit 255 ;;
esac
SSH
cat > "$tmp/bin/gh" <<'GH'
#!/usr/bin/env bash
case $2 in
  */commits/*/status) printf 'mac/test success\n' ;;
  */commits/*/check-runs) printf 'windows\tcompleted\tsuccess\n' ;;
  */commits/*) echo 0123456789abcdef0123456789abcdef01234567 ;;
  */compare/*) echo "${FAKE_COMPARE:-identical}" ;;
  */workflows/*/runs*) echo "completed success" ;;
esac
GH
chmod +x "$tmp/bin/ssh" "$tmp/bin/gh"

fails=0
check() { if [ "$2" = 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }
run() { # <mac mode> [extra env...]; sets out and rc
  out=$(FAKE_MAC=$1 GITLIB=$tmp/gitlib PATH="$tmp/bin:$PATH" bash "$here/../mac/run.sh" --no-status Repo abc test 2>&1)
  rc=$?
}

run lines
check all-lines-read "$([ $rc = 0 ] && grep -qx 'line 200' <<< "$out" && [ "$(grep -c '^line ' <<< "$out")" = 200 ]; echo $?)"
check log-has-all-lines "$([ "$(cat "$tmp"/gitlib/Repo/.scratch/mac-kit/*.log | grep -c '^line ')" -ge 200 ]; echo $?)"
run fail
check exit-code-and-last-lines "$([ $rc = 5 ] && grep -qx after <<< "$out" && grep -q 'Mac test failed (5)' <<< "$out"; echo $?)"
run gone
check connection-lost "$([ $rc = 255 ] && grep -qx two <<< "$out"; echo $?)"
run gate
check gate-go "$([ $rc = 0 ] && grep -q '^answer: go ' <<< "$out" && ! grep -q 'answer: go wrong' <<< "$out"; echo $?)"
export FAKE_COMPARE=ahead
run gate
check gate-stop "$([ $rc = 1 ] && grep -q '^answer: stop ' <<< "$out"; echo $?)"
unset FAKE_COMPARE
exit $((fails > 0))
