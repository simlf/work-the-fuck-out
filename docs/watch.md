# The watch app


## Swapping an exercise (machine taken)

Every exercise lists `alternatives` in the program (same muscle group, other equipment, own `inc`/
`start`/`added`/`per_hand`; reps range, sets and RIR default to the original's). On the watch, BACK opens the
pause menu on a block intro, a set, or the rest before a new block: **Changer d'exercice** lists the alternatives (and the planned
exercise again) and swaps for the rest of the block. The rest before a block shows that block (its exercises with their
loads, and the first warm-up weight under the first exercise), and when it ends the watch goes straight to the block's
first set (its first warm-up set when it has one); swaps and **Passer le bloc** made during that rest act on the block it
previews. When a swap makes that list too long for the screen, the "+/- 15 s" hint is hidden so the list keeps its space; the countdown always stays. The first block after the warm-up still opens on its "Prepare le materiel" intro, and so does a block reached
with **Passer le bloc**, or with **Passer l'etape** on the last set of the block before it. A swapped set is logged under the key
`<planned key>~<slug>` (e.g. `A.squat~hack-squat-machine`), so the existing `k` field of `POST
/v1/workouts` carries the swap and the API is unchanged. The alternative has its own weight and
progression. The planned exercise's weight, last reps, last weight and hint are left untouched whenever any of
its sets went to an alternative; swapping back and finishing all its sets progresses it normally.

## Exercise drawings

A warm-up step and its timer show the exercise's drawing without any press, one pose a second, with the clock and
heart rate, the name, the reps or countdown, `/cote`, the round (`1/2`) and the key hint.

The set, warm-up set and rest screens do not change. There, BACK opens the pause menu and **Voir le mouvement**
shows a page with the name, the drawing, and the load and reps (`70 kg x6-10`, in the small font when too wide).
In a superset it asks which exercise. On a rest it shows the coming one, with the blue ring and `REPOS` and its
countdown; when the rest ends the watch vibrates and the page closes. BACK returns. The entry is there only when
an exercise has a drawing; an exercise without one looks as before. The table of drawings, their licence and how
to add one are in [art/README.md](../art/README.md).

## Pushing the weights up

Double progression raises a weight once every planned set is at the top of its range. Until then the watch pushes in
two smaller ways. None of this applies to holds or to bonus sessions.

**One more rep.** A working set below the top of its range shows `Vise 8` in green: the reps the same set did last
time, plus one. It shows only when last time's weight is today's. The program's reps in reserve still come first: stop
there even short of the target. The reps screen reads `vise 8 @ 30 kg/main`, and the count turns green once reached.

The count starts from what that set did last time at this weight, never from the target. When nothing is known there
(a new weight, a try, the first time, a set not done last time) it shows `?`, and START waits: UP gives the bottom of
the range, DOWN one rep less.

**A try of the next load.** After two complete sessions that did not beat the best rep total at that weight, the first
set offers one step more: the screen shows the heavier load, `Essaie, ou BAS : 30 kg` and `RIR 1`. The rest before the
superset, and the rest that leads to the set, announce it (`Essai 32 kg/main`).

| The first set | What the watch does |
|---|---|
| done at the bottom of the range or more | the other sets return to the working weight (`Retour a 30, vise 8`), and the next session works one step up |
| done below the range | the weight stays, its reps at that weight stay as before, and the count restarts |
| refused with DOWN | the session runs at the working weight; the try returns next session, and after two refusals in a row the count restarts |
| skipped | nothing: it is not a refusal |

UP on the offer is your own choice of weight, one step above the one shown, and ends the offer.

A try also needs: every set of the last session at that weight in the range, its total within one rep of the best, fewer
than two reps in reserve on the program (which leaves out calves and Face pull), a step of at most 10% (or the first
set already at the top; added load always counts as a small step), a loaded exercise, and no more than three weeks since
it was last done. A superset gets one try, on its first exercise that qualifies.

A session cut short of its sets, or one where the exercise was swapped, counts neither as progress nor against it.
Changing the weight restarts the count, and lowering it for pain removes the target and the try.

