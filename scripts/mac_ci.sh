#!/bin/bash
# The Apple job, run on the MacBook by mac/run.sh: the shell tests under the Mac's own bash 3.2.
#   mac_ci.sh test
set -euo pipefail
cd "$(dirname "$0")/.."
[ "${1:-}" = test ] || { echo "usage: mac_ci.sh test" >&2; exit 2; }
for t in tests/test_*.sh; do
  echo "== $t"
  /bin/bash "$t"
done
