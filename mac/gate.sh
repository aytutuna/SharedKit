#!/usr/bin/env bash
# Asks the PC to check the upload conditions again and waits for its answer. remote.sh keeps the channel
# open as file descriptor 3.
echo @@GATE@@
read -r answer <&3
[ "$answer" = go ] || { echo "The upload checks no longer pass; nothing was uploaded." >&2; exit 1; }
