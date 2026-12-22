#!/bin/sh
# Step 10: Developer ID release. archive -> export (developer-id, manual) -> ditto zip ->
# notarytool --wait -> stapler. Xcode command line only. Needs a "Developer ID Application"
# certificate and a notarytool keychain profile (CTM_NOTARY_PROFILE). For personal use the Debug
# build from scripts/build.sh runs without any of this.
set -eu
cd "$(dirname "$0")/.."
PROFILE="${CTM_NOTARY_PROFILE:-ctm-notary}"
STAMP=$(date +%Y%m%d-%H%M%S)
ARCHIVES=/Volumes/Hakusoft/Xcode/Archives
ARCHIVE="$ARCHIVES/ClaudeIsland-$STAMP.xcarchive"
EXPORT="$ARCHIVES/ClaudeIsland-$STAMP-export"
if ! security find-identity -v -p codesigning | grep -q "Developer ID Application"; then
  echo "BLOCKED: no 'Developer ID Application' certificate in the keychain."; exit 2
fi
TEAM=$(security find-certificate -c "Developer ID Application" -p | openssl x509 -noout -subject | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p')
# Team from the certificate; this project's team when the subject carries none.
TEAM="${TEAM:-${CTM_TEAM:-NA7JLZ64Z4}}"
mkdir -p "$ARCHIVES"
xcodegen generate --quiet
xcodebuild -project ClaudeIsland.xcodeproj -scheme ClaudeIsland -configuration Release \
  -derivedDataPath /Volumes/Hakusoft/Xcode/DerivedData/claude-island -archivePath "$ARCHIVE" \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_IDENTITY="Apple Development" archive
# The archive is signed for development (a global Developer ID override also hits the Swift
# package's resource-bundle targets, which are auto-signed and reject it). The export below
# re-signs the whole app with Developer ID, which is the standard Xcode distribution flow.
OPTS=$(mktemp "${TMPDIR:-/tmp}/ctm-export.XXXXXX.plist")
cat > "$OPTS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>signingStyle</key><string>manual</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingCertificate</key><string>Developer ID Application</string>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT" -exportOptionsPlist "$OPTS"
rm -f "$OPTS"
ditto -c -k --keepParent "$EXPORT/Claude Island.app" "$EXPORT/ClaudeIsland.zip"
xcrun notarytool submit "$EXPORT/ClaudeIsland.zip" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$EXPORT/Claude Island.app"
spctl -a -vv "$EXPORT/Claude Island.app"
echo "released: $EXPORT/Claude Island.app"
scripts/make-dmg.sh "$EXPORT/Claude Island.app" "$ARCHIVES"
