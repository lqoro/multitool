#!/bin/bash
# Builds a release Multitool.app for Apple silicon into ./build and signs it.
# Usage: scripts/bundle.sh [--install]   (--install copies it to /Applications)
set -euo pipefail
cd "$(dirname "$0")/.."

# Quit a running copy first so its bundle can be replaced cleanly.
osascript -e 'tell application "Multitool" to quit' >/dev/null 2>&1 || true
sleep 1

swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/Multitool"
APP="build/Multitool.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Multitool"
cp scripts/Info.plist "$APP/Contents/Info.plist"

ICONSET="$(mktemp -d)/AppIcon.iconset"
swift scripts/make_icon.swift "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# A stable identity keeps macOS permissions (Accessibility, Screen Recording...) across rebuilds.
# We never create it; if "Multitool Dev" is not in the keychain, fall back to ad-hoc signing.
if security find-identity -v -p codesigning 2>/dev/null | grep -q '"Multitool Dev"'; then
    codesign --force --sign "Multitool Dev" "$APP"
    echo "Signed with the stable \"Multitool Dev\" identity."
else
    codesign --force --sign - "$APP"
    echo "Note: signed ad-hoc (no \"Multitool Dev\" identity found), so macOS permissions reset on each rebuild."
fi
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
    osascript -e 'tell application "Multitool" to quit' >/dev/null 2>&1 || true
    sleep 1
    rm -rf /Applications/Multitool.app
    cp -R "$APP" /Applications/
    echo "Installed to /Applications/Multitool.app"
fi
