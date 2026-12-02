#!/usr/bin/env bash
# Runs the upload gate, then asc_upload.sh with the team's API key. The key is read from its file by that one
# call only, and its ids are masked in the output.
#   upload.sh <asc_upload.sh arguments>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
key_id=696573LMJ6
issuer=c991ec7f-acf5-4ce0-8e02-d65d57f87d2d

bash "$here/gate.sh"
set -o pipefail
bash "$here/../release/asc_upload.sh" --key-file "$HOME/.appstore/AuthKey_$key_id.p8" --key-id "$key_id" --issuer-id "$issuer" "$@" 2>&1 \
  | sed -e "s/$key_id/***/g" -e "s/$issuer/***/g"
