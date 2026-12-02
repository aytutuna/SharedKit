#!/usr/bin/env bash
# Asks the PC (with this run's token) to check the upload conditions again and waits for its answer. remote.sh keeps the channel
# open as file descriptor 3.
echo "@@GATE@@ $MAC_GATE_TOKEN"
read -r answer <&3 || answer=
[ "$answer" = "go $MAC_GATE_TOKEN" ] || { echo "The upload checks no longer pass; nothing was uploaded." >&2; exit 1; }
