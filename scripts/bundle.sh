#!/bin/bash
# Builds a release Multitool.app for Apple silicon into ./build and signs it.
# Usage: scripts/bundle.sh [--install]   (--install copies it to /Applications)
# SIGN_IDENTITY picks a signing certificate. Without it the app is signed ad-hoc: it runs on this Mac,
# and macOS asks for its permissions again after each rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."

# The prefix map keeps the folder this was built in out of the binary.
FLAGS=(-c release --arch arm64 --product Multitool -Xswiftc -file-prefix-map -Xswiftc "$PWD=.")
swift build "${FLAGS[@]}"
BIN="$(swift build "${FLAGS[@]}" --show-bin-path)/Multitool"
APP="build/Multitool.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Multitool"
strip -S -x "$APP/Contents/MacOS/Multitool"
cp scripts/Info.plist "$APP/Contents/Info.plist"
cp LICENSE "$APP/Contents/Resources/LICENSE.txt"

ICONSET="$(mktemp -d)/AppIcon.iconset"
swift scripts/make_icon.swift "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

codesign --force --options runtime --timestamp=none --entitlements scripts/Multitool.entitlements \
    --sign "${SIGN_IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
    osascript -e 'tell application "Multitool" to quit' >/dev/null 2>&1 || true
    sleep 1
    rm -rf /Applications/Multitool.app
    cp -R "$APP" /Applications/
    echo "Installed to /Applications/Multitool.app"
fi
