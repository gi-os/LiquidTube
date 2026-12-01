#!/usr/bin/env bash
# Usage: check_hooks.sh <YouTube.ipa>   (macOS or Linux; needs python3, unzip)
# Says how much of what LiquidTube hooks the IPA really has, by reading the ObjC metadata of its
# executable and frameworks (scripts/objc_dump.py): "found <class> in <binary>" or "MISSING <class>" for
# each hooked class, then "found <class> <+|-><selector>" or "MISSING ..." for each method YouTube itself
# must implement for the hook to do anything. Exits 1 if anything is missing. Keep HOOKED and METHODS in
# step with the %hook lines in the .x files.
# Class discovery without FLEX, names only: LTB_FIND_CLASSES=<regex> also lists the class names matching
# it, and LTB_FIND_SELECTORS=<regex> the classes implementing matching methods (scripts/objc_find.py).
set -euo pipefail
HOOKED="YTPivotBarView YTIElementRenderer YTAsyncCollectionView YTShortsStartupCoordinator
_ASCollectionViewCell YTReelShelfCell
YTVersionUtils GCKBUtils GPCDeviceInfo OGLBundle GVROverlayView OGLPhenotypeFlagServiceImpl APMAEU
GULAppEnvironmentUtil SSOConfiguration SSOKeychainHelper SSOKeychainCore"
METHODS="YTPivotBarView -setRenderer:
YTIElementRenderer -elementData
YTShortsStartupCoordinator -evaluateResumeToShorts
YTVersionUtils +appName
YTVersionUtils +appID
GCKBUtils +appIdentifier
GPCDeviceInfo +bundleId
OGLBundle +shortAppName
GVROverlayView +appName
APMAEU +isFAS
GULAppEnvironmentUtil +isFromAppStore
SSOConfiguration -initWithClientID:supportedAccountServices:
SSOKeychainHelper +accessGroup
SSOKeychainHelper +sharedAccessGroup
SSOKeychainCore +accessGroup
SSOKeychainCore +sharedAccessGroup"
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

# The methods: one metadata read per binary for all the classes at once, then each pair looked up in it.
CLASSES_RE="^($(awk '{print $1}' <<<"$METHODS" | sort -u | paste -sd'|' -))\$"
: > "$WORK/methods.txt"
for bin in "${BINS[@]}"; do
  [[ -f "$bin" ]] || continue
  python3 -I "$HERE/objc_dump.py" "$bin" "$CLASSES_RE" 2>/dev/null >> "$WORK/methods.txt" || true
done
while read -r cls sel; do
  [[ -n "$cls" ]] || continue
  # objc_dump prints "== class X" / "== category C on X", then "  + name  types" / "  - name  types".
  if awk -v c="$cls" -v sign="${sel:0:1}" -v name="${sel:1}" '
       /^== / { cur = $NF; next }
       cur == c && $1 == sign && $2 == name { hit = 1; exit }
       END { exit !hit }' "$WORK/methods.txt"; then
    echo "found   $cls $sel"
  else
    echo "MISSING $cls $sel"; missing=1
  fi
done <<<"$METHODS"

if [[ -n "${LTB_FIND_CLASSES:-}" ]]; then
  echo "classes matching $LTB_FIND_CLASSES:"
  awk -F'\t' '{print $2}' "$WORK/names.txt" | grep -E -- "$LTB_FIND_CLASSES" | sort -u | head -300 | sed 's/^/  /' || true
fi
if [[ -n "${LTB_FIND_SELECTORS:-}" ]]; then
  echo "methods matching $LTB_FIND_SELECTORS:"
  for bin in "${BINS[@]}"; do
    [[ -f "$bin" ]] || continue
    python3 -I "$HERE/objc_find.py" "$bin" "$LTB_FIND_SELECTORS" 2>/dev/null | head -300 | sed 's/^/  /' || true
  done
fi
exit $missing
