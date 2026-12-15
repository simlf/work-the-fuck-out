#!/bin/sh
# Reports what `mise run setup` cannot do for you. Exit status is 1 while a step is open.
GARMIN="$HOME/Library/Application Support/Garmin/ConnectIQ"
open=0
ok() { echo "  [x] $1"; }
todo() { echo "  [ ] $1"; open=1; }
echo "Only a person can do:"
cd "$(dirname "$0")/.."
NAME=$(python3 tools/wtfo_profile.py get name) || exit 1
for model in $(python3 tools/wtfo_profile.py get watch_models); do
  if [ -d "$GARMIN/Devices/$model" ] || ls "$GARMIN/Devices" 2>/dev/null | grep -q "$model"; then
    ok "Garmin device files for $model are downloaded"
  else
    todo "Garmin SDK Manager: sign in with your Garmin account and download the $model device files (https://developer.garmin.com/connect-iq/sdk/)"
  fi
done
if [ -f "$GARMIN/current-sdk.cfg" ] && [ -d "$(cat "$GARMIN/current-sdk.cfg")/bin/ConnectIQ.app" ]; then
  ok "Mac Connect IQ SDK (simulator) is installed"
else
  todo "Mac Connect IQ SDK: install it with the SDK Manager and select it as current (needed for mise run test:watch)"
fi
[ -f ".keys/$NAME.der" ] && ok "signing key of profile $NAME exists (back it up)" || todo "signing key of profile $NAME missing: run mise run key"
exit $open
