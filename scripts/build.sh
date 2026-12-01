#!/usr/bin/env bash
# Usage: build.sh [--ipa YouTube.ipa] [--flex FLEXing.deb]
# Fetches the decrypted YouTube base IPA (unless --ipa gives one), checks it is still Apple's build with
# scripts/verify_ipa.py (it comes from a stranger's upload), builds the tweak and injects it with
# cyan. Output: out/LiquidTube.ipa (unsigned). macOS only.
set -euo pipefail
cd "$(dirname "$0")/.."
IPA=""; FLEX=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --ipa)  IPA="$2"; shift 2 ;;
    --flex) FLEX="$2"; shift 2 ;;
    *) echo "unknown arg $1"; exit 1 ;;
  esac
done

mkdir -p out
# The base decrypted App Store IPA: YouTube 21.46.3, the copy on archive.org. Overridable with
# BASE_IPA_URL (any decrypted com.google.ios.youtube); the tweak targets 21.46's class names. The pinned
# copy is also held to the SHA-1 archive.org lists for it, so a swapped file fails before verify runs.
PINNED_ID="com.google.ios.youtube-21.46.3-544007664-895254734-US_decrypt_1794796297"
PINNED_URL="https://archive.org/download/$PINNED_ID/$PINNED_ID.ipa"
PINNED_SHA1="3dba2f0e4d2276cc3cd2b32df09c859e99f24088"
: "${BASE_IPA_URL:=$PINNED_URL}"
if [[ -z "$IPA" ]]; then
  IPA="out/YouTube-base.ipa"
  echo "Fetching the base IPA..."
  curl -fL --retry 4 --retry-delay 5 -o "$IPA" "$BASE_IPA_URL"
  if [[ "$BASE_IPA_URL" == "$PINNED_URL" ]]; then
    GOT="$(shasum -a 1 "$IPA" | awk '{print $1}')"
    [[ "$GOT" == "$PINNED_SHA1" ]] || { echo "base IPA SHA-1 is $GOT, expected $PINNED_SHA1" >&2; exit 1; }
    echo "Base IPA matches the pinned SHA-1."
  fi
fi

# Trust gate: the base IPA must still be Apple's signed build (header, unencrypted pages and sealed
# resources), or we don't inject into it. Runs on the ORIGINAL, before any patching.
python3 -I scripts/verify_ipa.py "$IPA"

# Which of the classes the tweak hooks this base really has (names only, never fails the build), so a
# class YouTube renamed shows up here instead of as a switch that silently does nothing.
./scripts/check_hooks.sh "$IPA" || true

# Follow Apple's iPhone Duo guidance: raise the linked SDK to 27.1 if YouTube is still below it, so the
# system gives it the full-edge inner-display layout. Modifies the binary, so it runs after verify.
./scripts/patch_duo.sh "$IPA" out/YouTube-duo.ipa
IPA="out/YouTube-duo.ipa"

# A diagnostic build (LTB_DUMP_URL set, from the workflow's dump_url input) reports its layout to
# scripts/dump_receiver.sh on the Mac mini; any other build gets an empty header and no reporting.
if [[ -n "${LTB_DUMP_URL:-}" ]]; then printf '#define LTB_DUMP_URL "%s"\n' "$LTB_DUMP_URL" > DumpURL.h; else : > DumpURL.h; fi

rm -rf packages   # make clean keeps old debs, and every deb here gets injected
make clean package FINALPACKAGE=1

DEBS=(packages/*.deb)
[[ -n "$FLEX" ]] && DEBS+=("$FLEX")
# Inject the tweak(s) and fakesign; the workflow's sign job strips app extensions and re-signs ad-hoc.
cyan -i "$IPA" -o out/LiquidTube.ipa -f "${DEBS[@]}" -s --overwrite
echo "done: out/LiquidTube.ipa (unsigned, sign with the workflow / Sideloadly / Feather)"
