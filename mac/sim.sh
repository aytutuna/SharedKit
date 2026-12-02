#!/usr/bin/env bash
# Prints the id of the repo's own iOS Simulator, made on first use and booted.
#   sim.sh <name> <device type name> <iOS version>      e.g. sim.sh "Lazy Send CI" "iPhone 17 Pro Max" 26.5
# The caller shuts down only that device when it is done: xcrun simctl shutdown <id>.
set -euo pipefail

name=$1 type=$2 version=$3
runtime=com.apple.CoreSimulator.SimRuntime.iOS-${version//./-}
udid=$(xcrun simctl list devices -j | python3 -c '
import json, sys
name, runtime = sys.argv[1:3]
for d in json.load(sys.stdin)["devices"].get(runtime, []):
    if d["name"] == name and d.get("isAvailable", True):
        print(d["udid"])
        break
' "$name" "$runtime")
[ -n "$udid" ] || udid=$(xcrun simctl create "$name" "$type" "$runtime")
xcrun simctl bootstatus "$udid" -b >&2
echo "$udid"
