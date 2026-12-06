#!/bin/zsh
# Builds Notch Companion and wraps it into a runnable .app bundle.
set -e
cd "$(dirname "$0")"
swift build -c release
APP="build/Notch Companion.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/NotchCompanion "$APP/Contents/MacOS/NotchCompanion"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp design/sprites.json "$APP/Contents/Resources/sprites.json"
# Ad-hoc sign with a designated requirement based on the bundle ID only, so macOS privacy
# permissions (Screen & System Audio Recording, Camera, Automation) survive rebuilds.
codesign --force --sign - -r='designated => identifier "com.safwan.notchcompanion"' "$APP"
echo "Built: $APP"
