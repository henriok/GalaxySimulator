#!/bin/bash
# Builds the Quick Look preview extension for .gspack files and embeds it in an app bundle.
# Usage: scripts/build_quicklook.sh "<path to Galaxy Simulator.app>"
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:?usage: build_quicklook.sh <app bundle>}"
SRC="$ROOT/mac/QuickLook"
APPEX="$APP/Contents/PlugIns/StarPackPreview.appex"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist")"
rm -rf "$APPEX"
mkdir -p "$APPEX/Contents/MacOS"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" "$SRC/Info.plist" > "$APPEX/Contents/Info.plist"
# App extensions start through NSExtensionMain, not a Swift main.
xcrun swiftc -O -module-name StarPackPreview -target arm64-apple-macos14.0 \
    -parse-as-library -application-extension \
    -Xlinker -e -Xlinker _NSExtensionMain \
    -framework QuickLookUI -framework Foundation -lsqlite3 \
    "$SRC/PreviewProvider.swift" -o "$APPEX/Contents/MacOS/StarPackPreview"
codesign --force --sign - --entitlements "$SRC/StarPackPreview.entitlements" "$APPEX"
# Re-seal the host app so its signature covers the new plug-in (keeps the app's own entitlements).
APP_ENTITLEMENTS="$(mktemp)"
if codesign -d --entitlements :- "$APP" > "$APP_ENTITLEMENTS" 2>/dev/null && [[ -s "$APP_ENTITLEMENTS" ]]; then
    codesign --force --sign - --entitlements "$APP_ENTITLEMENTS" "$APP"
else
    codesign --force --sign - "$APP"
fi
rm -f "$APP_ENTITLEMENTS"
codesign --verify --deep --strict "$APP"
echo "Quick Look extension: $APPEX"
