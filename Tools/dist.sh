#!/bin/bash
# Builds the release app, signs it and packs it into a disk image.
#
#   SIGN_IDENTITY   the signing identity. For a download outside the App Store this must be a
#                   "Developer ID Application: …" certificate. The default "-" signs ad hoc, which runs on
#                   this Mac only and is for trying the packaging out.
#   NOTARY_PROFILE  optional: a keychain profile made with `xcrun notarytool store-credentials`. When set,
#                   the disk image is sent to Apple's notary service and the ticket is stapled to it.
#
# Nothing leaves this Mac unless NOTARY_PROFILE is set.
set -euo pipefail

cd "$(dirname "$0")/.."
IDENTITY="${SIGN_IDENTITY:--}"
DERIVED=build
APP="$DERIVED/Build/Products/Release/FingerCode.app"
OUT=dist

make release

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG="$OUT/FingerCode-$VERSION.dmg"

# Inside out: helpers and libraries first, the app last. The hardened runtime is required for notarising.
sign() { codesign --force --timestamp=none --options runtime --sign "$IDENTITY" "$@"; }
if [ "$IDENTITY" != "-" ]; then
    sign() { codesign --force --timestamp --options runtime --sign "$IDENTITY" "$@"; }
fi
find "$APP/Contents/Frameworks" "$APP/Contents/Helpers" -type f \( -name "*.dylib" -o -perm +111 \) 2>/dev/null \
    | while read -r item; do sign "$item"; done
sign "$APP"
codesign --verify --strict --deep "$APP"

rm -rf "$OUT/stage" "$DMG"
mkdir -p "$OUT/stage"
cp -R "$APP" "$OUT/stage/"
ln -s /Applications "$OUT/stage/Applications"
hdiutil create -quiet -volname "FingerCode $VERSION" -srcfolder "$OUT/stage" -format UDZO "$DMG"
rm -rf "$OUT/stage"
if [ "$IDENTITY" != "-" ]; then codesign --force --timestamp --sign "$IDENTITY" "$DMG"; fi

if [ -n "${NOTARY_PROFILE:-}" ]; then
    if [ "$IDENTITY" = "-" ]; then
        echo "Notarising needs a Developer ID identity in SIGN_IDENTITY." >&2
        exit 1
    fi
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
fi

echo "$DMG"
shasum -a 256 "$DMG"
