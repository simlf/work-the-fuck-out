#!/bin/sh
# Build the private Store beta package, build/muscu-beta-<version>.iq, and check it before it can be sent.
#   mise run beta <version>
# The package is built from the tracked watch/, so it carries no server value; the check proves it against the values
# of secrets/watch.env. A signing key decrypted for this run is deleted afterwards.
set -e
cd "$(dirname "$0")/.."
VERSION=$1
[ -n "$VERSION" ] || { echo "usage: tools/build-beta.sh <version>" >&2; exit 2; }
# tools/ciq.sh signs with WTFO_KEY when it is set, and every version of a beta needs the profile's own key.
[ -z "${WTFO_KEY:-}" ] || { echo "error: WTFO_KEY is set to $WTFO_KEY. Run: unset WTFO_KEY   (then run this again)" >&2; exit 1; }
# Before the slow build: without the values the package cannot be checked.
python3 tools/private_watch.py check
NAME=$(python3 tools/wtfo_profile.py get name)
SOURCE=$(python3 tools/wtfo_profile.py get signing_key.source)
if [ "$SOURCE" = sops ] && [ ! -f ".keys/$NAME.der" ]; then
  trap 'rm -f ".keys/$NAME.der" ".keys/$NAME.der.tmp"' EXIT
  trap 'exit 1' INT TERM HUP
fi
tools/make-key.sh
OUT=build/$(python3 tools/wtfo_profile.py get app_name | tr '[:upper:]' '[:lower:]')-beta-$VERSION.iq
rm -f "$OUT"
WTFO_BETA=$VERSION python3 tools/build_program.py
tools/ciq.sh watch/monkey.jungle "$OUT" -e -r -w
# The generated sources are the cable app's again for whatever is built next.
python3 tools/build_program.py
python3 tools/check_beta_package.py "$OUT" || { rm -f "$OUT"; exit 1; }
echo "$OUT"
