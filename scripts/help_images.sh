#!/bin/bash
# Renders the Help window's illustrations by launching the built app at each view and capturing its window
# into mac/App/Help/Images (bundled as resources). Re-run after visual changes.
# Uses only public data: the public catalog (builds/CatalogPublic, else the bundled starter) and public star packs,
# never a private catalog or packs. The user's own settings are backed up and restored afterwards.
# Usage: bash scripts/help_images.sh [shot ...]   (default: every shot; needs Screen Recording permission)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/mac/App/Help/Images"
TMP="$(mktemp -d)"
DOMAIN=se.wannheden.galaxysimulator
BACKUP="$TMP/defaults-backup.plist"
WAIT="${HELP_WAIT:-14}"
LANGUAGE="${HELP_LANGUAGE:-sv}"
[[ "$LANGUAGE" == sv || "$LANGUAGE" == en ]] || { printf 'HELP_LANGUAGE must be sv or en\n' >&2; exit 1; }
SUFFIX=""
[[ "$LANGUAGE" == en ]] && SUFFIX="-en"

CATALOG="$ROOT/builds/CatalogPublic"
[[ -f "$CATALOG/manifest.json" ]] || CATALOG="$ROOT/mac/Catalog"

defaults export "$DOMAIN" "$BACKUP" 2>/dev/null || true
# The settings the app writes back while running; restored key by key (`defaults import` does not reliably win
# over values the app has just written through cfprefsd).
KEYS=(GSLoadedStarPacks GSHiddenStarLayers GSShowOrbits GSShowBelts GSShowHabitableZone GSRealisticStar GSExtendedSearch)
restore() {
    pkill -x "Galaxy Simulator" 2>/dev/null || true
    while pgrep -x "Galaxy Simulator" >/dev/null; do sleep 0.5; done
    for key in "${KEYS[@]}"; do defaults delete "$DOMAIN" "$key" 2>/dev/null || true; done
    [[ -s "$BACKUP" ]] && python3 - "$DOMAIN" "$BACKUP" "${KEYS[@]}" <<'EOF'
import plistlib, subprocess, sys
domain, path, keys = sys.argv[1], sys.argv[2], sys.argv[3:]
saved = plistlib.load(open(path, "rb"))
for key in keys:
    value = saved.get(key)
    if isinstance(value, bool): args = ["-bool", "true" if value else "false"]
    elif isinstance(value, list): args = ["-array", *map(str, value)]
    else: continue
    subprocess.run(["defaults", "write", domain, key, *args], check=True)
EOF
    rm -rf "$TMP"
}
trap restore EXIT

# Public packs only. Every view toggle is passed explicitly, so no shot inherits state from the previous one.
BASE=(-AppleLanguages "($LANGUAGE)" -AppleLocale "$LANGUAGE" -GSCatalogDirectory "$CATALOG" -GSCatalogNoCheck YES
      -GSLoadedStarPacks '(nebulae, "black-holes", "naked-eye")' -GSHiddenStarLayers '()'
      -GSShowOrbits YES -GSShowBelts YES -GSShowHabitableZone NO -GSRealisticStar NO -GSPaused YES)

shot() {
    local id="$1"; shift
    if [[ ${#SELECTED[@]} -gt 0 && ! " ${SELECTED[*]} " =~ " $id " ]]; then return; fi
    CONFIGURATION="${CONFIGURATION:-Debug}" bash "$ROOT/scripts/capture_view.sh" "$TMP/$id.png" "$WAIT" "${BASE[@]}" "$@" >/dev/null
    while pgrep -x "Galaxy Simulator" >/dev/null; do sleep 0.5; done
    [[ -s "$TMP/$id.png" ]] || { echo "no image for $id" >&2; return 1; }
    mkdir -p "$OUT"
    sips -s format jpeg -s formatOptions 82 --resampleWidth 1600 "$TMP/$id.png" --out "$OUT/help-$id$SUFFIX.jpg" >/dev/null
    echo "help-$id$SUFFIX.jpg"
}

SELECTED=("$@")
shot galaxy           -GSInitialView galaxy -GSLabels YES
shot galaxy-star      -GSInitialView galaxy -GSLabels YES -GSFocus Sirius
shot galaxy-search    -GSInitialView galaxy -GSSearch "Tau Ceti"
shot galaxy-nebula    -GSInitialView galaxy -GSFocus "Orionnebulosan"
shot library          -GSInitialView galaxy -GSStarLibrary YES
shot system           -GSInitialView system:sol
shot system-planet    -GSInitialView system:sol -GSSelectPlanet earth
shot system-hz        -GSInitialView system:exo-gaia-dr4-2635476908753563008 -GSShowHabitableZone YES -GSShowOrbits NO
shot system-forged    -GSInitialView system:named:Altair
shot system-belts     -GSInitialView "system:named:eps Eri"
shot planet           -GSInitialView planet:sol/earth
shot planet-giant     -GSInitialView planet:sol/saturn
shot surface          -GSInitialView surface:sol/earth -GSInitialDays 0.45 -GSSkyNames YES
shot star             -GSInitialView star:sol
shot star-realistic   -GSInitialView star:sol -GSRealisticStar YES
shot star-variable    -GSInitialView "star:named:del Cep"
shot blackhole        -GSInitialView "system:named:Cyg X-1"
# Close and against the Milky Way, so the shadow and the lensed arcs show (a dormant hole has no disk).
shot blackhole-dormant -GSInitialView "system:named:Gaia-BH3" -GSCameraRadius 26 -GSCameraYaw 0 -GSCameraPitch 5
