#!/bin/sh
# Build the active profile's watch app and push it to a connected Garmin watch over USB (MTP, with mtp-rs).
#   tools/install-watch.sh            (or: mise run watch:install)
#   tools/install-watch.sh --check    (or: mise run watch:check)  only compare the app's saved data with the last copy
# Order matters: the cheap checks (Garmin apps closed, watch connected, saved data still there, no new key replacing an app there) run before the
# Docker build, so a missing cable costs seconds. Only the push writes to the watch.
set -e
cd "$(dirname "$0")/.."
ONLY_CHECK=0; [ "${1:-}" = --check ] && ONLY_CHECK=1
# The build takes its server address and tokens from secrets/watch.env (git-ignored). Refuse first, before any watch
# or build step, when that file is missing or a value is empty: an app without them cannot sync.
[ "$ONLY_CHECK" = 1 ] || python3 tools/private_watch.py check || exit 1
NAME=$(python3 tools/wtfo_profile.py get name)
APP_NAME=$(python3 tools/wtfo_profile.py get app_name)
# The file name on the watch is the app name; keeping it stable makes the watch replace the old install.
STEM=$(printf '%s' "$APP_NAME" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9\n' '-')
PRG=$STEM.prg
REMOTE=/GARMIN/Apps/$PRG
LOCAL=build/muscu.prg
fail() { echo "error: $1" >&2; shift; for line in "$@"; do echo "  $line" >&2; done; exit 1; }

# tools/ciq.sh signs with WTFO_KEY when it is set, and the screenshot steps in docs/development.md export the throwaway test key.
[ "$ONLY_CHECK" = 1 ] || [ -z "${WTFO_KEY:-}" ] || fail "WTFO_KEY is set to $WTFO_KEY; an install signs with the profile's own key, .keys/$NAME.der." \
  "Run: unset WTFO_KEY   (then run this again)"

command -v mtp-rs >/dev/null 2>&1 || fail "mtp-rs is not installed." "Run: mise install   (mise.toml installs a prebuilt mtp-rs release)"

# Garmin Express and Garmin Connect hold the USB connection to the watch; MTP cannot open it while they run.
if running=$(pgrep -il "garmin express|garmin connect") && [ -n "$running" ]; then
  fail "Garmin Express or Garmin Connect is running; it holds the watch's USB connection." \
    "Quit it (also from the menu bar), then run this again." "$running"
fi

# `mtp-rs devices` exits 0 with no watch; listing the Apps folder fails without one and proves the path exists.
if ! listing=$(mtp-rs ls /GARMIN/Apps 2>&1); then
  fail "no watch answered on USB: $listing" \
    "Plug the watch in with its data cable (not a charge-only one) and unlock it, then run this again."
fi

# The watch loads a pushed app only once the cable is out, so data lost at that moment shows at the next connection: compare
# with the last copy before anything is replaced. After a loss the person decides; the variable below is their yes.
if [ "$ONLY_CHECK" = 1 ]; then
  exec python3 tools/watch_store.py check "$STEM"
elif [ "${WTFO_ACCEPT_SMALLER_STORE:-0}" != 1 ]; then
  rc=0; python3 tools/watch_store.py check "$STEM" || rc=$?
  [ "$rc" != 1 ] || fail "nothing was built or pushed." \
    "To install anyway and keep a copy of what is left: WTFO_ACCEPT_SMALLER_STORE=1 mise run watch:install"
  [ "$rc" = 0 ] || exit "$rc"
fi

# The signing key of a "sops" profile (the author's) is decrypted for the build and deleted afterwards. A key that was
# already there is the person's own copy and is left alone.
KEY=.keys/$NAME.der
had_key=0; [ -f "$KEY" ] && had_key=1
cleanup() {
  if [ "$had_key" = 0 ] && [ "$(python3 tools/wtfo_profile.py get signing_key.source)" = sops ]; then
    rm -f "$KEY" "$KEY.tmp"
    echo "deleted the decrypted signing key $KEY"
  fi
}
trap cleanup EXIT

# A key that has signed no install yet cannot match an app already on the watch: replacing that app would make the watch drop
# its saved weights and history. The key file alone proves nothing, since `mise run setup` generates it in a new checkout.
KEY_STATE=$(tools/make-key.sh --state)
if [ "$KEY_STATE" = new ] && [ "${WTFO_ACCEPT_NEW_KEY:-0}" != 1 ]; then
  held=$(python3 tools/watch_store.py traces "$STEM") || exit 1
  [ -z "$held" ] || fail "$APP_NAME is already on the watch, and no signing key of profile $NAME in this checkout was used to install it." \
    "On the watch: $(echo $held)" \
    "A new key would replace it with a different app and the watch would drop its saved weights and history." \
    "To keep them, copy the key that signed it (your backup, or $KEY of the checkout that installed it) to $KEY, then run this again." \
    "To replace the app and lose them: WTFO_ACCEPT_NEW_KEY=1 mise run watch:install"
fi

# The tracked watch keeps empty defaults; the private copy with the values is built under build/ (git-ignored).
mise run program
mise run key
JUNGLE=$(python3 tools/private_watch.py stage) || exit 1
tools/ciq.sh "$JUNGLE" "$LOCAL" -w
[ -s "$LOCAL" ] || fail "the build left no $LOCAL."
SIZE=$(wc -c < "$LOCAL" | tr -d ' ')

COPY=$(python3 tools/watch_store.py save "$STEM") || fail "the app's saved data could not be copied, so nothing was pushed."
if [ -n "$COPY" ]; then echo "Copied the app's saved data to $COPY"; else echo "The watch holds no saved data of $APP_NAME yet."; fi

# Before the push, not after: a push cut short can leave the app's file there, and the next run must not take it for another key's.
tools/make-key.sh --installed
echo "Pushing $LOCAL ($SIZE bytes) to $REMOTE ..."
mtp-rs put --replace --verify "$LOCAL" "$REMOTE"

echo "Apps folder on the watch:"
listing=$(mtp-rs ls /GARMIN/Apps)
echo "$listing"
echo "$listing" | grep -q "$PRG" || fail "$PRG is not in /GARMIN/Apps after the push."
if [ -n "$COPY" ]; then
  python3 tools/watch_store.py check "$STEM" "$COPY" || fail "$PRG was pushed, but its saved data did not pass the comparison above." \
    "The copy made just before the push is in $COPY"
fi

cat <<DONE

Installed $PRG ($SIZE bytes, read back and verified).
Next, on the watch side:
  1. Unplug the cable. The watch reloads the app by itself.
  2. If $APP_NAME was running, close it and open it again.
  3. Saved weights and history stay only if the watch already had this profile's app (same app id and signing key).
  4. The watch loads the app after the cable is out, so the comparison above cannot see data lost then. The next time the
     watch is plugged in, run: mise run watch:check   (the next install runs it by itself)
DONE
