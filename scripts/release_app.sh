#!/bin/bash
# Builds, signs (Developer ID, hardened runtime), notarises and publishes a Galaxy Simulator release.
#
#   scripts/release_app.sh [--publish]
#
# Version and notes come from the Xcode project and CHANGELOG.md. Needs the "Developer ID Application" identity in
# the login keychain and a notarytool keychain profile (NOTARY_PROFILE, default "notary"). With --publish the zip
# goes to GitHub release v<version>; the annotated tag is created from the changelog notes.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="${GALAXY_REPO:-henriok/GalaxySimulator}"
IDENTITY="${SIGN_IDENTITY:-Developer ID Application: Stendahls.net AB (ZB7365UQBS)}"
PROFILE="${NOTARY_PROFILE:-notary}"
PUBLISH="${1:-}"

GALAXY_PUBLIC=1 CONFIGURATION=Release bash "$ROOT/scripts/build_mac.sh" >/dev/null
SOURCE="$ROOT/builds/DerivedData/Build/Products/Release/Galaxy Simulator.app"
bash "$ROOT/scripts/check_public_bundle.sh" "$SOURCE"
VERSION="$(defaults read "$SOURCE/Contents/Info" CFBundleShortVersionString)"
OUT="$ROOT/builds/AppRelease/$VERSION"
APP="$OUT/Galaxy Simulator.app"
rm -rf "$OUT" && mkdir -p "$OUT"
ditto "$SOURCE" "$APP"

# Inside out: the Quick Look extension (sandboxed), then the app (no entitlements: no get-task-allow).
APPEX="$APP/Contents/PlugIns/StarPackPreview.appex"
codesign --force --timestamp --options runtime --sign "$IDENTITY" \
    --entitlements "$ROOT/mac/QuickLook/StarPackPreview.entitlements" "$APPEX"
codesign --force --timestamp --options runtime --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

ZIP="$OUT/Galaxy.Simulator-$VERSION.zip"
ditto -c -k --norsrc --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait | tee "$OUT/notary.log"
grep -q "status: Accepted" "$OUT/notary.log" || { echo "Notarisation failed (see notarytool log <id>)" >&2; exit 1; }
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute -vv "$APP"
# Re-zip so the download carries the stapled ticket.
rm -f "$ZIP" && ditto -c -k --norsrc --keepParent "$APP" "$ZIP"
echo "$ZIP ($(du -h "$ZIP" | cut -f1))"

if [[ "$PUBLISH" == "--publish" ]]; then
    NOTES="$OUT/notes.md"
    awk -v v="$VERSION" '$0 ~ "^## \\[" v "\\]" {on=1; next} on && /^## \[/ {exit} on' "$ROOT/CHANGELOG.md" > "$NOTES"
    printf '\n---\nSigned with Developer ID and notarised by Apple. Unzip and move *Galaxy Simulator* to Applications. The full star catalog, the star library (⇧⌘B) and add-ons download from inside the app.\n' >> "$NOTES"
    git -C "$ROOT" rev-parse "v$VERSION" >/dev/null 2>&1 || git -C "$ROOT" tag -a "v$VERSION" -F "$NOTES"
    git -C "$ROOT" push origin "v$VERSION"
    gh release create "v$VERSION" -R "$REPO" --verify-tag --latest --title "Galaxy Simulator $VERSION" \
        --notes-file "$NOTES" "$ZIP"
fi
