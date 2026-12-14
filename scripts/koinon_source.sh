#!/bin/bash
# Picks the Koïnon layer for the build: the private chart (henriok/Koinon-data) when it
# is checked out next to this repo or given in KOINON_DATA, otherwise the public subset
# (Solen and the Solborna colonies). Sourced by build_mac.sh and test_mac.sh.
KOINON_DATA="${KOINON_DATA:-$ROOT/../Koinon-data}"
if [[ -f "$KOINON_DATA/data/star_chart.json" ]]; then
    KOINON_CHART="$KOINON_DATA/data/star_chart.json"
    KOINON_PRIVATE=1
else
    KOINON_CHART="$ROOT/data/koinon/public_star_chart.json"
    KOINON_PRIVATE=0
fi
export KOINON_PRIVATE
