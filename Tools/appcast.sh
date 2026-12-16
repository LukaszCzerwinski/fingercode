#!/bin/bash
# Writes dist/appcast.xml: the feed the app reads to learn about a new version (docs/adr/0011-updates.md).
# Run it after Tools/dist.sh has made the signed and notarised disk image of the version in project.yml.
#
# The feed that is live is fetched and the new version is added to it, with the release notes from
# docs/releases/<version>.md. The disk image and the feed are signed with the EdDSA key in the login
# keychain (made once with Sparkle's generate_keys; macOS asks before the key is used). Nothing is
# uploaded: publishing is `gh release create`, which this script prints.
#
#   FEED_URL        where the live feed is read from. Default: the SUFeedURL of the app.
#   DOWNLOAD_BASE   where releases are downloaded from. Default: the releases of the repository.
#   ED_KEY_FILE     optional: a file with the private key, instead of the keychain.
set -euo pipefail

cd "$(dirname "$0")/.."
BIN=build/SourcePackages/artifacts/sparkle/Sparkle/bin
REPO=https://github.com/LukaszCzerwinski/fingercode
setting() { sed -n "s/^ *$1: *\"\{0,1\}\([^\"]*\)\"\{0,1\} *$/\1/p" project.yml | head -1; }
VERSION=$(setting MARKETING_VERSION)
BUILD=$(setting CURRENT_PROJECT_VERSION)
FEED_URL="${FEED_URL:-$(setting SUFeedURL)}"
DOWNLOAD_BASE="${DOWNLOAD_BASE:-$REPO/releases/download}"
DMG="dist/FingerCode-$VERSION.dmg"
NOTES="docs/releases/$VERSION.md"
WORK=dist/appcast

[ -x "$BIN/generate_appcast" ] || { echo "Sparkle's tools are missing: run \`make release\` first." >&2; exit 1; }
[ -f "$DMG" ] || { echo "$DMG is missing: run Tools/dist.sh first." >&2; exit 1; }
[ -s "$NOTES" ] || { echo "$NOTES is missing: write what changed in $VERSION, in Markdown." >&2; exit 1; }

rm -rf "$WORK" dist/appcast.xml
mkdir -p "$WORK"
# A feed that does not exist yet (the first release with updates) starts empty; any other failure stops.
STATUS=$(curl --silent --show-error --location --output "$WORK/appcast.xml" --write-out "%{http_code}" "$FEED_URL")
case "$STATUS" in
    200 | 000) [ -s "$WORK/appcast.xml" ] || { echo "Could not read $FEED_URL." >&2; exit 1; } ;;
    404) rm -f "$WORK/appcast.xml" ;;
    *) echo "$FEED_URL answered $STATUS." >&2; exit 1 ;;
esac
# Sparkle compares build numbers, so each release needs a higher one than every release before it.
if [ -f "$WORK/appcast.xml" ]; then
    LATEST=$(sed -n 's/.*<sparkle:version>\([0-9]*\)<.*/\1/p' "$WORK/appcast.xml" | sort -n | tail -1)
    if [ -n "$LATEST" ] && [ "$BUILD" -le "$LATEST" ]; then
        echo "Build $BUILD is not above $LATEST, the newest in the feed: raise CURRENT_PROJECT_VERSION." >&2
        exit 1
    fi
fi

cp "$DMG" "$WORK/"
cp "$NOTES" "$WORK/FingerCode-$VERSION.md"
KEY=()
if [ -n "${ED_KEY_FILE:-}" ]; then KEY=(--ed-key-file "$ED_KEY_FILE"); fi
# No delta updates: the image is small, and one file per release keeps publishing to one upload.
"$BIN/generate_appcast" ${KEY[@]+"${KEY[@]}"} \
    --download-url-prefix "$DOWNLOAD_BASE/v$VERSION/" \
    --embed-release-notes \
    --full-release-notes-url https://fingercode.dev/changelog \
    --link https://fingercode.dev \
    --maximum-deltas 0 \
    -o "$WORK/appcast.xml" "$WORK"

grep -q "<sparkle:version>$BUILD</sparkle:version>" "$WORK/appcast.xml" \
    || { echo "The feed has no entry for build $BUILD." >&2; exit 1; }
"$BIN/sign_update" ${KEY[@]+"${KEY[@]}"} --verify "$WORK/appcast.xml"
mv "$WORK/appcast.xml" dist/appcast.xml
rm -rf "$WORK"

echo "dist/appcast.xml"
echo "Publish both files in one release; the feed address follows the latest release:"
echo "  gh release create v$VERSION $DMG dist/appcast.xml --title \"FingerCode $VERSION\" --notes-file $NOTES"
