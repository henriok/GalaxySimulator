#!/bin/bash
# Picks the Koïnon layer for the build: the private chart (henriok/Koinon-data) when it
# is checked out next to this repo or given in KOINON_DATA, otherwise the public subset
# (Solen and the Solborna colonies); the same for the nebula layer. Sourced by build_mac.sh and test_mac.sh.
# GALAXY_PUBLIC=1 forces the public data even when the private repo is present (public releases).
KOINON_DATA="${KOINON_DATA:-$ROOT/../Koinon-data}"
if [[ "${GALAXY_PUBLIC:-}" != 1 && -f "$KOINON_DATA/data/star_chart.json" ]]; then
    KOINON_CHART="$KOINON_DATA/data/star_chart.json"
    KOINON_PRIVATE=1
    NEBULAE="$KOINON_DATA/data/nebulae.json"
else
    NEBULAE="$ROOT/data/nebulae.json"
    KOINON_CHART="$ROOT/data/koinon/public_star_chart.json"
    KOINON_PRIVATE=0
fi
export KOINON_PRIVATE KOINON_DATA
# Python pipeline stages follow the same choice (scripts/homeworlds.py).
[[ "$KOINON_PRIVATE" == 1 ]] || export GALAXY_PUBLIC=1
