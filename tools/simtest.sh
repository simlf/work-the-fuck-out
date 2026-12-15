#!/bin/sh
# Run the unit-test build in the Mac Connect IQ simulator. Fails if any test fails.
cd "$(dirname "$0")/.."
DEVICE=$(python3 tools/wtfo_profile.py get watch_models | cut -d' ' -f1)
SDK="$(cat "$HOME/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg")"
pgrep -f ConnectIQ.app/Contents/MacOS/simulator >/dev/null || { open "$SDK/bin/ConnectIQ.app"; sleep 8; }
pkill -f MonkeyDoDeux 2>/dev/null
"$SDK/bin/monkeydo" build/muscu-test.prg "$DEVICE" -t | tee build/test.log
grep -q "PASSED" build/test.log && ! grep -q -E "FAILED|ERROR" build/test.log
