#!/bin/zsh
# Builds Notch Companion and wraps it into a runnable .app bundle.
#   UNIVERSAL=1        build for Apple Silicon and Intel (release.sh does this)
#   DEBUG_HOOKS=1      turn on the NOTCH_* test switches; never ship such a build
#   KEEP_PERMISSIONS=1 see below
set -e
cd "$(dirname "$0")"
FLAGS=(-c release)
[[ -n "$DEBUG_HOOKS" ]] && FLAGS+=(-Xswiftc -DDEBUG_HOOKS)
APP="build/Notch Companion.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
BIN="$APP/Contents/MacOS/NotchCompanion"
if [[ -n "$UNIVERSAL" ]]; then
  # Both at once, each in its own folder.
  PARTS=() JOBS=()
  for ARCH in arm64 x86_64; do
    swift build $FLAGS --triple $ARCH-apple-macosx14.0 --scratch-path .build/$ARCH &
    JOBS+=($!)
    PARTS+=(".build/$ARCH/$ARCH-apple-macosx/release/NotchCompanion")
  done
  for JOB in $JOBS; do wait $JOB; done
  lipo -create $PARTS -output "$BIN"
else
  DIR=.build/${DEBUG_HOOKS:+hooks}
  swift build $FLAGS --scratch-path "$DIR"
  cp "$(swift build $FLAGS --scratch-path "$DIR" --show-bin-path)/NotchCompanion" "$BIN"
fi
strip -S -x "$BIN"   # no debug info, so no paths from the machine it was built on
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp design/sprites.json design/avatars.json "$APP/Contents/Resources/"

# Hardened runtime: other programs can't inject code into the app and borrow its permissions.
SIGN=(--force --sign - --options runtime --entitlements Resources/NotchCompanion.entitlements)
# macOS normally ties the permissions you give (camera, audio, Accessibility) to this exact build, so a
# rebuild has to ask again. While developing you can tie them to the bundle ID instead, with
# KEEP_PERMISSIONS=1 or an empty .keep-permissions file. Any app using the same ID could then use them too,
# so only do this on your own Mac. Release builds never do.
if [[ -z "$UNIVERSAL" && ( -n "$KEEP_PERMISSIONS" || -f .keep-permissions ) ]]; then
  SIGN+=('-r=designated => identifier "com.safwan.notchcompanion"')
fi
codesign $SIGN "$APP"
echo "Built: $APP"
