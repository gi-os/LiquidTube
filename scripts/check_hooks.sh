#!/usr/bin/env bash
# Usage: check_hooks.sh <YouTube.ipa>   (macOS or Linux; needs python3, unzip)
# Lists which of the classes LiquidTube hooks exist in the IPA's executable and frameworks, by reading
# their ObjC class names (scripts/objc_dump.py --names). Prints "found <class> in <binary>" or
# "MISSING <class>"; exits 1 if any is missing. Keep HOOKED in step with the %hook lines in the .x files.
set -euo pipefail
HOOKED="YTPivotBarView YTIElementRenderer YTAsyncCollectionView YTShortsStartupCoordinator
_ASCollectionViewCell YTReelShelfCell
YTVersionUtils GCKBUtils GPCDeviceInfo OGLBundle GVROverlayView OGLPhenotypeFlagServiceImpl APMAEU
GULAppEnvironmentUtil SSOConfiguration SSOKeychainHelper SSOKeychainCore"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
unzip -q "$1" 'Payload/*.app/Info.plist' 'Payload/*.app/Frameworks/*' -d "$WORK" 2>/dev/null || true
APP="$(find "$WORK/Payload" -maxdepth 1 -name '*.app' | head -1)"
EXE="$(python3 -I -c 'import plistlib,sys; print(plistlib.load(open(sys.argv[1],"rb"))["CFBundleExecutable"])' "$APP/Info.plist")"
unzip -q -o "$1" "Payload/$(basename "$APP")/$EXE" -d "$WORK"

: > "$WORK/names.txt"
BINS=("$APP/$EXE")
while IFS= read -r fw; do
  BINS+=("$fw/$(basename "$fw" .framework)")
done < <(find "$APP/Frameworks" -maxdepth 1 -name '*.framework' 2>/dev/null)
for bin in "${BINS[@]}"; do
  [[ -f "$bin" ]] || continue
  # A binary the reader can't parse (fat, Swift-only, no ObjC) is skipped.
  python3 -I "$HERE/objc_dump.py" "$bin" --names 2>/dev/null | sed "s|^|$(basename "$bin")\t|" >> "$WORK/names.txt" || true
done
echo "check_hooks: $(wc -l < "$WORK/names.txt" | tr -d ' ') class names read from ${#BINS[@]} binaries"

missing=0
for cls in $HOOKED; do
  where="$(awk -F'\t' -v c="$cls" '{ n=$2; sub(/^[ \t]+/, "", n); sub(/[ \t].*$/, "", n); if (n == c) { print $1; exit } }' "$WORK/names.txt")"
  if [[ -n "$where" ]]; then echo "found   $cls in $where"; else echo "MISSING $cls"; missing=1; fi
done
exit $missing
