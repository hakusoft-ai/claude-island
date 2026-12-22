#!/bin/sh
# Renders every --fixture scenario's surfaces offscreen to PNG (SwiftUI ImageRenderer, light and
# dark, @2x). No screencapture, so no Screen Recording permission and no other app's windows are
# ever captured. The app creates no window or status item, reads no Keychain and uses no network.
# Output: docs/screens/<scenario>-<surface>-<light|dark>.png, to place beside mockups/.
set -eu
cd "$(dirname "$0")/.."
APP="/Volumes/Hakusoft/Xcode/DerivedData/claude-island/Build/Products/Debug/Claude Island.app"
BIN="$APP/Contents/MacOS/Claude Island"
OUT=docs/screens
[ -x "$BIN" ] || { echo "Build first: scripts/build.sh"; exit 1; }
mkdir -p "$OUT"
"$BIN" --snapshot "$OUT" "$@" </dev/null
echo "$(find "$OUT" -name '*.png' | wc -l | tr -d ' ') PNG files in $OUT"
