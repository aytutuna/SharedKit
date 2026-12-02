#!/usr/bin/env bash
# Runs the App Store Connect archive and upload scripts against a fake xcodebuild and codesign.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
bin=$here/../release
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export FAKE_LOG=$tmp/log PATH="$here/fakes:$PATH" RUNNER_TEMP=$tmp
fails=0
check() { # <name> <condition result>
  if [ "$2" = 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi
}
logged() { grep -qxF -- "$1" "$FAKE_LOG"; }

: > "$FAKE_LOG"
bash "$bin/asc_archive.sh" --platform ios --project ios/A.xcodeproj --scheme A --archive "$tmp/A.xcarchive" \
  --build-number 42 --team TEAM123 \
  --entitlements A.app/PlugIns/Share.appex=ios/Share.entitlements --entitlements A.app=ios/A.entitlements
check ios-archive "$(logged "xcodebuild archive -project ios/A.xcodeproj -scheme A -configuration Release -destination generic/platform=iOS -archivePath $tmp/A.xcarchive CURRENT_PROJECT_VERSION=42 DEVELOPMENT_TEAM=TEAM123 CODE_SIGNING_ALLOWED=NO"; echo $?)"
check ios-appex "$(logged "codesign --force --sign - --entitlements ios/Share.entitlements $tmp/A.xcarchive/Products/Applications/A.app/PlugIns/Share.appex"; echo $?)"
check ios-app "$(logged "codesign --force --sign - --entitlements ios/A.entitlements $tmp/A.xcarchive/Products/Applications/A.app"; echo $?)"

: > "$FAKE_LOG"
bash "$bin/asc_archive.sh" --platform macos --project mac/M.xcodeproj --scheme M --archive "$tmp/M.xcarchive" --build-number 7 --team T
check mac-archive "$(logged "xcodebuild archive -project mac/M.xcodeproj -scheme M -configuration Release -destination generic/platform=macOS -archivePath $tmp/M.xcarchive CURRENT_PROJECT_VERSION=7 DEVELOPMENT_TEAM=T CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO"; echo $?)"
check mac-no-codesign "$(grep -q '^codesign' "$FAKE_LOG"; [ $? = 1 ]; echo $?)"

out=$(bash "$bin/asc_archive.sh" --platform ios --project p --scheme s --archive a --build-number 1 --team T --dry-run)
check archive-dry-run "$([ -z "$(cat "$FAKE_LOG" | grep -c ' -scheme s ' | grep -v '^0$')" ] && grep -q '^+ xcodebuild archive' <<<"$out"; echo $?)"
bash "$bin/asc_archive.sh" --platform tv --project p --scheme s --archive a --build-number 1 --team T 2>/dev/null
check archive-bad-platform "$([ $? = 2 ]; echo $?)"

export APPSTORE_KEY_ID=KEY1 APPSTORE_ISSUER_ID=ISSUER1 APPSTORE_PRIVATE_KEY='-----BEGIN PRIVATE KEY-----
fake
-----END PRIVATE KEY-----'
: > "$FAKE_LOG"
bash "$bin/asc_upload.sh" --archive "$tmp/A.xcarchive" --team TEAM123 --export-dir "$tmp/out"
check upload-args "$(grep -q "^xcodebuild -exportArchive -archivePath $tmp/A.xcarchive -exportOptionsPlist .* -exportPath $tmp/out -allowProvisioningUpdates -authenticationKeyPath .*/AuthKey_KEY1.p8 -authenticationKeyID KEY1 -authenticationKeyIssuerID ISSUER1\$" "$FAKE_LOG"; echo $?)"
check key-written "$(diff <(printf '%s\n' "$APPSTORE_PRIVATE_KEY") "$FAKE_LOG.key" >/dev/null; echo $?)"
check key-removed "$([ ! -e "$(cat "$FAKE_LOG.keypath")" ]; echo $?)"
check plist-team "$(grep -q '<string>TEAM123</string>' "$FAKE_LOG.plist" && grep -q '<string>app-store-connect</string>' "$FAKE_LOG.plist"; echo $?)"

: > "$FAKE_LOG"
bash "$bin/asc_upload.sh" --archive x.xcarchive --export-options mobile/ExportOptions.plist --manual-signing --export-dir e >/dev/null 2>&1
check manual-signing "$(grep -q 'exportOptionsPlist mobile/ExportOptions.plist' "$FAKE_LOG" && ! grep -q allowProvisioningUpdates "$FAKE_LOG"; echo $?)"

: > "$FAKE_LOG"
out=$(bash "$bin/asc_upload.sh" --archive x.xcarchive --team T --dry-run)
check upload-dry-run "$(grep -q '^+ xcodebuild -exportArchive' <<<"$out" && [ ! -s "$FAKE_LOG" ]; echo $?)"
check dry-run-hides-key "$(! grep -q fake <<<"$out"; echo $?)"

out=$(env -u APPSTORE_PRIVATE_KEY bash "$bin/asc_upload.sh" --archive x --team T 2>&1)
check missing-secret "$([ $? = 1 ] && grep -q 'Missing secrets: APPSTORE_PRIVATE_KEY' <<<"$out"; echo $?)"
bash "$bin/asc_upload.sh" --archive x 2>/dev/null
check needs-team "$([ $? = 2 ]; echo $?)"

: > "$FAKE_LOG"
bash "$bin/asc_archive.sh" --platform macos --project m.xcodeproj --scheme M --archive "$tmp/M2.xcarchive" --build-number 3 --team T --derived-data "$tmp/dd dir"
check archive-derived-data "$(logged "xcodebuild archive -project m.xcodeproj -scheme M -configuration Release -destination generic/platform=macOS -archivePath $tmp/M2.xcarchive -derivedDataPath $tmp/dd dir CURRENT_PROJECT_VERSION=3 DEVELOPMENT_TEAM=T CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO"; echo $?)"

: > "$FAKE_LOG"
printf 'filekey
' > "$tmp/AuthKey_K2.p8"
env -u APPSTORE_PRIVATE_KEY -u APPSTORE_KEY_ID -u APPSTORE_ISSUER_ID bash "$bin/asc_upload.sh" --archive x.xcarchive --team T --key-file "$tmp/AuthKey_K2.p8" --key-id K2 --issuer-id I2 --export-dir e
check key-file-used "$(grep -q "^xcodebuild -exportArchive .* -authenticationKeyPath $tmp/AuthKey_K2.p8 -authenticationKeyID K2 -authenticationKeyIssuerID I2\$" "$FAKE_LOG"; echo $?)"
check key-file-kept "$([ -e "$tmp/AuthKey_K2.p8" ]; echo $?)"

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
