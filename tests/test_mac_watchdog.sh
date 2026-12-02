#!/usr/bin/env bash
# Runs mac/watchdog.pl with commands that finish, hang, and ignore the stop signal.
set -u
here=$(cd "$(dirname "$0")" && pwd)
dog=$here/../mac/watchdog.pl
command -v perl >/dev/null || { echo "no perl, skipped"; exit 0; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fails=0
check() { if [ "$2" = 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }
alive() { kill -0 "$1" 2>/dev/null; }

perl "$dog" 5 bash -c 'exit 7'
check exit-code-passes "$([ $? = 7 ]; echo $?)"

# The command and the child it starts are both gone after the limit.
start=$(date +%s)
perl "$dog" 2 bash -c 'sleep 60 & echo $! > '"$tmp"'/child; wait' 2>"$tmp/err"
rc=$?
check timeout-rc "$([ $rc = 124 ]; echo $?)"
check timeout-fast "$([ $(( $(date +%s) - start )) -lt 20 ]; echo $?)"
check timeout-message "$(grep -q 'stopped after 2 seconds' "$tmp/err"; echo $?)"
sleep 1
check timeout-child-gone "$(! alive "$(cat "$tmp/child")"; echo $?)"

# The watchdog is told to stop (the PC went away): the group is killed.
perl "$dog" 60 bash -c 'sleep 60 & echo $! > '"$tmp"'/child2; wait' &
dogpid=$!
until [ -s "$tmp/child2" ]; do sleep 0.2; done
kill -HUP "$dogpid"
wait "$dogpid" 2>/dev/null
check hup-rc "$([ $? = 143 ]; echo $?)"
sleep 1
check hup-child-gone "$(! alive "$(cat "$tmp/child2")"; echo $?)"

# A broken pipe on stderr does not stop the kill.
perl "$dog" 1 bash -c 'sleep 60 & echo $! > '"$tmp"'/child3; wait' 2>&- 
check closed-stderr-rc "$([ $? = 124 ]; echo $?)"
sleep 1
check closed-stderr-child-gone "$(! alive "$(cat "$tmp/child3")"; echo $?)"
exit $((fails > 0))
