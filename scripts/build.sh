#!/bin/sh
# Debug build through xcodebuild only (never Expo/EAS). Output is long: run it through the
# log-summarizer helper. Usage: scripts/build.sh [Debug|Release]
set -eu
cd "$(dirname "$0")/.."
CONFIG="${1:-Debug}"
DERIVED="${CTM_DERIVED:-/Volumes/Hakusoft/Xcode/DerivedData/claude-island}"
xcodegen generate --quiet
# Debug builds for this Mac only; Release is universal (Intel Macs on macOS 14 or later).
# Signing settings go in the positional parameters ("$@") so values with spaces
# ("Apple Development") stay one argument; POSIX sh has no arrays.
set --
if [ "$CONFIG" = "Debug" ]; then
  # Apple Development identity + its team (OU) from the login keychain, if present; else ad-hoc.
  PEM=$(security find-certificate -c "Apple Development" -p 2>/dev/null || true)
  TEAM=$(printf '%s' "$PEM" | openssl x509 -noout -subject 2>/dev/null | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p')
  if [ -n "$TEAM" ]; then
    set -- "CODE_SIGN_IDENTITY=Apple Development" "DEVELOPMENT_TEAM=$TEAM"
  fi
else
  # The app target signs with "Developer ID Application" (project.yml, manual); the team must be named
  # too, or xcodebuild exits 65. Set on the command line it also reaches the package's resource
  # bundles, which accept a team but not an identity, so only the team goes here.
  set -- "DEVELOPMENT_TEAM=${CTM_TEAM:-NA7JLZ64Z4}"
fi
if [ "$CONFIG" = "Release" ]; then
  xcodebuild -project ClaudeIsland.xcodeproj -scheme ClaudeIsland -configuration "$CONFIG" \
    -derivedDataPath "$DERIVED" ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO "$@" build
else
  xcodebuild -project ClaudeIsland.xcodeproj -scheme ClaudeIsland -configuration "$CONFIG" \
    -derivedDataPath "$DERIVED" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES "$@" build
fi
echo "built: $DERIVED/Build/Products/$CONFIG/Claude Island.app"
