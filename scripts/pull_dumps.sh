#!/usr/bin/env bash
# Usage: pull_dumps.sh [dest-dir]   (on a Mac with Xcode; the iPhone plugged in, unlocked and trusted)
# Copies the layout dumps LiquidTube has written since its last launch (Debug.x, Documents/LiquidTube/dumps
# in the app's own container) off the iPhone over USB, into out/dumps/<time>/ unless a folder is given.
# Prints the folder. With more than one device connected: DEVICE=<name or udid> pull_dumps.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
DEST="${1:-out/dumps/$(date +%H%M%S)}"
DEVICE="${DEVICE:-}"
if [[ -z "$DEVICE" ]]; then
  TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
  xcrun devicectl list devices --json-output "$TMP/devices.json" >/dev/null 2>&1 || true
  DEVICE="$(python3 -I -c '
import json, sys
try: devices = json.load(open(sys.argv[1])).get("result", {}).get("devices", [])
except (OSError, ValueError): devices = []
ids = [d.get("identifier", "") for d in devices
       if ((d.get("properties") or {}).get("hardware") or d.get("hardwareProperties") or {}).get("reality") == "physical"]
if len(ids) != 1: sys.exit(f"{len(ids)} iPhones or iPads connected; plug one in, or set DEVICE=<name>.")
print(ids[0])' "$TMP/devices.json")"
fi
mkdir -p "$DEST"
xcrun devicectl device copy from --device "$DEVICE" --domain-type appDataContainer \
  --domain-identifier com.gios.liquidtube --source Documents/LiquidTube/dumps --destination "$DEST" >/dev/null
echo "$DEST ($(find "$DEST" -name '*.txt' | wc -l | tr -d ' ') dumps)"
