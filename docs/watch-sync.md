# Watch sync

The watch runs its built-in program on its own; when it can reach the server it also follows the server's plan.
Everything is best effort: any failure (no phone, no network, Access refused, bad answer) leaves the watch as it
was, with its weights and history intact.

- **On app start and on demand** (BAS, then `Synchro`; also whenever the settings change) it calls, one request
  at a time: `GET /v1/plan`; `GET /v1/plan/sessions/<id>` for every session only when the plan version differs
  from the installed one (all or none: a download that fails halfway keeps the previous program);
  `POST /v1/workouts` for every record the server has not confirmed; `GET /v1/today?date=<watch local date>`, after
  the uploads because the server works out the rotation's next session from those it has received, and also when an
  upload failed; when that day holds a run, `GET /v1/today/run.fit?date=...` (below). A plan only replaces sessions, names and
  rotation (`Program.mc`): working weights, last reps, last weights, hints,
  rotation pointer and history are never touched. Without a plan, or offline, the built-in program runs.
- **After a session is saved** the record is queued and uploaded at once (body = the history record, plus
  `plan_version` when a server plan was in force). Unsent records wait in the queue and go up at the next sync,
  oldest first, then the copy of the loads follows. The server ignores a repeat (same session, same start), so a lost answer just means a resend.
  A record the server refuses for good (400/413/422) leaves the queue but stays in the watch's history;
  any other failure (offline, 401/403, 404, 429, 5xx) keeps it queued. Records saved before this version
  existed are all uploaded once, the first time sync is configured.
- **Copy of the loads** (`Loads.mc`): after each sync and each saved session the watch sends its working weights,
  last reps, last weights, hints and rotation pointer (`POST /v1/loads`), reads that copy back page by page
  (`GET /v1/loads?id=...&offset=...`) and compares every value: the home screen shows `Charges 57/57 ok`, or
  `Charges 56/57 differentes` in red. The server keeps every copy that differs from the last one the same app
  sent. History and the upload queue are not part of it.
- **An app that starts empty** (new install, or a wiped store) reads `GET /v1/loads` before anything else, takes
  the copy back and only then sends one of its own. Before the watch has ever sent a copy, the server derives one
  from the sessions it received, by the watch's progression rule: it holds what those sessions say, so a load
  set without a saved session is not in it. Until the loads are back the home screen shows `Charges a recuperer`
  and asks again every 20 seconds. Starting a session then asks first (`Attendre` / `Demarrer`, on the program's
  start loads); that session is uploaded with `loads_pending`, never replaces the copy and is left out of the
  derived one. It does count in the rotation. Without a server configured there is nothing to wait for and no
  warning, except in the [Store beta](watch.md#the-beta-package), which waits to be handed one.
- **Home screen**: `Aujourd'hui` and the strength session planned for today (START begins it) when the
  agenda has one, else `Prochaine seance` as before; runs and other cardio planned today are listed below it,
  for example `Course Z2 45 min` / `FC 130-145  max 7 km` (heart-rate band and `max_distance_m` cap; cardio shows
  its name or modality). With the run's workout file on the watch the run line can be started (below). The last
  line says how the sync went (`synchro ok - plan 3`, `hors ligne`,
  `acces refuse`, `reponse invalide`) and how many records are waiting. The run "coach" data field is not part
  of this. When the column
  does not fit, the sync line goes first (the BAS menu shows it too), then the heading.
- **Today's run file**: the watch downloads the day's first run as a Garmin workout file
  (`RunFile.mc`, with the same headers as every request) and keeps it among its own workouts, where it also shows
  in the watch's workout list. No answer to this request counts against the sync. A 404 or an empty list (Garmin's
  forum reports a missing file arriving as 200 with an empty list) drops the kept file and leaves the run line as
  it is without one. Any other failure (no connection, a server error) keeps the file, which the run line offers
  only while the day's `updated_at` from `GET /v1/today` is the one it was downloaded under: after the day's agenda
  changes, the earlier workout is never started, and a note opened before the change hands nothing over.
  A workout is recognised by its id among the app's own workouts, never by name (the watch cuts names).
- **Old run files**: each sync first removes the workouts the app downloaded for past days, except the last one
  handed to Run (removed after the next hand-over). Only workouts the app can list as its own are touched. In the
  simulator the app still lists them after an update; after deleting and reinstalling it lists none, so those
  stay on the watch until removed by hand. Neither has been checked on a real watch.
- **Settings** (Connect IQ app settings, `resources/settings/settings.xml`): `URL du serveur`, `Jeton de la
  montre` (the server's watch token), and the Cloudflare Access service token `Client Id` / `Client Secret`,
  sent as `CF-Access-Client-Id` / `CF-Access-Client-Secret` on every request when set. Empty URL or token =
  no sync. `Communications` and `PersistedContent` are declared in the manifest. Garmin Connect (phone) only offers
  an app's
  settings for apps installed through the Connect IQ Store (a private/beta listing is enough): a plain sideloaded
  `.prg` has no settings screen, so the watch stays offline until the app is listed.
  Not verified on a real watch yet.
- **Limits**: a stored value is capped around 8 kB and a session is 7+ kB, so sessions are stored in chunks
  (`Program.mc`); the CLI end-to-end suite asserts the served sessions stay under 8000 bytes and within the chunk limits.
  A response too big for the watch (`reponse invalide`, code -402) keeps the built-in program.

Tests: the watch suite (`mise run test:watch`, `SyncTests.mc`, `LoadsTests.mc` and `RunTests.mc`) runs the whole flow against a
scripted server (plan install, offline, Access refused, half-downloaded plan, queue and retry, home items, the run
file and its hand-over); the CLI end-to-end
suite replays the same requests against a real Worker (`test_9_the_watch_sync_sequence`) and checks the
Access headers with a stub server. To see it in the simulator against a real local Worker:

```sh
mise run lab-server   # Worker + local D1 on localhost:8787, plan pushed, today's agenda seeded (stays in the foreground)
mise run lab          # build/muscu-lab.prg: settings default to that server (throwaway e2e tokens), prints sync steps
```

then in the simulator turn **Use Device HTTPS Requirements** off (Settings menu; the lab server is plain http,
the simulator otherwise answers every request with -1001) and load `build/muscu-lab.prg`
(`monkeydo build/muscu-lab.prg fr965`). The lab build logs one `sync: ...` line per answer in the console, never a
header or token, and saves one short session 8 seconds after start, unless the store already holds one for that
exercise, to watch the upload arrive (`wtfo workouts`). Real builds have no default URL or token and none of that code.
