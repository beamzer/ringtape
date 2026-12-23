#!/bin/zsh
# Builds Ringtape.app. Only needs Apple's Command Line Tools.
set -euo pipefail
cd "${0:A:h}"
APP="Ringtape.app"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$WORK/AppIcon.iconset"
swiftc -O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos14.4" \
    Sources/*.swift -o "$APP/Contents/MacOS/Ringtape"
cp Info.plist "$APP/Contents/Info.plist"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
swiftc icon.swift -o "$WORK/icon"
"$WORK/icon" "$WORK/AppIcon.iconset"
iconutil -c icns "$WORK/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"
echo "Done: $PWD/$APP"
