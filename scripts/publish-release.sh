#!/bin/sh
# Publishes a notarized release to the public releases repo so installed copies update themselves (Sparkle).
#   scripts/release.sh                      # archive, notarize, staple, make "Claude Island.dmg"
#   scripts/publish-release.sh <export dir> # this script
# Needs: release notes in .dev/release-notes/<version>.md ("- item" lines), the Sparkle EdDSA private key in the
# login Keychain (created once with Sparkle's generate_keys), and `gh` signed in to the releases repo's owner.
set -eu
cd "$(dirname "$0")/.."
REPO=hakusoft-ai/claude-island-releases
EXPORT="${1:?usage: publish-release.sh <ClaudeIsland-<stamp>-export dir>}"
APP="$EXPORT/Claude Island.app"
DMG_SRC=/Volumes/Hakusoft/Xcode/Archives/"Claude Island.dmg"
SPARKLE_BIN=/Volumes/Hakusoft/Xcode/DerivedData/claude-island/SourcePackages/artifacts/sparkle/Sparkle/bin
PLIST="$APP/Contents/Info.plist"

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST")
KEY=$(/usr/libexec/PlistBuddy -c "Print :SUPublicEDKey" "$PLIST" 2>/dev/null || echo "")
NOTES=.dev/release-notes/$VERSION.md

case "$KEY" in ""|__*) echo "BLOCKED: $APP has no real SUPublicEDKey; it could never verify an update."; exit 2;; esac
[ -f "$NOTES" ] || { echo "BLOCKED: write $NOTES first (one '- item' per line)."; exit 2; }
[ -x "$SPARKLE_BIN/sign_update" ] || { echo "BLOCKED: Sparkle tools missing at $SPARKLE_BIN (build once with scripts/build.sh)."; exit 2; }
if gh release view "v$VERSION" --repo "$REPO" >/dev/null 2>&1; then echo "BLOCKED: v$VERSION is already published."; exit 2; fi
xcrun stapler validate "$DMG_SRC" >/dev/null || { echo "BLOCKED: $DMG_SRC is not notarized and stapled."; exit 2; }
hdiutil imageinfo "$DMG_SRC" >/dev/null 2>&1 || { echo "BLOCKED: $DMG_SRC is not a readable disk image."; exit 2; }

OUT=$(mktemp -d "${TMPDIR:-/tmp}/ci-publish.XXXXXX")
trap 'rm -rf "$OUT"' EXIT
ASSET="Claude-Island-$VERSION.dmg"
cp "$DMG_SRC" "$OUT/$ASSET"
SIG=$("$SPARKLE_BIN/sign_update" "$OUT/$ASSET")          # sparkle:edSignature="…" length="…"
case "$SIG" in *edSignature=*) ;; *) echo "BLOCKED: sign_update gave no signature."; exit 2;; esac

ITEMS=$(sed -n 's/^- \(.*\)$/<li>\1<\/li>/p' "$NOTES")
cat > "$OUT/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Claude Island</title>
    <item>
      <title>Claude Island $VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <description><![CDATA[<h3>What's new in $VERSION</h3><ul>$ITEMS</ul>]]></description>
      <enclosure url="https://github.com/$REPO/releases/download/v$VERSION/$ASSET" type="application/octet-stream" $SIG/>
    </item>
  </channel>
</rss>
XML
xmllint --noout "$OUT/appcast.xml"

gh release create "v$VERSION" "$OUT/$ASSET" "$OUT/appcast.xml" --repo "$REPO" \
  --title "Claude Island $VERSION" --notes-file "$NOTES"
echo "published: https://github.com/$REPO/releases/tag/v$VERSION"
curl -fsSL -o /dev/null -w "feed: %{http_code} %{url_effective}\n" "https://github.com/$REPO/releases/latest/download/appcast.xml"
