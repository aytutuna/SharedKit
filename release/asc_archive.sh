#!/usr/bin/env bash
# Archives an app for App Store Connect without signing it for real; asc_upload.sh signs on export.
#   asc_archive.sh --platform ios|macos --project <.xcodeproj> --scheme <name> --archive <.xcarchive>
#       --build-number <n> --team <id> [--derived-data <dir>] [--entitlements <path in Applications>=<file>]... [--dry-run]
# iOS archives with signing off, then signs the listed bundles ad hoc with their entitlements, since an
# unsigned build drops them; the export keeps the app group. The Mac archive is signed ad hoc, which
# keeps the sandbox entitlements. Neither needs a profile or a registered device on the runner.
set -euo pipefail

platform= project= scheme= archive= number= team= dry= dd=
ents=()
while [ $# -gt 0 ]; do
  case $1 in
    --platform) platform=$2; shift 2 ;;
    --project) project=$2; shift 2 ;;
    --scheme) scheme=$2; shift 2 ;;
    --archive) archive=$2; shift 2 ;;
    --build-number) number=$2; shift 2 ;;
    --team) team=$2; shift 2 ;;
    --derived-data) dd=$2; shift 2 ;;
    --entitlements) ents+=("$2"); shift 2 ;;
    --dry-run) dry=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
for v in platform project scheme archive number team; do
  [ -n "${!v}" ] || { echo "missing --${v/number/build-number}" >&2; exit 2; }
done

run() {
  if [ -n "$dry" ]; then printf '+'; printf ' %q' "$@"; printf '\n'; else "$@"; fi
}

case $platform in
  ios)
    dest=generic/platform=iOS
    signing=(CODE_SIGNING_ALLOWED=NO)
    ;;
  macos)
    dest=generic/platform=macOS
    signing=(CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO)
    ;;
  *) echo "--platform is ios or macos" >&2; exit 2 ;;
esac

run xcodebuild archive \
  -project "$project" \
  -scheme "$scheme" \
  -configuration Release \
  -destination "$dest" \
  -archivePath "$archive" \
  ${dd:+-derivedDataPath "$dd"} \
  CURRENT_PROJECT_VERSION="$number" \
  DEVELOPMENT_TEAM="$team" \
  "${signing[@]}"

if [ "$platform" = ios ]; then
  for pair in ${ents[@]+"${ents[@]}"}; do
    run codesign --force --sign - --entitlements "${pair#*=}" "$archive/Products/Applications/${pair%%=*}"
  done
fi