The counts are read from the newest 40 sessions in the watch's history, so after a reinstall no try comes before three
complete sessions. Refusals are kept on the watch only: the session record and the copy of the loads on the server keep
their fields. A server that has no copy yet, and derives one from the sessions, reads a first set one step above the
others as a try.

## Warm-up sets and last weights

A warm-up (ramp-up) set shows its load and reps, what that load is a share of, and the weight used last time:
`40 kg x6`, then `50% de 80 kg` (today's working weight, rounded down to the exercise's step), then
`Derniere fois 80 kg`. After double progression raised the weight, the two differ (`50% de 85 kg`, `Derniere fois
80 kg`). The last weight is the weight of the last set logged in the session the last reps come from; it is stored
when a session is saved, and the first start of a version that stores it reads it once from the sessions already
in the watch's history. While no weight is remembered for an exercise (never done, start 0 = calibrate), its warm-up
shows `50% de ta charge` and `Travail : poids ?` and takes the working weight with UP/DOWN (`+/- charge`); once one
is remembered, the warm-up only shows it (`START fait`) and the weight is changed on the working set.
An exercise with added load (`added` in loads.json, such as weighted pull-ups or dips) reads `Lest 0` at no added
load, on its warm-up and everywhere else; an exercise that is never weighted (`inc` 0) reads `poids du corps`.

## Rests, last sets and sets left

A rest shows `REPOS` and its countdown, then what comes next with what to do: `Squat 80 kg x6-8`, `x8-12` alone at
bodyweight, `0:30 tenue` for a hold, `/cote` for one side at a time, and `Squat 40 kg x6` for a warm-up set. While an
exercise's working weight is not set (start 0 = calibrate), the watch cannot work that load out, so the line reads
`poids ?` in yellow (`Squat x6-8, poids ?`) rather than a share of an unknown weight; once the weight is set on its
warm-up or working set, rests show it in kilograms.

The line above it counts the working sets left in the current superset or exercise, the next one included:

| Before | Superset | Single exercise |
|---|---|---|
| a set | `Superset, reste 5 series` | `Exercice, reste 3 series` |
| the exercise's last set (red) | `Superset, reste 2 series` | `Derniere serie` |
| the block's last set (red) | `Superset, derniere serie` | `Derniere serie` |
| a set of the session's last block (orange, red in its last round) | `Dernier superset, reste 4` | `Dernier exercice, reste 3` |
| the session's last set (red) | `Derniere serie de seance` | `Derniere serie de seance` |

Before a warm-up set it reads `Montee 2/3, reste 6`. The counts leave out warm-up sets.

The rest after a block's last set shows the next block, under `Superset fini` or `Exercice fini` in green: its gear
can be unloaded. Before the session's last block, `Dernier superset, reste 4` takes the place of the block's name.
When the next block has no warm-up, its first exercise's line carries the reps.

A working set's own title is `A2a Derniere serie` in red on an exercise's last set, `Derniere serie de seance` on the
session's last one, and otherwise its round in orange (`A2a Superset tour 2/3`).

On any rest, when the list is too long for the screen (a swap, or a long name with its load such as `Developpe
epaules halteres assis 32 kg/main x8-12`), the "+/- 15 s" hint is hidden so the list keeps its space; `Superset fini`
gives way after it if the list still does not fit. The countdown always stays. The hint also
gives way rather than shrink the countdown; where the list is still too long without it (before C3, the fullest block, and
before A3 once the lateral raise has a load), `Superset fini` stays and the countdown is drawn smaller.

## Starting a planned run

When today's agenda holds a run and its workout file reached the watch (see `docs/watch-sync.md`), START on the run
line opens Garmin's own Run with that workout. UP moves START between the strength session and the run line: the
run line is marked `> ... <` and the hint reads `START course`. It starts on the strength session when one is
planned today, and on the run when the day has only the run. Without a file the home screen is unchanged.

The run's note is shown first, over as many pages as it needs (START or DOWN for the next one), because the
workout file keeps only the start of it: in the simulator, the first 50 characters of a step's note, so the distance
cap survives but the closing sentence on when to stop for pain does not. What a real watch keeps has not been
checked. START on the last page hands over, and the watch asks to launch the workout. A run without a note is handed
over at once.

If the day's agenda changes while the note is open, its last page reads `Course modifiee` and hands nothing over:
BACK, then START again, shows the new note.

