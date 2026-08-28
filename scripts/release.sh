#!/bin/bash
# Builds a signed, notarised DMG and prints the cask stanza for it.
#
# Notarisation needs credentials stored once with:
#   xcrun notarytool store-credentials "MUGA_NOTARY" --apple-id <id> --team-id <team> --password <app-specific>
# Without them the script still produces an unsigned DMG, which contributors can run after
# clearing the quarantine attribute — Gatekeeper's Control-click bypass is gone as of Sequoia.
set -euo pipefail

VERSION="${1:?usage: release.sh <version>}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/build/Muga.app"
DMG="$ROOT/build/Muga-$VERSION.dmg"
IDENTITY="${MUGA_SIGN_IDENTITY:-Developer ID Application: ArkWerx LLC (7W6LLR2DK7)}"

"$ROOT/scripts/make-app.sh" release

# Stamp the version so the cask's livecheck and Sparkle agree with the bundle.
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VERSION" "$APP/Contents/Info.plist"

if security find-identity -v -p codesigning | grep -q "$IDENTITY"; then
  echo "signing with $IDENTITY"
  codesign --force --deep --options runtime --timestamp \
           --sign "$IDENTITY" "$APP"
  codesign --verify --strict --verbose=2 "$APP"
else
  echo "no Developer ID found; producing an UNSIGNED build"
fi

rm -f "$DMG"
hdiutil create -volname "Muga" -srcfolder "$APP" -ov -format UDZO "$DMG" >/dev/null
echo "built $DMG"

if xcrun notarytool history --keychain-profile "MUGA_NOTARY" >/dev/null 2>&1; then
  echo "submitting for notarisation"
  xcrun notarytool submit "$DMG" --keychain-profile "MUGA_NOTARY" --wait
  xcrun stapler staple "$DMG"
  echo "stapled"
else
  echo "no notary profile; skipping notarisation (Gatekeeper will warn on other Macs)"
fi

SHA="$(shasum -a 256 "$DMG" | awk '{print $1}')"
echo
echo "sha256 $SHA"
echo
echo "cask stanza:"
echo "  version \"$VERSION\""
echo "  sha256 \"$SHA\""
