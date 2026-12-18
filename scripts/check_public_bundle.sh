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
# The bundled chart must be the public subset (Solen and the Solborna colonies).
CHART="$APP/Contents/Resources/Catalog/koinon.json"
COUNT="$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["stars"]))' "$CHART")"
if (( COUNT > 10 )); then echo "Bundled koinon.json has $COUNT stars (expected the public subset)" >&2; found=1; fi
(( found == 0 )) && echo "Public bundle check passed: no Koinon content in $(basename "$APP")"
exit "$found"
