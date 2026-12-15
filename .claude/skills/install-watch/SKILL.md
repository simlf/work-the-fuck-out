---
name: install-watch
description: Build the watch app and install it on a plugged-in Garmin watch over USB with `mise run watch:install`. Use when asked to put, push, load or update the app on the watch.
---

# Install the watch app over cable

Run `mise run watch:install`. It builds for the active profile (`WTFO_PROFILE`), checks that Garmin Express and Garmin Connect are closed and a watch answers over USB, pushes `build/muscu.prg` to `/GARMIN/Apps/muscu.prg` with `mtp-rs put --replace --verify`, reads the folder back and prints the next steps.

## Before running

1. Run `mise run profile` and say which profile and watch model will be built.
2. If `signing_key.source` is `sops` (the author's profile), the build decrypts the author's signing key. **Ask the person first**: it is their credential, and decrypting it needs their consent for this run. A profile that generates its key needs no such consent.
3. Ask the person to plug the watch in (data cable, unlocked) and to quit Garmin Express and Garmin Connect, including from the menu bar. The task checks both and stops with the cause if either is wrong; it never quits those apps itself.
4. The push replaces `muscu.prg` on the watch. The same app id and signing key keep saved weights and history; never generate a new key for a profile that has one already on a watch.

## After running

- The task deletes a signing key it decrypted. Confirm `.keys/<profile>.der` is gone if the profile uses `sops` and you did not have it before; delete it yourself if it is not.
- Tell the person the printed steps: unplug the cable, close and reopen the app if it was running.
- Report the size that was read back and the profile used. Without a watch connected, say so and stop; do not retry in a loop.

If `mtp-rs` is missing, run `mise install` (it needs cargo). `mise run doctor` lists what only a person can do.
