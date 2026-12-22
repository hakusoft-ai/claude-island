#!/bin/sh
# Renders App/Art/AppIcon.svg into AppIcon.appiconset (16–512 @1x/@2x) and copies the template
# glyph into MenuBarGlyph.imageset. Uses headless Chrome for SVG (gradients, transparency), then
# sips to downscale. Re-run whenever the art changes; output is committed.
set -eu
cd "$(dirname "$0")/.."
python3 -I scripts/make-icon-svgs.py App/Art
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
SET=App/Assets.xcassets/AppIcon.appiconset
GLYPH=App/Assets.xcassets/MenuBarGlyph.imageset
mkdir -p "$SET" "$GLYPH"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/ctm-icon.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
printf '<html><body style="margin:0;background:transparent"><img src="file://%s" width="1024" height="1024"></body></html>' \
  "$PWD/App/Art/AppIcon.svg" > "$WORK/icon.html"
if [ -x "$CHROME" ]; then
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars --default-background-color=00000000 \
    --window-size=1024,1024 --screenshot="$WORK/1024.png" "file://$WORK/icon.html" >/dev/null 2>&1
else
  qlmanage -t -s 1024 -o "$WORK" App/Art/AppIcon.svg >/dev/null && mv "$WORK/AppIcon.svg.png" "$WORK/1024.png"
fi
for px in 16 32 64 128 256 512 1024; do
  sips -z "$px" "$px" "$WORK/1024.png" --out "$SET/icon_${px}.png" >/dev/null
done
cat > "$SET/Contents.json" <<'JSON'
{
  "images" : [
    { "idiom" : "mac", "scale" : "1x", "size" : "16x16",   "filename" : "icon_16.png" },
    { "idiom" : "mac", "scale" : "2x", "size" : "16x16",   "filename" : "icon_32.png" },
    { "idiom" : "mac", "scale" : "1x", "size" : "32x32",   "filename" : "icon_32.png" },
    { "idiom" : "mac", "scale" : "2x", "size" : "32x32",   "filename" : "icon_64.png" },
    { "idiom" : "mac", "scale" : "1x", "size" : "128x128", "filename" : "icon_128.png" },
    { "idiom" : "mac", "scale" : "2x", "size" : "128x128", "filename" : "icon_256.png" },
    { "idiom" : "mac", "scale" : "1x", "size" : "256x256", "filename" : "icon_256.png" },
    { "idiom" : "mac", "scale" : "2x", "size" : "256x256", "filename" : "icon_512.png" },
    { "idiom" : "mac", "scale" : "1x", "size" : "512x512", "filename" : "icon_512.png" },
    { "idiom" : "mac", "scale" : "2x", "size" : "512x512", "filename" : "icon_1024.png" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON
cp App/Art/MenuBarGlyph.svg "$GLYPH/MenuBarGlyph.svg"
cat > "$GLYPH/Contents.json" <<'JSON'
{
  "images" : [ { "filename" : "MenuBarGlyph.svg", "idiom" : "universal" } ],
  "info" : { "author" : "xcode", "version" : 1 },
  "properties" : { "preserves-vector-representation" : true, "template-rendering-intent" : "template" }
}
JSON
printf '{\n  "info" : { "author" : "xcode", "version" : 1 }\n}\n' > App/Assets.xcassets/Contents.json
echo "icons exported"
