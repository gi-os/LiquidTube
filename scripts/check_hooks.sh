#!/usr/bin/env bash
# Usage: check_hooks.sh <YouTube.ipa>   (macOS or Linux; needs python3, unzip)
# Says how much of what LiquidTube hooks the IPA really has, by reading the ObjC metadata of its
# executable and frameworks (scripts/objc_dump.py): "found <class> in <binary>" or "MISSING <class>" for
# each hooked class, then "found <class> <+|-><selector>" or "MISSING ..." for each method YouTube itself
# must implement for the hook to do anything. Exits 1 if anything is missing. Keep HOOKED and METHODS in
# step with the %hook lines in the .x files.
# Class discovery without FLEX, names only: LTB_FIND_CLASSES=<regex> also lists the class names matching
# it, and LTB_FIND_SELECTORS=<regex> the classes implementing matching methods (scripts/objc_find.py).
# LTB_DUMP_CLASSES=<regex> prints the full method lists of the classes matching it (scripts/objc_dump.py).
set -euo pipefail
HOOKED="YTPivotBarView YTFloatingPivotBarView YTPivotBarItemView YTRightNavigationButtons YTTabButton YTHeaderContentComboView YTHeaderView YTWatchSingleItemView YTIElementRenderer YTAsyncCollectionView YTShortsStartupCoordinatorImpl
_ASCollectionViewCell
YTVersionUtils GCKBUtils GPCDeviceInfo OGLBundle GVROverlayView APMAEU
GULAppEnvironmentUtil SSOConfiguration SSOClientLogin SSOKeychainHelper SSOKeychainCore YTHotConfig"
# Names from older YouTube versions, still hooked if present; their absence isn't a problem.
OLDER="YTShortsStartupCoordinator YTReelShelfCell OGLPhenotypeFlagServiceImpl"
METHODS="YTPivotBarView -setRenderer:
YTPivotBarItemView -setSelected:
YTPivotBarItemView -selected
YTPivotBarItemView -pivotIdentifier
YTPivotBarItemView -doTap
YTPivotBarItemView -navigationButtonImageView
YTFloatingPivotBarView -setRenderer:
YTFloatingPivotBarView -layoutSubviews
YTFloatingPivotBarView -pointInside:withEvent:
YTHeaderContentComboView -enableSubheaderBarWithView:
YTHeaderContentComboView -disableSubheaderBar
YTIElementRenderer -elementData
YTShortsStartupCoordinatorImpl -evaluateResumeToShorts
YTVersionUtils +appName
YTVersionUtils +appID
GCKBUtils +appIdentifier
GPCDeviceInfo +bundleId
OGLBundle +shortAppName
GVROverlayView +appName
APMAEU +isFAS
GULAppEnvironmentUtil +isFromAppStore
SSOConfiguration -initWithClientID:supportedAccountServices:
SSOClientLogin +defaultSourceString
YTHotConfig -clientInfraClientConfigIosEnableFillingEncodedHacksInnertubeContext
SSOKeychainHelper +accessGroup
SSOKeychainHelper +sharedAccessGroup"
# SSOKeychainCore's +accessGroup/+sharedAccessGroup (sign-in before YouTube 18.13) are hooked too but gone
# from 21.46, where SSOKeychainHelper has them; a hook on a method that isn't there is never installed.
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
where_is() { awk -F'\t' -v c="$1" '$2 == c { print $1; exit }' "$WORK/names.txt"; }
for cls in $HOOKED; do
  where="$(where_is "$cls")"
  if [[ -n "$where" ]]; then echo "found   $cls in $where"; else echo "MISSING $cls"; missing=1; fi
done
for cls in $OLDER; do
  where="$(where_is "$cls")"
  if [[ -n "$where" ]]; then echo "found   $cls in $where (older name)"; else echo "absent  $cls (older name)"; fi
done

# The methods: one read per binary for all the selectors at once (objc_find.py, which prints
# "class <name> <selector>" for an instance method and "class <name> +<selector>" for a class method),
# then each pair is looked up in it. A method that only a category supplies shows as "category ...", and
# objc_find doesn't say which class the category is on, so that case is reported as unsure.
SELECTORS_RE="^($(awk '{print substr($2, 2)}' <<<"$METHODS" | sort -u | paste -sd'|' -))\$"
: > "$WORK/methods.txt"
for bin in "${BINS[@]}"; do
  [[ -f "$bin" ]] || continue
  python3 -I "$HERE/objc_find.py" "$bin" "$SELECTORS_RE" >> "$WORK/methods.txt" 2>"$WORK/find.err" || {
    # A binary with no ObjC classes (the DRM module) has nothing to read; anything else is worth a line.
    grep -q "__objc_classlist" "$WORK/find.err" ||
      echo "check_hooks: objc_find stopped early on $(basename "$bin"): $(tail -1 "$WORK/find.err")"
  }
done
while read -r cls sel; do
  [[ -n "$cls" ]] || continue
  name="${sel:1}"; shown="$name"; [[ "${sel:0:1}" == "+" ]] && shown="+$name"
  if awk -v c="$cls" -v m="$shown" '$1 == "class" && $2 == c && $3 == m { hit = 1; exit } END { exit !hit }' "$WORK/methods.txt"; then
    echo "found   $cls $sel"
  elif awk -v m="$name" '$1 == "category" && $3 == m { hit = 1; exit } END { exit !hit }' "$WORK/methods.txt"; then
    echo "unsure  $cls $sel (not in the class itself; some category implements a method of that name)"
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
if [[ -n "${LTB_DUMP_CLASSES:-}" ]]; then
  echo "methods of classes matching $LTB_DUMP_CLASSES:"
  for bin in "${BINS[@]}"; do
    [[ -f "$bin" ]] || continue
    python3 -I "$HERE/objc_dump.py" "$bin" "$LTB_DUMP_CLASSES" 2>/dev/null | head -1500 | sed 's/^/  /' || true
  done
fi
exit $missing
