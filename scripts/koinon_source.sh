#!/bin/bash
# The app bundle only gets public layers (the starter catalog and the public nebula layer). Koïnon is two star packs
# in the library (tools/galaxy-pack/koinon_chart.py and the koinon-slice pack), downloaded in "Stjärnbibliotek…".
# On a machine with the private repo (henriok/Koinon-data next to this repo, or KOINON_DATA) development builds read
# the full private catalog. GALAXY_PUBLIC=1 ignores the private repo entirely. Sourced by build_mac.sh and test_mac.sh.
KOINON_DATA="${KOINON_DATA:-$ROOT/../Koinon-data}"
NEBULAE="$ROOT/data/nebulae.json"
if [[ "${GALAXY_PUBLIC:-}" != 1 && -f "$KOINON_DATA/data/star_chart.json" ]]; then
    KOINON_PRIVATE=1
else
    KOINON_PRIVATE=0
fi
export KOINON_PRIVATE KOINON_DATA
# Python pipeline stages follow the same choice (scripts/homeworlds.py).
[[ "$KOINON_PRIVATE" == 1 ]] || export GALAXY_PUBLIC=1
