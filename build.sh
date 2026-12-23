#!/bin/zsh
# Builds Ringtape.app. Only needs Apple's Command Line Tools.
# Builds for this Mac by default. For Apple silicon and Intel: ARCHS="arm64 x86_64" ./build.sh
set -euo pipefail
cd "${0:A:h}"
APP="Ringtape.app"
ARCHS=(${=ARCHS:-$(uname -m)})
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$WORK/AppIcon.iconset"
for arch in $ARCHS; do
    swiftc -O -swift-version 5 -parse-as-library -target "$arch-apple-macos14.4" \
        Sources/*.swift -o "$WORK/Ringtape-$arch"
done
lipo -create "$WORK"/Ringtape-* -output "$APP/Contents/MacOS/Ringtape"
cp Info.plist "$APP/Contents/Info.plist"
# The version comes from Info.plist; the build number is the number of commits.
if build=$(git rev-list --count HEAD 2>/dev/null); then
    plutil -replace CFBundleVersion -string "$build" "$APP/Contents/Info.plist"
fi
cp -R Resources/*.lproj "$APP/Contents/Resources/"
swiftc icon.swift -o "$WORK/icon"
"$WORK/icon" "$WORK/AppIcon.iconset"
iconutil -c icns "$WORK/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"
echo "Done: $PWD/$APP"
