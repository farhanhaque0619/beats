#!/bin/bash
# Signs build/Overdrive.app with a Developer ID and the hardened runtime, notarizes it with
# Apple, staples the ticket, then rebuilds and notarizes build/Overdrive.dmg.
#
# Optional: the GitHub release is ad-hoc signed. This needs a paid Apple Developer account.
#
#   ./scripts/build-app.sh
#   DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=overdrive ./scripts/notarize.sh
#
# Create the keychain profile once with:
#   xcrun notarytool store-credentials overdrive --apple-id <your Apple ID> --team-id <TEAMID>
set -euo pipefail
cd "$(dirname "$0")/.."

: "${DEVELOPER_ID:?Set DEVELOPER_ID to your Developer ID Application signing identity}"
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE to a notarytool keychain profile}"

APP=build/Overdrive.app
if [ ! -d "$APP" ]; then
  echo "No $APP. Run scripts/build-app.sh first." >&2
  exit 1
fi

# Hardened runtime with the two entitlements Overdrive uses: audio capture for the equalizer
# and Apple Events for Dark Mode and Empty Trash.
codesign --force --options runtime --timestamp \
  --entitlements Resources/Overdrive.entitlements \
  --sign "$DEVELOPER_ID" "$APP"
codesign --verify --strict --verbose=2 "$APP"

ZIP=build/Overdrive-notarize.zip
ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$APP"
rm -f "$ZIP"

./scripts/make-dmg.sh
codesign --force --timestamp --sign "$DEVELOPER_ID" build/Overdrive.dmg
xcrun notarytool submit build/Overdrive.dmg --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple build/Overdrive.dmg
spctl --assess --type execute --verbose "$APP"
echo "Notarized $APP and build/Overdrive.dmg"
