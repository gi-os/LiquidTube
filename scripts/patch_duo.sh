#!/usr/bin/env bash
# Usage: patch_duo.sh <in.ipa> <out.ipa>   (macOS + Xcode with vtool)
#
# Follows Apple's iPhone Duo guidance ("Prepare your app for iPhone Duo"): an app linked against the
# iOS 27.1 SDK gets the full-edge inner-display layout, while a 27.0-linked app only extends left of the
# status bar. If YouTube's binary is linked below 27.1, raise its Mach-O linked-SDK to 27.1 (keeping
# platform iOS and its deployment target); if it's already there, nothing in the binary changes. This opts
# the app into the 27.1 Duo layout at the system level, the right way per the guidelines, rather than
# forcing window frames at runtime. Same technique as LiquidTok's patch_duo.sh and LiquidBird's
# patch_glass.sh. It also prints what the base ships with, since the Duo layout work keys off it.
set -euo pipefail
IN="$(realpath "$1")"
mkdir -p "$(dirname "$2")"
OUT="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
TARGET=27.1

unzip -q "$IN" -d "$WORK"
APP="$(find "$WORK/Payload" -maxdepth 1 -name '*.app' | head -1)"
BIN="$APP/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Info.plist")"

BUILD="$(xcrun vtool -show-build "$BIN")"
MINOS="$(awk '$1 == "minos" { print $2; exit }' <<<"$BUILD")"
SDK="$(awk '$1 == "sdk" { print $2; exit }' <<<"$BUILD")"
[[ -n "$MINOS" && -n "$SDK" ]] || { echo "no LC_BUILD_VERSION in $BIN" >&2; exit 1; }

BUMPED=0
if [[ "$SDK" == "$TARGET" ]]; then
  echo "SDK already $TARGET: $BIN"
elif [[ "$(printf '%s\n%s\n' "$SDK" "$TARGET" | sort -V | head -1)" == "$SDK" ]]; then
  xcrun vtool -set-build-version ios "$MINOS" "$TARGET" -replace -output "$BIN.new" "$BIN"
  mv "$BIN.new" "$BIN"
  xcrun vtool -show-build "$BIN" | grep -q "sdk $TARGET" || { echo "SDK bump failed: $BIN" >&2; exit 1; }
  BUMPED=1
  echo "SDK $SDK -> $TARGET (minos $MINOS, Duo full-edge): $BIN"
else
  echo "SDK $SDK already > $TARGET, left as is: $BIN"
fi

# What this base ships with (the layout work reads these; none is changed here).
for key in DTXcode DTSDKName UIDesignRequiresCompatibility UIRequiresFullScreen UIApplicationSceneManifest:UIApplicationSupportsMultipleScenes; do
  echo "Info.plist $key = $(/usr/libexec/PlistBuddy -c "Print :$key" "$APP/Info.plist" 2>/dev/null || echo '(absent)')"
done

# Keep the metadata consistent with a raised linked SDK (harmless if a key is absent).
if (( BUMPED )); then
  /usr/libexec/PlistBuddy -c "Set :DTSDKName iphoneos$TARGET" "$APP/Info.plist" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Set :DTPlatformVersion $TARGET" "$APP/Info.plist" 2>/dev/null || true
fi

# Give each build a distinct, higher CFBundleVersion so iOS installs it over the one already on the
# device instead of treating it as the same version and skipping it. The run number goes in as a further
# component where there's room (Apple allows three), else it's folded into the last one. The short
# version stays, since YouTube's own code and its servers key off that.
BUILD_NUM="${GITHUB_RUN_NUMBER:-$(( $(date +%s) % 100000 ))}"
ORIG_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Info.plist")"
IFS=. read -r -a PARTS <<<"$ORIG_VERSION"
if (( ${#PARTS[@]} < 3 )); then
  NEW_VERSION="$ORIG_VERSION.$BUILD_NUM"
else
  LAST="${PARTS[2]//[^0-9]/}"
  NEW_VERSION="${PARTS[0]}.${PARTS[1]}.$(( 10#${LAST:-0} * 100000 + BUILD_NUM % 100000 ))"
fi
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $NEW_VERSION" "$APP/Info.plist"
echo "CFBundleVersion $ORIG_VERSION -> $NEW_VERSION"

rm -f "$OUT"
( cd "$WORK" && zip -qry "$OUT" Payload )
echo "wrote $OUT"
