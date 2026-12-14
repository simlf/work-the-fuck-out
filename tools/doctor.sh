#!/bin/sh
# Reports what `mise run setup` cannot do for you. Exit status is 1 while a step is open.
GARMIN="$HOME/Library/Application Support/Garmin/ConnectIQ"
open=0
ok() { echo "  [x] $1"; }
todo() { echo "  [ ] $1"; open=1; }
echo "Only a person can do:"
if [ -d "$GARMIN/Devices/fr965" ] || ls "$GARMIN/Devices" 2>/dev/null | grep -q fr965; then
  ok "Garmin device files for fr965 are downloaded"
else
  todo "Garmin SDK Manager: sign in with your Garmin account and download the fr965 device files (https://developer.garmin.com/connect-iq/sdk/)"
fi
if [ -f "$GARMIN/current-sdk.cfg" ] && [ -d "$(cat "$GARMIN/current-sdk.cfg")/bin/ConnectIQ.app" ]; then
  ok "Mac Connect IQ SDK (simulator) is installed"
else
  todo "Mac Connect IQ SDK: install it with the SDK Manager and select it as current (needed for mise run test:watch)"
fi
[ -f .keys/developer_key.der ] && ok "signing key exists (back it up)" || todo "signing key missing: run mise run setup"
exit $open
