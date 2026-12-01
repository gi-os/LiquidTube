#!/usr/bin/env bash
# Usage: decrypt_artifact.sh <dir>
# <dir> holds a downloaded LiquidTube-adhoc artifact: LiquidTube.ipa.enc and its one-time key, encrypted
# once for each Mac that may install it. Decrypts to <dir>/LiquidTube.ipa with whichever private key this
# Mac has, then removes the encrypted files:
#   the MacBook   ~/.config/liquidtube/artifact-key.pem   opens LiquidTube.key.laptop.enc
#   the Mac mini  ~/.config/liquidbird/artifact-key.pem   opens LiquidTube.key.enc (LiquidBird's key pair)
# The key only ever passes through the environment of the openssl that uses it.
set -euo pipefail
DIR="$1"; IPA="$DIR/LiquidTube.ipa"
if [[ ! -f "$IPA.enc" ]]; then
  [[ -f "$IPA" ]] && exit 0
  echo "decrypt_artifact: no LiquidTube.ipa.enc in $DIR" >&2; exit 1
fi
for pair in "$HOME/.config/liquidtube/artifact-key.pem|$DIR/LiquidTube.key.laptop.enc" \
            "$HOME/.config/liquidbird/artifact-key.pem|$DIR/LiquidTube.key.enc"; do
  PRIVATE="${pair%%|*}"; WRAPPED="${pair#*|}"
  [[ -f "$PRIVATE" && -f "$WRAPPED" ]] || continue
  LB_KEY="$(/usr/bin/openssl pkeyutl -decrypt -inkey "$PRIVATE" -pkeyopt rsa_padding_mode:oaep -in "$WRAPPED")" \
    /usr/bin/openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -pass env:LB_KEY -in "$IPA.enc" -out "$IPA"
  rm -f "$IPA.enc" "$DIR"/LiquidTube.key*.enc
  exit 0
done
echo "decrypt_artifact: this Mac has no key that opens this build (it was encrypted for the Mac mini" >&2
echo "and the MacBook; a build from before the MacBook's key was added opens only on the Mac mini)" >&2
exit 1
