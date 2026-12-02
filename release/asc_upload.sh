#!/usr/bin/env bash
# Signs an archive on export with the team's App Store Connect API key and uploads it.
#   asc_upload.sh --archive <.xcarchive> [--team <id>] [--export-options <plist>] [--export-dir <dir>]
#       [--manual-signing] [--key-file <.p8>] [--key-id <id>] [--issuer-id <id>] [--dry-run]
# Reads APPSTORE_KEY_ID, APPSTORE_ISSUER_ID and APPSTORE_PRIVATE_KEY (the .p8 text) from the environment, or
# takes the ids as arguments and the key from a file with --key-file, which is used where it is and not copied.
# Without --export-options a plist with cloud-managed signing is written, which needs --team (or
# APPLE_TEAM_ID); --manual-signing leaves out -allowProvisioningUpdates for an options file that names
# its own certificate and profile. The key lives in a private temp folder that is removed on exit.
set -euo pipefail

archive= team=${APPLE_TEAM_ID:-} options= out= manual= dry= keyfile=
while [ $# -gt 0 ]; do
  case $1 in
    --archive) archive=$2; shift 2 ;;
    --team) team=$2; shift 2 ;;
    --export-options) options=$2; shift 2 ;;
    --export-dir) out=$2; shift 2 ;;
    --manual-signing) manual=1; shift ;;
    --key-file) keyfile=$2; shift 2 ;;
    --key-id) APPSTORE_KEY_ID=$2; shift 2 ;;
    --issuer-id) APPSTORE_ISSUER_ID=$2; shift 2 ;;
    --dry-run) dry=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ -n "$archive" ] || { echo "missing --archive" >&2; exit 2; }
[ -n "$options" ] || [ -n "$team" ] || { echo "give --team or --export-options" >&2; exit 2; }

missing=
names=(APPSTORE_KEY_ID APPSTORE_ISSUER_ID)
[ -n "$keyfile" ] || names+=(APPSTORE_PRIVATE_KEY)
for name in "${names[@]}"; do
  [ -n "${!name:-}" ] || missing="$missing $name"
done
if [ -n "$missing" ]; then
  echo "Missing secrets:$missing" >&2
  exit 1
fi

work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/asc.XXXXXX")
trap 'rm -rf "$work"' EXIT
out=${out:-$work/export}
key=${keyfile:-$work/AuthKey_$APPSTORE_KEY_ID.p8}

if [ -z "$options" ]; then
  options=$work/ExportOptions.plist
  cat > "$options" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key>
  <string>app-store-connect</string>
  <key>destination</key>
  <string>upload</string>
  <key>teamID</key>
  <string>$team</string>
  <key>signingStyle</key>
  <string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key>
  <false/>
  <key>uploadSymbols</key>
  <true/>
</dict>
</plist>
PLIST
fi

cmd=(xcodebuild -exportArchive
  -archivePath "$archive"
  -exportOptionsPlist "$options"
  -exportPath "$out")
[ -n "$manual" ] || cmd+=(-allowProvisioningUpdates)
cmd+=(-authenticationKeyPath "$key"
  -authenticationKeyID "$APPSTORE_KEY_ID"
  -authenticationKeyIssuerID "$APPSTORE_ISSUER_ID")

if [ -n "$dry" ]; then
  printf '+'; printf ' %q' "${cmd[@]}"; printf '\n'
  exit 0
fi
if [ -z "$keyfile" ]; then
  umask 077
  printf '%s\n' "$APPSTORE_PRIVATE_KEY" > "$key"
fi
set -o pipefail
"${cmd[@]}"
