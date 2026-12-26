#!/bin/bash
# Launches the built app with launch arguments and saves a window screenshot.
# Usage: scripts/capture_view.sh <out.png> <seconds> [app arguments...]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$1"; WAIT="$2"; shift 2
APP="$ROOT/builds/DerivedData/Build/Products/${CONFIGURATION:-Debug}/Galaxy Simulator.app"
pkill -x "Galaxy Simulator" 2>/dev/null || true
sleep 1
# Launch Services gives the app a GUI session; direct binary launches may have no visible window.
open -n "$APP" --args "$@"
sleep "$WAIT"
PID="$(pgrep -x "Galaxy Simulator")"
[[ -n "$PID" ]] || { printf 'app exited before capture\n' >&2; exit 1; }
WID="$(swift -e 'import CoreGraphics
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
let pid = Int(CommandLine.arguments[1])!
let w = list.filter { ($0[kCGWindowOwnerPID as String] as? Int) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }
    .max { (($0[kCGWindowBounds as String] as? [String: Double])?["Width"] ?? 0) < (($1[kCGWindowBounds as String] as? [String: Double])?["Width"] ?? 0) }
print(w?[kCGWindowNumber as String] as? Int ?? 0)' "$PID")"
# A window id of 0 would make screencapture grab the whole screen.
if [[ "$WID" == 0 ]]; then
    kill "$PID" 2>/dev/null || true
    printf 'no window found\n' >&2
    exit 1
fi
trap 'kill "$PID" 2>/dev/null || true' EXIT
screencapture -x -o -l "$WID" "$OUT"
kill "$PID" 2>/dev/null || true
echo "$OUT"
