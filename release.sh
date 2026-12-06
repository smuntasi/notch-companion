#!/bin/zsh
# Builds a release .app and zips it for a GitHub release: dist/NotchCompanion-<version>.zip
# The app is ad-hoc signed, not notarized (no paid Apple developer account needed).
set -e
cd "$(dirname "$0")"
./build.sh
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
mkdir -p dist
ZIP="dist/NotchCompanion-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "build/Notch Companion.app" "$ZIP"
shasum -a 256 "$ZIP"
echo "Release zip: $ZIP"
