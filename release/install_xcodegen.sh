#!/usr/bin/env bash
# Installs a pinned XcodeGen on a macOS runner and adds it to PATH for later steps.
#   install_xcodegen.sh <version> <sha256 of xcodegen.zip>
set -euo pipefail
version=${1:?usage: install_xcodegen.sh <version> <sha256>}
want=${2:?usage: install_xcodegen.sh <version> <sha256>}
tmp=${RUNNER_TEMP:-${TMPDIR:-/tmp}}
zip=$tmp/xcodegen.zip
curl -fsSL -o "$zip" "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip"
have=$(shasum -a 256 "$zip" | cut -d ' ' -f 1)
if [ "$have" != "$want" ]; then
  echo "XcodeGen checksum mismatch: $have" >&2
  exit 1
fi
unzip -q -o "$zip" -d "$tmp/xcodegen-$version"
echo "$tmp/xcodegen-$version/xcodegen/bin" >> "${GITHUB_PATH:-/dev/null}"
