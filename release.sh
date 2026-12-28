#!/bin/zsh
# Builds the download for a GitHub release: dist/NotchCompanion-<version>.dmg and its SHA-256.
# The app is ad-hoc signed, not notarized (that needs a paid Apple developer account).
set -e
cd "$(dirname "$0")"
if [[ -n "$DEBUG_HOOKS" ]]; then echo "Refusing to release a build with DEBUG_HOOKS on"; exit 1; fi
UNIVERSAL=1 ./build.sh
APP="build/Notch Companion.app"
codesign --verify --deep --strict "$APP"
if strings -a "$APP/Contents/MacOS/NotchCompanion" | grep -q "$HOME"; then echo "The build contains your home folder path"; exit 1; fi
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
DMG="NotchCompanion-$VERSION.dmg"
STAGE=$(mktemp -d); chmod 755 "$STAGE"
trap 'rm -rf "$STAGE"' EXIT
ditto --norsrc --noextattr "$APP" "$STAGE/Notch Companion.app"
ln -s /Applications "$STAGE/Applications"
mkdir -p dist
rm -f "dist/$DMG"
hdiutil create -quiet -volname "Notch Companion" -srcfolder "$STAGE" -fs HFS+ -format UDZO "dist/$DMG"
(cd dist && shasum -a 256 "$DMG" | tee "$DMG.sha256")
echo "Release: dist/$DMG"
