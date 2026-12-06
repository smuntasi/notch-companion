#!/bin/zsh
# Builds Notch Companion, installs it to /Applications and relaunches it.
# The installed copy registers itself to launch at login.
set -e
cd "$(dirname "$0")"
./build.sh
pkill -f "Notch Companion.app/Contents/MacOS/NotchCompanion" 2>/dev/null || true
sleep 0.5
rm -rf "/Applications/Notch Companion.app"
cp -R "build/Notch Companion.app" "/Applications/Notch Companion.app"
open "/Applications/Notch Companion.app"
echo "Installed: /Applications/Notch Companion.app"
