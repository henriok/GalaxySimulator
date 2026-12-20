#!/bin/bash
# Launches the built app with launch arguments and saves a window screenshot.
# Usage: scripts/capture_view.sh <out.png> <seconds> [app arguments...]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$1"; WAIT="$2"; shift 2
APP="$ROOT/builds/DerivedData/Build/Products/${CONFIGURATION:-Debug}/Galaxy Simulator.app"
pkill -x "Galaxy Simulator" 2>/dev/null || true
sleep 1
"$APP/Contents/MacOS/Galaxy Simulator" "$@" >/dev/null 2>&1 &
PID=$!
sleep "$WAIT"
WID="$(swift -e 'import CoreGraphics
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
let pid = Int(CommandLine.arguments[1])!
let w = list.filter { ($0[kCGWindowOwnerPID as String] as? Int) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }
    .max { (($0[kCGWindowBounds as String] as? [String: Double])?["Width"] ?? 0) < (($1[kCGWindowBounds as String] as? [String: Double])?["Width"] ?? 0) }
print(w?[kCGWindowNumber as String] as? Int ?? 0)' "$PID")"
# A window id of 0 would make screencapture grab the whole screen.
[[ "$WID" != 0 ]] && screencapture -x -o -l "$WID" "$OUT" || echo "no window found" >&2
kill "$PID" 2>/dev/null || true
echo "$OUT"
