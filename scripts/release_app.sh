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

# Inside out: Sparkle's helpers and framework, the Quick Look extension (sandboxed), then the app
# (no entitlements: no get-task-allow).
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
SIGN=(codesign --force --timestamp --options runtime --sign "$IDENTITY")
if [[ -d "$SPARKLE" ]]; then
    "${SIGN[@]}" "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
    "${SIGN[@]}" --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
    "${SIGN[@]}" "$SPARKLE/Versions/B/Autoupdate"
    "${SIGN[@]}" "$SPARKLE/Versions/B/Updater.app"
    "${SIGN[@]}" "$SPARKLE"
fi
APPEX="$APP/Contents/PlugIns/StarPackPreview.appex"
"${SIGN[@]}" --entitlements "$ROOT/mac/QuickLook/StarPackPreview.entitlements" "$APPEX"
"${SIGN[@]}" "$APP"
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
    # Sparkle feed: sign the zip (EdDSA key in the login keychain, backup in 1Password) and prepend the item.
    SIGN_UPDATE="$(find "$ROOT/builds/DerivedData/SourcePackages/artifacts" -path "*Sparkle/bin/sign_update" | head -1)"
    SIGNATURE="$("$SIGN_UPDATE" --account galaxysimulator "$ZIP")"
    BUILD="$(defaults read "$APP/Contents/Info" CFBundleVersion)"
    MINIMUM="$(defaults read "$APP/Contents/Info" LSMinimumSystemVersion)"
    APPCAST="$OUT/appcast.xml"
    gh release download appcast -R "$REPO" -p appcast.xml -O "$APPCAST" 2>/dev/null || true
    python3 - "$APPCAST" "$VERSION" "$BUILD" "$MINIMUM" "$SIGNATURE" \
        "https://github.com/$REPO/releases/download/v$VERSION/$(basename "$ZIP")" \
        "$(python3 "$ROOT/scripts/changelog_html.py" "$ROOT/CHANGELOG.md" "$VERSION")" <<'EOF'
import re, sys
from email.utils import formatdate
from pathlib import Path
path, version, build, minimum, signature, url, notes = sys.argv[1:]
head = ('<?xml version="1.0" encoding="utf-8"?>\n<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">\n'
        '<channel>\n<title>Galaxy Simulator</title>\n')
old = Path(path).read_text() if Path(path).exists() else head + "</channel>\n</rss>\n"
# Republishing the same build replaces its item.
old = re.sub(rf"<item>(?:(?!</item>).)*<sparkle:version>{re.escape(build)}</sparkle:version>.*?</item>\n", "", old, flags=re.S)
item = (f"<item>\n<title>Galaxy Simulator {version}</title>\n<pubDate>{formatdate(usegmt=True)}</pubDate>\n"
        f"<sparkle:version>{build}</sparkle:version>\n<sparkle:shortVersionString>{version}</sparkle:shortVersionString>\n"
        f"<sparkle:minimumSystemVersion>{minimum}</sparkle:minimumSystemVersion>\n"
        f"<description><![CDATA[{notes}]]></description>\n"
        f'<enclosure url="{url}" type="application/octet-stream" {signature}/>\n</item>\n')
marker = "<channel>\n<title>Galaxy Simulator</title>\n"
start = old.index(marker) + len(marker)
Path(path).write_text(old[:start] + item + old[start:].lstrip("\n"))
EOF
    xmllint --noout "$APPCAST"
    NOTES="$OUT/notes.md"
    awk -v v="$VERSION" '$0 ~ "^## \\[" v "\\]" {on=1; next} on && /^## \[/ {exit} on' "$ROOT/CHANGELOG.md" > "$NOTES"
    printf '\n---\nSigned with Developer ID and notarised by Apple. Unzip and move *Galaxy Simulator* to Applications. The full star catalog, the star library (⇧⌘B) and add-ons download from inside the app.\n' >> "$NOTES"
    git -C "$ROOT" rev-parse "v$VERSION" >/dev/null 2>&1 || git -C "$ROOT" tag -a "v$VERSION" -F "$NOTES"
    git -C "$ROOT" push origin "v$VERSION"
    gh release create "v$VERSION" -R "$REPO" --verify-tag --latest --title "Galaxy Simulator $VERSION" \
        --notes-file "$NOTES" "$ZIP"
    # The feed goes up last, so the app is never offered a version whose download is missing.
    gh release view appcast -R "$REPO" >/dev/null 2>&1 || gh release create appcast -R "$REPO" --latest=false \
        --title "Uppdateringsflöde (appcast)" --notes "Sparkle-flödet som appen läser för att hitta nya versioner."
    gh release upload appcast -R "$REPO" --clobber "$APPCAST"
fi
