#!/bin/sh
# Regenerates the README screenshot set in docs/readme/ (mockups/readme-screenshots.html, treatment C · Poster):
#   1. renders the demo fixtures offscreen with the Debug build (scripts/shoot-fixtures.sh, output in docs/screens/),
#   2. lays each shot out in scripts/readme-shots/compose.html,
#   3. exports it with headless Google Chrome (880 x 560 pt at 2x; the social card 1200 x 630 at 1x and 2x).
# No screencapture and no real account: every pixel is a demo render or the drawn wallpaper.
# Usage: scripts/readme-shots.sh            (builds Debug first if there is no build yet)
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)
APP="/Volumes/Hakusoft/Xcode/DerivedData/claude-island/Build/Products/Debug/Claude Island.app"
CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
OUT=docs/readme
WORK=build/readme-shots
[ -x "$CHROME" ] || { echo "Google Chrome not found at: $CHROME (set CHROME=...)"; exit 1; }
[ -x "$APP/Contents/MacOS/Claude Island" ] || scripts/build.sh Debug
mkdir -p "$OUT" "$WORK"

for fixture in max notch-compact notch-warning near-limit claude-and-codex settings-about tokens-open readme-hero; do
  scripts/shoot-fixtures.sh --fixture "$fixture" >/dev/null
done

# shot id | output file | width | height | device scale
shoot() {
  id=$1; file=$2; w=$3; h=$4; scale=$5
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars --no-first-run \
    --user-data-dir="$ROOT/$WORK/chrome-profile" \
    --force-device-scale-factor="$scale" --window-size="$w,$h" --virtual-time-budget=4000 \
    --screenshot="$ROOT/$OUT/$file" "file://$ROOT/scripts/readme-shots/compose.html?shot=$id" >/dev/null 2>&1
  [ -s "$OUT/$file" ] || { echo "export failed: $file"; exit 1; }
  echo "$file  $(sips -g pixelWidth -g pixelHeight "$OUT/$file" | awk '/pixel/ {printf "%s ", $2}')"
}
shoot hero-dark  01-hero-dark.png  880 560 2
shoot hero-light 01-hero-light.png 880 560 2
shoot island     02-island.png     880 560 2
shoot pace       03-pace.png       880 560 2
shoot codex      04-codex.png      880 560 2
shoot tokens     05-tokens.png     880 560 2
shoot about      06-about.png      880 560 2
shoot social     social-card.png   1200 630 1
shoot social     social-card@2x.png 1200 630 2
rm -rf "$WORK/chrome-profile"

# Smaller files when pngquant is installed (brew install pngquant); otherwise the PNGs stay lossless.
if command -v pngquant >/dev/null 2>&1; then
  pngquant --quality=88-100 --skip-if-larger --force --ext .png "$OUT"/*.png || true
fi
for f in "$OUT"/*.png; do
  kb=$(( $(wc -c < "$f") / 1024 ))
  if [ "$kb" -gt 600 ]; then echo "warning: $(basename "$f") is ${kb} KB (target 600 KB)"; fi
done
ls -l "$OUT" | awk 'NR>1 {printf "%8d KB  %s\n", $5/1024, $9}'