## Install on the watch

By cable, from the Mac (Docker/OrbStack running):

```sh
mise run watch:install
```

The app needs its server address and tokens. They come from `secrets/watch.env` (git-ignored, four lines: `WATCH_SERVER_URL`, `WATCH_TOKEN`, `WATCH_CF_ACCESS_ID`, `WATCH_CF_ACCESS_SECRET`) and go into a copy of `watch/` under `build/private-watch/`, into that copy's `source/PrivateDefaults.mc`; the tracked file keeps every value empty, so the public build never carries them. The app uses these built-in values whenever a saved setting is empty, so a watch whose settings were saved empty by an earlier install still syncs. `python3 tools/private_watch.py check` says which of the four is missing or empty, without printing a value. The install refuses before any other step when one is.

It quits early, before the slow build, when the values are missing, Garmin Express or Garmin Connect is running (they hold the USB connection), no watch answers, the app's saved data is missing or smaller than in the last copy (see [below](#the-copy-of-the-apps-saved-data)), `WTFO_KEY` names another signing key file, or a new signing key meets this app already on the watch (see [below](#a-new-signing-key)). Otherwise it builds the private copy for the profile's watch (`mise run program key`, which generates the signing key into `.keys/` on first run, or decrypts the author's, then `tools/ciq.sh` on the copy), copies the app's saved data off the watch, pushes `build/muscu.prg` to `/GARMIN/Apps/<watch_file>.prg` (`muscu.prg` for the author profile, `wtfo.prg` for the starter; `watch_file` in [profiles.md](profiles.md)) with `mtp-rs put --replace --verify`, lists the folder back, compares the saved data with the copy and prints the next steps: unplug the cable, and close and reopen the app if it was running. A signing key it decrypted for the run is deleted afterwards. `mtp-rs` comes from `mise install` (a prebuilt release, no Rust toolchain needed).

Why `mtp-rs`: OpenMTP 3.3.0 on the owner's Mac listed the watch but could not open its folders, and libmtp's `mtp-sendfile` was refused by the watch. `mtp-rs` worked (verified 2026-12-06). To do it by hand: quit the Garmin apps, run `python3 tools/watch_store.py save <watch_file>` to copy the saved data, then `mtp-rs put build/muscu.prg /GARMIN/Apps/<watch_file>.prg --replace --verify` (`muscu.prg` for the author profile, `wtfo.prg` for the starter) (mind the case of `/GARMIN/Apps`) and `mtp-rs ls /GARMIN/Apps`.

Saved weights and history survive an update as long as the build is signed with the same key
(`.keys/<profile>.der`, back it up and never regenerate it: a new key makes the watch treat it as another
app and drop them; with a server configured the loads then come back from its [copy](watch-sync.md), history and
unsent sessions do not). A saved weight always wins over the program's start load, so a new `start` in
the profile's `loads.json` only applies to exercises with no saved weight yet; to move a running exercise
to a new load, change it on the watch.

### A new signing key

A profile with `"source": "generate"` gets a new key in every new checkout, from `mise run setup` or the first build. That
key cannot be the one that signed the app already on the watch, so `watch:install` stops before the build when the watch
holds the app and the key was never used for an install. `.keys/<profile>.der.new` marks such a key until its first
install.

A Forerunner 965 stops showing the app's `.prg` file once it has loaded the app (listings of 11, 12 and 30 December 2026).
The install therefore also looks for the app's files in `/GARMIN/Apps/DATA` and `/GARMIN/Apps/SETTINGS`, and any one is
enough to stop. It cannot see an app that has saved nothing yet.

- To update the app, copy the key that signed it to `.keys/<profile>.der`: your backup, or the file of the checkout that installed it.
- To replace the app and lose its history and unsent sessions (without a server, its weights too): `WTFO_ACCEPT_NEW_KEY=1 mise run watch:install`. It still copies the saved data first.

Nobody has tried what a watch does with the saved data of an app replaced under another key; the install takes it as lost.
A key generated before this mark existed has none, and is taken for the right one.

### Handing the server access to a private beta

A profile that also builds a private Connect IQ Store beta names the beta's app id in `beta_app_id`
(`settings.json`). The cable-installed app then has **Passer a la beta** in its session menu (BAS): the watch asks to
open the beta and hands it the server URL and tokens on the watch itself, so the package sent to the Store holds
none. A build with no values of its own keeps them in its storage; a build with built-in values ignores them.
On a Forerunner 965 the hand-over worked, and a second version of the beta replaced the first within a day with no
cable, keeping the loads. That was seen once, and it is not known whether the phone's automatic update setting had to
be on.

### The beta package

```sh
mise run beta 1        # build/muscu-beta-1.iq, to upload through Garmin's web form
```

The beta is another app: the profile's `beta_app_id`, named `<app name> beta`, so it sits beside the cable-installed app
and never replaces it. A new `app_name` reaches the watch with the next version; the title of the listing on Garmin is
edited apart, on its page. It is built from the tracked `watch/`, with no server value, and signed with the profile's key
(every version of a beta needs the same one; a key decrypted for the build is deleted afterwards). Before the package is
kept, `tools/check_beta_package.py` unpacks it and searches every file for the four values of `secrets/watch.env`, which
must therefore be present; a package that holds one is deleted.

To put the beta on the watch the first time: it was not found in the phone's Connect IQ app, and the **Download**
button on the listing's own page installed it at the watch's next sync.

On the watch the beta differs in three ways: its home screen shows `beta <version>`, its menu has **Vider la beta**
(erases its own storage, then closes; an access handed over goes with it, one entered in Garmin Connect's settings
stays, and the confirmation says how many sessions not yet sent would be lost), and before it has any access it already shows
`Charges a recuperer`. Its storage starts empty: hand it the access with **Passer a la beta** in the cable-installed
app, or enter it in the beta's settings in Garmin Connect, and it takes the loads back from the server.

The beta and the cable-installed app keep their loads apart and send their copies to the same list, where the newest
wins. The beta marks its copies, and the server ignores a copy equal to the last one the same app sent: the loads an app
merely still holds do not replace the other's newer ones. A session done in an app with old loads does send a new copy,
which then wins with those old loads for every other exercise.

## The copy of the app's saved data

This copy is of the whole store. The working loads also have a copy on the server, when one is configured, which an
app that starts empty [takes back by itself](watch-sync.md); history and unsent sessions are only here.

The watch keeps the app's weights, history and sessions still to upload in `/GARMIN/Apps/DATA`, in three files named after
the app's own (`muscu.DAT`, `.IDX` and `.IMT` for the author profile). `mise run watch:install` copies them just before it
pushes the app, into a new dated folder under `~/.local/share/wtfo/watch-data/<watch_file>/`. Set `WTFO_WATCH_DATA` to use another
folder; one inside the checkout is refused, so the copies cannot be committed or deleted with it. No tool deletes old
copies. When the copy fails, nothing is pushed.

`.DAT` and `.IDX` are then compared with the copy, by size, and the command fails when one is missing or smaller:

- right after the push;
- at the next connection, because the watch loads a pushed app only once the cable is out. `mise run watch:check` does it at any time and writes nothing to the watch; the next `watch:install` does it before it builds, and stops there.

In the simulator these two files kept their size when the app deleted half of its entries, so a smaller one points to a
store that was started again. One started again and then used until it is larger than the copy is not noticed: run
`watch:check` the first time the watch is plugged in after an install. `.IMT` lists the entries in use, shrinks in
normal use, and is not compared.

After a stop, `WTFO_ACCEPT_SMALLER_STORE=1 mise run watch:install` installs anyway: it copies what is left, and later
checks compare with that new copy. The older copies stay.

### Can a copy be put back?

In the simulator, yes; on a watch, nobody has tried. With made-up sessions (30 December 2026, fr965, 9 sessions, 96
entries), the store was emptied, its files were put back while the simulator was closed, and the app read all 9 sessions
and their upload queue again. The files must come from a store that was closed: a copy of a newly created store, taken
from a simulator that was killed, was thrown away at the next start.

This does not prove it for a watch. The simulator writes the entries in clear, the watch encrypts them, and it is not
known whether it accepts files written over USB. Until that is tried on a watch with a throwaway app and made-up data,
use a copy to notice a loss, not to undo one, and do not write into `/GARMIN/Apps/DATA`.

