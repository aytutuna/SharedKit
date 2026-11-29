#!/usr/bin/env bash
# Builds the signed release APK and/or AAB with the app's own Gradle signing setup, checks that the
# outputs are signed, and copies them with a SHA-256 file to a folder. It uploads nothing.
#   android_build.sh --project <dir> --name <Name> --version <x.y.z> --out <dir>
#       [--module app] [--apk] [--aab] [--dry-run]
# Without --apk or --aab both are built. Signing comes from whatever the app's build.gradle reads
# (gradle.properties, ORG_GRADLE_PROJECT_* or its own environment variables); this script never
# touches the keystore. A release APK without a signature is refused.
set -euo pipefail

project= name= version= out= module=app apk= aab= dry=
while [ $# -gt 0 ]; do
  case $1 in
    --project) project=${2%/}; shift 2 ;;
    --name) name=$2; shift 2 ;;
    --version) version=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    --module) module=$2; shift 2 ;;
    --apk) apk=1; shift ;;
    --aab) aab=1; shift ;;
    --dry-run) dry=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
for v in project name version out; do
  [ -n "${!v}" ] || { echo "missing --$v" >&2; exit 2; }
done
[ -n "$apk$aab" ] || { apk=1; aab=1; }

tasks=()
[ -z "$apk" ] || tasks+=(":$module:assembleRelease")
[ -z "$aab" ] || tasks+=(":$module:bundleRelease")
gradle=("$project/gradlew" -p "$project" --no-daemon "${tasks[@]}")
if [ -n "$dry" ]; then
  printf '+'; printf ' %q' "${gradle[@]}"; printf '\n'
  exit 0
fi
"${gradle[@]}"

sha256() { if command -v shasum >/dev/null; then shasum -a 256 "$@"; else sha256sum "$@"; fi; }
find_tool() {
  command -v "$1" 2>/dev/null && return 0
  local sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
  [ -n "$sdk" ] && ls -d "$sdk"/build-tools/*/"$1" 2>/dev/null | sort -V | tail -n 1
}
newest() { ls -t "$@" 2>/dev/null | head -n 1; }

mkdir -p "$out"
files=()
if [ -n "$apk" ]; then
  src=$(newest "$project/$module/build/outputs/apk/release/"*.apk)
  [ -n "$src" ] || { echo "No release APK was built." >&2; exit 1; }
  case $src in *unsigned*) echo "The release APK is unsigned: $src" >&2; exit 1 ;; esac
  signer=$(find_tool apksigner || true)
  if [ -n "$signer" ]; then
    "$signer" verify "$src" || { echo "apksigner refused $src" >&2; exit 1; }
  else
    echo "apksigner not found; the signature was not verified." >&2
  fi
  cp "$src" "$out/$name-$version.apk"
  files+=("$name-$version.apk")
fi
if [ -n "$aab" ]; then
  src=$(newest "$project/$module/build/outputs/bundle/release/"*.aab)
  [ -n "$src" ] || { echo "No release AAB was built." >&2; exit 1; }
  # jarsigner exits 0 for an unsigned bundle and says so only in its output.
  verified=$("${JARSIGNER:-jarsigner}" -J-Duser.language=en -verify "$src" 2>&1) || { echo "jarsigner failed on $src" >&2; exit 1; }
  grep -qx 'jar verified\.' <<<"$verified" || { echo "The release AAB is not signed: $src" >&2; exit 1; }
  cp "$src" "$out/$name-$version.aab"
  files+=("$name-$version.aab")
fi
(cd "$out" && sha256 "${files[@]}" > "$name-$version.sha256")
cat "$out/$name-$version.sha256"
