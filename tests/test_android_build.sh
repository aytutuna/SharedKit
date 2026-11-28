#!/usr/bin/env bash
# Runs the Android build helper against a fake gradlew, apksigner and jarsigner.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
script=$here/../release/android_build.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export FAKE_LOG=$tmp/log PATH="$here/fakes:$PATH"
proj=$tmp/android
mkdir -p "$proj"
# The fake build writes what a signed or unsigned release build would, depending on FAKE_UNSIGNED.
cat > "$proj/gradlew" <<'G'
#!/usr/bin/env bash
echo "gradlew $*" >> "$FAKE_LOG"
dir=$(dirname "$0")
mkdir -p "$dir/app/build/outputs/apk/release" "$dir/app/build/outputs/bundle/release"
suffix=release; [ -z "${FAKE_UNSIGNED:-}" ] || suffix=release-unsigned
echo apk > "$dir/app/build/outputs/apk/release/app-$suffix.apk"
echo "${FAKE_AAB:-aab}" > "$dir/app/build/outputs/bundle/release/app-release.aab"
G
chmod +x "$proj/gradlew"
fails=0
check() { if [ "$2" = 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }

: > "$FAKE_LOG"
bash "$script" --project "$proj" --name App --version 1.0 --out "$tmp/out" > "$tmp/stdout" 2>&1
check both "$([ $? = 0 ] && [ -f "$tmp/out/App-1.0.apk" ] && [ -f "$tmp/out/App-1.0.aab" ] && [ "$(wc -l < "$tmp/out/App-1.0.sha256" | tr -d " ")" = 2 ]; echo $?)"
check gradle-args "$(grep -qx "gradlew -p $proj --no-daemon :app:assembleRelease :app:bundleRelease" "$FAKE_LOG"; echo $?)"
check verified "$(grep -q '^apksigner verify .*app-release.apk' "$FAKE_LOG" && grep -q '^jarsigner -J-Duser.language=en -verify' "$FAKE_LOG"; echo $?)"

rm -rf "$proj/app" "$tmp/out"; : > "$FAKE_LOG"
bash "$script" --project "$proj" --name App --version 1.0 --out "$tmp/out" --apk --module app > /dev/null 2>&1
check apk-only "$([ -f "$tmp/out/App-1.0.apk" ] && [ ! -e "$tmp/out/App-1.0.aab" ] && grep -qx "gradlew -p $proj --no-daemon :app:assembleRelease" "$FAKE_LOG"; echo $?)"

rm -rf "$proj/app"
FAKE_UNSIGNED=1 bash "$script" --project "$proj" --name App --version 2 --out "$tmp/o2" --apk > "$tmp/stdout" 2>&1
check unsigned-refused "$([ $? = 1 ] && grep -q 'unsigned' "$tmp/stdout" && [ ! -e "$tmp/o2/App-2.apk" ]; echo $?)"

rm -rf "$proj/app"
FAKE_APKSIGNER=bad bash "$script" --project "$proj" --name App --version 3 --out "$tmp/o3" --apk > "$tmp/stdout" 2>&1
check bad-signature-refused "$([ $? = 1 ] && grep -q 'apksigner refused' "$tmp/stdout"; echo $?)"

rm -rf "$proj/app"
FAKE_AAB=unsigned bash "$script" --project "$proj" --name App --version 5 --out "$tmp/o5" --aab > "$tmp/stdout" 2>&1
check unsigned-aab-refused "$([ $? = 1 ] && grep -q 'AAB is not signed' "$tmp/stdout" && [ ! -e "$tmp/o5/App-5.aab" ]; echo $?)"
rm -rf "$proj/app"
JARSIGNER=no-such-tool bash "$script" --project "$proj" --name App --version 6 --out "$tmp/o6" --aab > "$tmp/stdout" 2>&1
check missing-jarsigner-refused "$([ $? = 1 ] && grep -q 'jarsigner failed' "$tmp/stdout"; echo $?)"

: > "$FAKE_LOG"
out=$(bash "$script" --project "$proj" --name App --version 4 --out "$tmp/o4" --aab --dry-run)
check dry-run "$([ ! -s "$FAKE_LOG" ] && grep -q '^+ .*gradlew -p .* :app:bundleRelease' <<<"$out"; echo $?)"
bash "$script" --name App > /dev/null 2>&1
check missing-args "$([ $? = 2 ]; echo $?)"

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
