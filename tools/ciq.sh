#!/bin/sh
# Compile one Connect IQ project in Docker for the active profile's first watch model, signed with its key.
#   tools/ciq.sh watch/monkey.jungle build/muscu.prg [monkeyc flags...]
# WTFO_KEY names another signing key file (the unit-test build uses the throwaway one).
set -e
cd "$(dirname "$0")/.."
JUNGLE=$1 OUT=$2
shift 2
DEVICE=$(python3 tools/wtfo_profile.py get watch_models | cut -d' ' -f1)
KEY=${WTFO_KEY:-.keys/$(python3 tools/wtfo_profile.py get name).der}
mkdir -p build
exec docker compose run --rm ciq monkeyc -f "$JUNGLE" -d "$DEVICE" -o "$OUT" -y "$KEY" "$@"
