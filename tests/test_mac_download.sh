#!/usr/bin/env bash
# Runs the signed Mac download script against fake security, codesign, xcrun, ditto and hdiutil.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
script=$here/../release/mac_download.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export FAKE_LOG=$tmp/log PATH="$here/fakes:$PATH" RUNNER_TEMP=$tmp
export MACOS_CERT_P12_BASE64=$(printf 'fakep12' | base64) MACOS_CERT_P12_PASSWORD=p12secret
export APPSTORE_KEY_ID=KEY1 APPSTORE_ISSUER_ID=ISSUER1 APPSTORE_PRIVATE_KEY=fakekey
app=$tmp/App.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks/X.framework/Versions/A" "$app/Contents/PlugIns/E.appex/Contents/MacOS"
touch "$app/Contents/MacOS/App" "$app/Contents/Frameworks/libz.dylib"
fails=0
check() { if [ "$2" = 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }
line() { grep -n -m1 -- "$1" "$FAKE_LOG" | cut -d: -f1; }

: > "$FAKE_LOG"
bash "$script" --app "$app" --name App --version 1.2.3 --out "$tmp/out" --entitlements ent.plist --nested-entitlements Contents/PlugIns/E.appex=e.ent --dmg > "$tmp/stdout" 2>&1
check exit "$?"
check files "$([ -f "$tmp/out/App-1.2.3.zip" ] && [ -f "$tmp/out/App-1.2.3.dmg" ] && [ -f "$tmp/out/App-1.2.3.sha256" ]; echo $?)"
check checksum-lines "$([ "$(wc -l < "$tmp/out/App-1.2.3.sha256" | tr -d " ")" = 2 ] && grep -q '[ *]App-1.2.3.zip$' "$tmp/out/App-1.2.3.sha256" && grep -q '[ *]App-1.2.3.dmg$' "$tmp/out/App-1.2.3.sha256"; echo $?)"
(cd "$tmp/out" && (shasum -a 256 -c App-1.2.3.sha256 || sha256sum -c App-1.2.3.sha256) >/dev/null 2>&1)
check checksum-verifies "$?"
check nested-before-app "$([ "$(line "$app/Contents/Frameworks/X.framework\$")" -lt "$(line "--entitlements ent.plist $app\$")" ] && [ "$(line "$app/Contents/PlugIns/E.appex\$")" -lt "$(line "--entitlements ent.plist $app\$")" ]; echo $?)"
check nested-pair "$(grep -q "^codesign .* --entitlements e.ent $app/Contents/PlugIns/E.appex\$" "$FAKE_LOG" && ! grep -q "preserve-metadata.* $app/Contents/PlugIns/E.appex\$" "$FAKE_LOG"; echo $?)"
check app-no-preserve "$(grep -q "^codesign .* --entitlements ent.plist $app\$" "$FAKE_LOG" && ! grep -q "preserve-metadata.* $app\$" "$FAKE_LOG"; echo $?)"
check unlock-before-dmg-sign "$([ "$(grep -n 'unlock-keychain' "$FAKE_LOG" | tail -n 1 | cut -d: -f1)" -gt "$(line 'hdiutil create')" ] && [ "$(grep -n 'unlock-keychain' "$FAKE_LOG" | tail -n 1 | cut -d: -f1)" -lt "$(line 'codesign.*App-1.2.3.dmg')" ]; echo $?)"
check dylib-signed "$(grep -q "^codesign --force --options runtime --timestamp --keychain .* --sign Developer ID Application --preserve-metadata=entitlements,requirements $app/Contents/Frameworks/libz.dylib\$" "$FAKE_LOG"; echo $?)"
check nested-keeps-metadata "$(grep -q "^codesign .* --preserve-metadata=entitlements,requirements .*$app/Contents/Frameworks/X.framework\$" "$FAKE_LOG" && ! grep -q "preserve-metadata.* $app\$" "$FAKE_LOG"; echo $?)"
check keychain-list-kept "$(grep -q "^security list-keychains -d user -s .*signing.keychain-db /Users/x/Library/Keychains/login.keychain-db\$" "$FAKE_LOG" && [ "$(grep '^security list-keychains -d user -s' "$FAKE_LOG" | tail -n 1)" = "security list-keychains -d user -s /Users/x/Library/Keychains/login.keychain-db" ]; echo $?)"
check keychain-timeout "$(grep -q 'set-keychain-settings -lut 21600' "$FAKE_LOG"; echo $?)"
check entitlements-on-app-and-pair "$([ "$(grep -c -- --entitlements "$FAKE_LOG")" = 2 ]; echo $?)"
check notarize-staple-order "$([ "$(line 'notarytool submit .*notarize.zip')" -lt "$(line "stapler staple $app\$")" ] && [ "$(line "stapler staple $app\$")" -lt "$(line 'hdiutil create')" ]; echo $?)"
check notary-key "$(grep -q 'notarytool submit .* --key .*AuthKey_KEY1.p8 --key-id KEY1 --issuer ISSUER1 --wait' "$FAKE_LOG"; echo $?)"
check dmg-notarized "$(grep -q 'notarytool submit .*App-1.2.3.dmg' "$FAKE_LOG" && grep -q "stapler staple .*App-1.2.3.dmg" "$FAKE_LOG"; echo $?)"
check keychain-removed "$(grep -q '^security delete-keychain' "$FAKE_LOG"; echo $?)"
check key-not-in-output "$(! grep -q fakekey "$tmp/stdout" "$FAKE_LOG"; echo $?)"

: > "$FAKE_LOG"
FAKE_NOTARY=Invalid bash "$script" --app "$app" --name App --version 2 --out "$tmp/out2" > "$tmp/stdout" 2>&1
check invalid-notarization "$([ $? = 1 ] && grep -q 'was not accepted' "$tmp/stdout" && grep -q 'notarytool log 1234-abcd' "$FAKE_LOG" && [ ! -e "$tmp/out2/App-2.zip" ]; echo $?)"

: > "$FAKE_LOG"
bash "$script" --app "$app" --name App --version 3 --out "$tmp/out3" --dry-run > "$tmp/stdout" 2>&1
check dry-run-hides-passwords "$(! grep -q p12secret "$tmp/stdout" && grep -qF -- '-P \*\*\*' "$tmp/stdout" && grep -qF -- 'create-keychain -p \*\*\*' "$tmp/stdout"; echo $?)"
check dry-run "$([ ! -e "$tmp/out3/App-3.zip" ] && ! grep -q '^\(codesign\|xcrun\|ditto\)' "$FAKE_LOG" && grep -q '^+ xcrun notarytool submit' "$tmp/stdout"; echo $?)"

env -u MACOS_CERT_P12_PASSWORD bash "$script" --app "$app" --name App --version 4 --out "$tmp/o4" > "$tmp/stdout" 2>&1
check missing-secret "$([ $? = 1 ] && grep -q 'Missing secrets: MACOS_CERT_P12_PASSWORD' "$tmp/stdout"; echo $?)"

: > "$FAKE_LOG"
bash "$script" --app "$app" --name App --version 5 --out "$tmp/o5" > "$tmp/stdout" 2>&1
check main-app-preserves-without-entitlements "$(grep -q "^codesign .* --preserve-metadata=entitlements,requirements $app\$" "$FAKE_LOG"; echo $?)"

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
