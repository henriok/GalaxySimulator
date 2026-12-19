#!/bin/bash
# Fails when an app bundle carries private Koïnon content (names of the Koïnon world or its layers).
# Checks every file in the bundle, the compiled code included.
#   scripts/check_public_bundle.sh "<path to Galaxy Simulator.app>"
set -euo pipefail
APP="${1:?usage: check_public_bundle.sh <app>}"
# (Not plain "corridor": PlanetKit's shaders use it for rivers. The catalog layer is gaia_dr4_corridor.)
PATTERN="niva|tal'?ashan|karga ?vagga|kargavagga|homeworld_sky|homeworld_neighbourhood|dr4_corridor"
found=0
while IFS= read -r -d '' file; do
    if LC_ALL=C grep -aqiE "$PATTERN" "$file"; then
        echo "Private Koinon content in: ${file#"$APP"/}" >&2
        LC_ALL=C grep -aoiE "$PATTERN" "$file" | sort | uniq -c | head -5 >&2
        found=1
    fi
done < <(find "$APP" -type f -print0)
# Koïnon is a downloadable star pack: no chart in the bundle.
if [[ -e "$APP/Contents/Resources/Catalog/koinon.json" ]]; then echo "Bundle still carries koinon.json" >&2; found=1; fi
# Nebulae are downloadable packs: no nebula catalogue in the bundle.
if [[ -e "$APP/Contents/Resources/Catalog/nebulae.json" ]]; then echo "Bundle still carries nebulae.json" >&2; found=1; fi
(( found == 0 )) && echo "Public bundle check passed: no Koinon content in $(basename "$APP")"
exit "$found"
