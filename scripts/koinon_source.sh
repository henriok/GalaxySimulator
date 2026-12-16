#!/bin/bash
# The app bundle always gets the public layers: Solen and the Solborna colonies (data/koinon/public_star_chart.json)
# and the public nebula layer. The full Koïnon world is a separate content pack (scripts/build_koinon_pack.py),
# downloaded in the app ("Tillägg…"). On a machine with the private repo (henriok/Koinon-data next to this repo,
# or KOINON_DATA) the pack is built locally and used through the GSPackDirectory-koinon user default.
# GALAXY_PUBLIC=1 ignores the private repo entirely. Sourced by build_mac.sh and test_mac.sh.
KOINON_DATA="${KOINON_DATA:-$ROOT/../Koinon-data}"
KOINON_CHART="$ROOT/data/koinon/public_star_chart.json"
NEBULAE="$ROOT/data/nebulae.json"
KOINON_PACK_DIR="$ROOT/builds/KoinonPack/dev"
if [[ "${GALAXY_PUBLIC:-}" != 1 && -f "$KOINON_DATA/data/star_chart.json" ]]; then
    KOINON_PRIVATE=1
else
    KOINON_PRIVATE=0
fi
export KOINON_PRIVATE KOINON_DATA KOINON_PACK_DIR
# Python pipeline stages follow the same choice (scripts/homeworlds.py).
[[ "$KOINON_PRIVATE" == 1 ]] || export GALAXY_PUBLIC=1
