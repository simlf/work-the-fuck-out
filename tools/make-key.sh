#!/bin/sh
# Make sure the watch signing key of the active profile exists: .keys/<profile>.der (git-ignored).
#   signing_key.source = "generate": created once with openssl (Garmin's documented recipe).
#   signing_key.source = "sops":     decrypted from signing_key.sops_file (WTFO_KEY_SOPS_FILE overrides it) with sops.
#                                    A missing file is an error: this profile's app id is already on a watch, and a
#                                    key generated here would make the watch treat the build as another app.
# `make-key.sh --state` prints `new` when the profile's key is still to be generated, or was generated and has signed no
# install yet, and `kept` otherwise. `make-key.sh --installed` ends the `new` state; tools/install-watch.sh calls both.
# `make-key.sh --test` makes the throwaway key .keys/test.der for unit-test builds, whatever the profile.
# Back the key up and never regenerate it: a different key = a different app for the watch (data lost).
set -e
cd "$(dirname "$0")/.."
generate() {
  mkdir -p .keys
  openssl genrsa -out "$1.pem" 4096 2>/dev/null
  openssl pkcs8 -topk8 -inform PEM -outform DER -in "$1.pem" -out "$1" -nocrypt
  rm "$1.pem"
}
if [ "$1" = "--test" ]; then
  [ -f .keys/test.der ] || generate .keys/test.der
  echo "signing key: .keys/test.der (throwaway, for unit-test builds)"
  exit 0
fi
NAME=$(python3 tools/wtfo_profile.py get name)
KEY=.keys/$NAME.der
SOURCE=$(python3 tools/wtfo_profile.py get signing_key.source)
# Holds the fingerprint of the generated key, not just a flag: a backup copied over that key must not pass for the new one.
NEW=$KEY.new
fingerprint() { openssl dgst -sha256 -r < "$1" | cut -d' ' -f1; }
case $1 in
  --state)
    if [ "$SOURCE" != generate ]; then echo kept
    elif [ ! -f "$KEY" ]; then echo new
    elif [ -f "$NEW" ] && [ "$(cat "$NEW")" = "$(fingerprint "$KEY")" ]; then echo new
    else echo kept; fi
    exit 0 ;;
  --installed) rm -f "$NEW"; exit 0 ;;
esac
if [ -f "$KEY" ]; then echo "signing key: present ($KEY)"; exit 0; fi
case $SOURCE in
  generate)
    # The key takes its name last, so that an interrupted run never leaves one that passes for an installed key.
    generate "$KEY.tmp"
    fingerprint "$KEY.tmp" > "$NEW"
    mv "$KEY.tmp" "$KEY"
    echo "signing key: created $KEY. Back it up." ;;
  sops)
    SRC=${WTFO_KEY_SOPS_FILE:-$(python3 tools/wtfo_profile.py get signing_key.sops_file)}
    case $SRC in /*) ;; *) SRC=$PWD/$SRC ;; esac
    if [ ! -f "$SRC" ]; then
      echo "error: profile '$NAME' signs with a SOPS-encrypted key, and $SRC does not exist." >&2
      echo "       Check out the private repo next to this one, or set WTFO_KEY_SOPS_FILE. A new key is never generated: it would be another app on the watch." >&2
      exit 1
    fi
    mkdir -p .keys
    sops --decrypt --input-type binary --output-type binary "$SRC" > "$KEY.tmp" || { rm -f "$KEY.tmp"; echo "error: sops could not decrypt $SRC" >&2; exit 1; }
    mv "$KEY.tmp" "$KEY"
    echo "signing key: decrypted to $KEY" ;;
esac
