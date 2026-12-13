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
# Sparkle's parts in the order its documentation gives, each as a bundle and never with --deep: the
# downloader keeps the entitlements it was built with.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
sign "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
sign "$SPARKLE/Versions/B/Autoupdate"
sign "$SPARKLE/Versions/B/Updater.app"
sign "$SPARKLE"
find "$APP/Contents/Frameworks" -maxdepth 1 -type f -name "*.dylib" | while read -r item; do sign "$item"; done
find "$APP/Contents/Helpers" -type f -perm +111 | while read -r item; do sign "$item"; done
# Signed ad hoc, the app has no team and may load Sparkle only with library validation off. With a
# Developer ID everything in the bundle is of one team, and the app is signed without that entitlement.
if [ "$IDENTITY" = "-" ]; then sign --entitlements App/AdHoc.entitlements "$APP"; else sign "$APP"; fi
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
echo "Next: Tools/appcast.sh writes the update feed for this image (docs/releasing.md)."
