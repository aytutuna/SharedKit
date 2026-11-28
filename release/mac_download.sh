#!/usr/bin/env bash
# Signs a built Mac app with a Developer ID certificate, notarizes and staples it, and writes a zip (and
# a dmg) with a SHA-256 file to a folder. It uploads nothing.
#   mac_download.sh --app <App.app> --name <Name> --version <x.y.z> --out <dir>
#       [--entitlements <file>] [--dmg] [--dry-run]
# Environment: MACOS_CERT_P12_BASE64 and MACOS_CERT_P12_PASSWORD (the Developer ID Application .p12),
# and APPSTORE_KEY_ID, APPSTORE_ISSUER_ID, APPSTORE_PRIVATE_KEY (the team API key, for notarytool).
# Nested code is signed first, deepest first, then the app; the hardened runtime and a timestamp are on.
# The certificate lives in a keychain made for the run and deleted on exit.
set -euo pipefail

app= name= version= out= ent= dmg= dry=
while [ $# -gt 0 ]; do
  case $1 in
    --app) app=${2%/}; shift 2 ;;
    --name) name=$2; shift 2 ;;
    --version) version=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    --entitlements) ent=$2; shift 2 ;;
    --dmg) dmg=1; shift ;;
    --dry-run) dry=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
for v in app name version out; do
  [ -n "${!v}" ] || { echo "missing --$v" >&2; exit 2; }
done

missing=
for n in MACOS_CERT_P12_BASE64 MACOS_CERT_P12_PASSWORD APPSTORE_KEY_ID APPSTORE_ISSUER_ID APPSTORE_PRIVATE_KEY; do
  [ -n "${!n:-}" ] || missing="$missing $n"
done
if [ -n "$missing" ]; then
  echo "Missing secrets:$missing" >&2
  exit 1
fi

run() {
  if [ -n "$dry" ]; then printf '+'; printf ' %q' "$@"; printf '\n'; else "$@"; fi
}
sha256() { if command -v shasum >/dev/null; then shasum -a 256 "$@"; else sha256sum "$@"; fi; }

work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/macdl.XXXXXX")
keychain=$work/signing.keychain-db
trap 'security delete-keychain "$keychain" >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
pass=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')
key=$work/AuthKey_$APPSTORE_KEY_ID.p8
identity="Developer ID Application"
notary=(--key "$key" --key-id "$APPSTORE_KEY_ID" --issuer "$APPSTORE_ISSUER_ID")

if [ -z "$dry" ]; then
  umask 077
  printf '%s\n' "$MACOS_CERT_P12_BASE64" | base64 --decode > "$work/cert.p12"
  printf '%s\n' "$APPSTORE_PRIVATE_KEY" > "$key"
fi
run security create-keychain -p "$pass" "$keychain"
run security set-keychain-settings -lut 3600 "$keychain"
run security unlock-keychain -p "$pass" "$keychain"
run security import "$work/cert.p12" -P "$MACOS_CERT_P12_PASSWORD" -T /usr/bin/codesign -t cert -f pkcs12 -k "$keychain"
run security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$keychain"
run security list-keychains -d user -s "$keychain"

sign() { # <path> [entitlements]
  local args=(codesign --force --options runtime --timestamp --keychain "$keychain" --sign "$identity")
  [ -z "${2:-}" ] || args+=(--entitlements "$2")
  run "${args[@]}" "$1"
}

if [ -z "$dry" ] && [ -d "$app/Contents" ]; then
  # Deepest first, so an outer bundle is sealed over signed contents.
  while IFS= read -r path; do sign "$path"; done < <(
    find "$app/Contents" \( -name '*.dylib' -o -name '*.so' -o -name '*.framework' -o -name '*.xpc' -o -name '*.appex' -o -name '*.app' \) -print |
      awk '{ print length($0) "\t" $0 }' | sort -rn | cut -f 2-)
fi
sign "$app" "$ent"
run codesign --verify --deep --strict "$app"

notarize() { # <file>
  local log=$work/notary.txt
  run xcrun notarytool submit "$1" "${notary[@]}" --wait | tee "$log"
  [ -n "$dry" ] && return 0
  if ! grep -q 'status: Accepted' "$log"; then
    echo "Notarization of $1 was not accepted." >&2
    local id
    id=$(sed -n 's/^ *id: *//p' "$log" | head -n 1)
    [ -z "$id" ] || xcrun notarytool log "$id" "${notary[@]}" >&2 || true
    exit 1
  fi
}

mkdir -p "$out"
base=$name-$version
run ditto -c -k --keepParent "$app" "$work/notarize.zip"
notarize "$work/notarize.zip"
run xcrun stapler staple "$app"
run xcrun stapler validate "$app"

run ditto -c -k --keepParent "$app" "$out/$base.zip"
files=("$base.zip")
if [ -n "$dmg" ]; then
  run hdiutil create -volname "$name" -srcfolder "$app" -ov -format UDZO "$out/$base.dmg"
  sign "$out/$base.dmg"
  notarize "$out/$base.dmg"
  run xcrun stapler staple "$out/$base.dmg"
  files+=("$base.dmg")
fi

if [ -n "$dry" ]; then
  echo "+ sha256 ${files[*]} > $out/$base.sha256"
else
  (cd "$out" && sha256 "${files[@]}" > "$base.sha256")
  cat "$out/$base.sha256"
fi
