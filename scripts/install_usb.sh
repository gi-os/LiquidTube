#!/usr/bin/env bash
# Usage: install_usb.sh [run-id]   (on a Mac with Xcode and this Mac's artifact key; needs gh, python3)
# Installs the ad-hoc signed IPA from a build run (default: the latest successful one) straight onto the
# iPhone plugged into this Mac, with Xcode's devicectl: no tunnel and nothing served. The iPhone has to be
# unlocked and to trust this Mac, and only devices in the ad-hoc profile accept the build. With more than
# one iPhone or iPad connected, say which: DEVICE=<name or udid> install_usb.sh. If devicectl says the
# device needs Developer Mode: Settings > Privacy & Security > Developer Mode, then run this again.
set -euo pipefail
RUN="${1:-}"
REPO=gi-os/LiquidTube
HERE="$(cd "$(dirname "$0")" && pwd)"
DIR="$(mktemp -d)"; trap 'rm -rf "$DIR"' EXIT

# The device first, so nothing is downloaded if there's nowhere to put it.
DEVICE="${DEVICE:-}"
if [[ -z "$DEVICE" ]]; then
  xcrun devicectl list devices --json-output "$DIR/devices.json" >/dev/null 2>&1 || true
  DEVICE="$(python3 -I - "$DIR/devices.json" <<'PY'
import json, sys
try:
    devices = json.load(open(sys.argv[1])).get("result", {}).get("devices", [])
except (OSError, ValueError):
    devices = []
found = []
for d in devices:
    hw = (d.get("properties") or {}).get("hardware") or d.get("hardwareProperties") or {}
    conn = (d.get("properties") or {}).get("connection") or d.get("connectionProperties") or {}
    if hw.get("reality") != "physical" or hw.get("platform") != "iOS":
        continue
    name = ((d.get("properties") or {}).get("state") or {}).get("name") or (d.get("deviceProperties") or {}).get("name") or "?"
    found.append((d.get("identifier", ""), name, hw.get("marketingName", "?"), conn.get("pairingState", "?")))
paired = [f for f in found if f[3] == "paired"]
if len(paired) == 1:
    print(paired[0][0])
elif not found:
    sys.exit("No iPhone or iPad found. Plug it in, unlock it and tap Trust, then run this again.")
elif not paired:
    sys.exit("Found " + ", ".join(f"{n} ({m})" for _, n, m, _ in found) + ", but it isn't paired: unlock it and tap Trust.")
else:
    sys.exit("More than one device is connected: " + ", ".join(f"{n} ({m})" for _, n, m, _ in paired) +
             ". Run again with DEVICE=<name>.")
PY
)"
fi

if [[ -z "$RUN" ]]; then
  RUN="$(gh run list -R "$REPO" --workflow build.yml --status success --limit 1 --json databaseId -q '.[0].databaseId')"
fi
[[ -n "$RUN" ]] || { echo "no successful build run found in $REPO" >&2; exit 1; }
echo "Downloading the signed build from run $RUN..."
gh run download "$RUN" -R "$REPO" -n LiquidTube-adhoc -D "$DIR/artifact"
"$HERE/decrypt_artifact.sh" "$DIR/artifact"

# devicectl takes an app bundle, not an IPA. ditto keeps the bundle exactly as signed.
ditto -x -k "$DIR/artifact/LiquidTube.ipa" "$DIR/unpacked"
APP="$(find "$DIR/unpacked/Payload" -maxdepth 1 -name '*.app' | head -1)"
[[ -d "$APP" ]] || { echo "no app bundle in the IPA" >&2; exit 1; }
VERSION="$(plutil -extract CFBundleShortVersionString raw -o - "$APP/Info.plist") ($(plutil -extract CFBundleVersion raw -o - "$APP/Info.plist"))"
echo "Installing LiquidTube $VERSION..."
xcrun devicectl device install app --device "$DEVICE" "$APP"
echo "Installed LiquidTube $VERSION from run $RUN."
