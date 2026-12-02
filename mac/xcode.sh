# Source this with a version, such as `. mac/xcode.sh 27.2`: it points DEVELOPER_DIR at the Xcode of that
# version and fails if xcodebuild then reports another.
want=$1
DEVELOPER_DIR=
for app in /Applications/Xcode*.app; do
  if [ "$(/usr/bin/defaults read "$app/Contents/Info" CFBundleShortVersionString 2>/dev/null)" = "$want" ]; then
    DEVELOPER_DIR=$app/Contents/Developer
    break
  fi
done
[ -n "$DEVELOPER_DIR" ] || { echo "Xcode $want is not installed" >&2; return 1; }
export DEVELOPER_DIR
reported=$(xcodebuild -version)
[ "${reported%%$'\n'*}" = "Xcode $want" ] || { echo "xcodebuild reports ${reported%%$'\n'*}, not Xcode $want" >&2; return 1; }
echo "${reported%%$'\n'*}"
