#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/web/"
DEST="/opt/homebrew/var/www/gaia-starmap"

if [[ ! -d "$SRC" ]]; then
  echo "Web output not found: $SRC" >&2
  exit 1
fi

mkdir -p "$DEST"
rsync -a --delete "$SRC" "$DEST/"

echo "Deployed Gaia starmap to $DEST"
