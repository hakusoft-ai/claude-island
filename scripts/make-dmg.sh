#!/bin/sh
# Installer DMG for a notarized, stapled "Claude Island.app": the app plus an /Applications link,
# compressed (UDZO), signed with Developer ID, notarized, stapled and checked by Gatekeeper.
# Usage: scripts/make-dmg.sh "<path>/Claude Island.app" [output dir]   (Xcode command-line tools only)
set -eu
APP="$1"
OUT_DIR="${2:-/Volumes/Hakusoft/Xcode/Archives}"
PROFILE="${CTM_NOTARY_PROFILE:-ctm-notary}"
DMG="$OUT_DIR/Claude Island.dmg"
[ -d "$APP" ] || { echo "no app at $APP"; exit 2; }
xcrun stapler validate "$APP" >/dev/null || { echo "the app is not stapled; run scripts/release.sh first"; exit 2; }
IDENTITY=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application[^"]*\)".*/\1/p' | head -1)
[ -n "$IDENTITY" ] || { echo "BLOCKED: no 'Developer ID Application' certificate in the keychain."; exit 2; }
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/claude-island-dmg.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Claude Island.app"
ln -s /Applications "$STAGE/Applications"
mkdir -p "$OUT_DIR"
rm -f "$DMG"
hdiutil create -volname "Claude Island" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG"
codesign --sign "$IDENTITY" --timestamp "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
spctl -a -t open --context context:primary-signature -vv "$DMG"
echo "dmg: $DMG"
