---
name: install-watch
description: Build the watch app and install it on a plugged-in Garmin watch over USB with `mise run watch:install`. Use when asked to put, push, load or update the app on the watch.
---

# Install the watch app over cable

Run `mise run watch:install`. It builds for the active profile (`WTFO_PROFILE`), checks that Garmin Express and Garmin Connect are closed and a watch answers over USB, copies the app's saved data off the watch, pushes `build/muscu.prg` to `/GARMIN/Apps/<app name in lowercase>.prg` (`muscu.prg` for the author profile, `wtfo.prg` for the starter) with `mtp-rs put --replace --verify`, reads the folder back, compares the saved data with the copy and prints the next steps.

## Before running

1. Run `mise run profile` and say which profile and watch model will be built.
2. If `signing_key.source` is `sops` (the author's profile), the build decrypts the author's signing key. **Ask the person first**: it is their credential, and decrypting it needs their consent for this run. A profile that generates its key needs no such consent.
3. Ask the person to plug the watch in (data cable, unlocked); that step is theirs. The task checks that Garmin Express and Garmin Connect are closed and a watch answers, and stops with the cause if not. It never quits those apps itself: if it names one running, ask the person's yes to quit it, quit it with `osascript -e 'quit app "Garmin Express"'` (likewise `"Garmin Connect"`), then run the task again.
4. The push replaces that file on the watch. The same app id and signing key keep saved weights and history; never generate a new key for a profile that has one already on a watch. The task refuses when the profile's key is a new one and the watch holds that app or anything it saved. Tell the person what it printed: they can copy the key that signed the app into `.keys/`. Only on their yes to losing the saved history and unsent sessions (and the weights, when no server holds a copy of the loads; see `docs/watch-sync.md`), run it with `WTFO_ACCEPT_NEW_KEY=1`; never delete files on the watch or `.keys/<profile>.der.new` to get past it.
5. If it stops because the saved data on the watch is missing or smaller than in the last copy, install nothing. Tell the person what it printed: the sizes and the folder of the copy. Only on their yes, run it with `WTFO_ACCEPT_SMALLER_STORE=1`. Never write a copy back to the watch; `docs/watch.md` ("Can a copy be put back?") says why.

## After running

- The task deletes a signing key it decrypted. Confirm `.keys/<profile>.der` is gone if the profile uses `sops` and you did not have it before; delete it yourself if it is not.
- Tell the person the printed steps: unplug the cable, close and reopen the app if it was running.
- The watch loads the app only once the cable is out. The next time the watch is plugged in, run `mise run watch:check` and report a loss at once.
- Say where the copy of the saved data is. It is the person's training data: never print, commit or move its files.
- Report the size that was read back and the profile used. Without a watch connected, say so and stop; do not retry in a loop.

If `mtp-rs` is missing, run `mise install`. `mise run doctor` lists what only a person can do.
