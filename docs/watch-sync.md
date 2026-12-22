# Watch sync

The watch runs its built-in program on its own; when it can reach the server it also follows the server's plan.
Everything is best effort: any failure (no phone, no network, Access refused, bad answer) leaves the watch as it
was, with its weights and history intact.

- **On app start and on demand** (BAS, then `Synchro`; also whenever the settings change) it calls, one request
  at a time: `GET /v1/plan`; `GET /v1/plan/sessions/<id>` for every session only when the plan version differs
  from the installed one (all or none: a download that fails halfway keeps the previous program);
  `GET /v1/today?date=<watch local date>`; then `POST /v1/workouts` for every record the server has not
  confirmed. A plan only replaces sessions, names and rotation (`Program.mc`): working weights, last reps, last weights, hints,
  rotation pointer and history are never touched. Without a plan, or offline, the built-in program runs.
- **After a session is saved** the record is queued and uploaded at once (body = the history record, plus
  `plan_version` when a server plan was in force). Unsent records wait in the queue and go up at the next sync,
  oldest first. The server ignores a repeat (same session, same start), so a lost answer just means a resend.
  A record the server refuses for good (400/413/422) leaves the queue but stays in the watch's history;
  any other failure (offline, 401/403, 404, 429, 5xx) keeps it queued. Records saved before this version
  existed are all uploaded once, the first time sync is configured.
- **Home screen**: `Aujourd'hui` and the strength session planned for today (START begins it) when the
  agenda has one, else `Prochaine seance` as before; runs and other cardio planned today are listed below it,
  for example `Course Z2 45 min` / `FC 130-145  max 7 km` (heart-rate band and `max_distance_m` cap; cardio shows
  its name or modality). The last line says how the sync went (`synchro ok - plan 3`, `hors ligne`,
  `acces refuse`, `reponse invalide`) and how many records are waiting. The run "coach" data field is not part
  of this.
- **Settings** (Connect IQ app settings, `resources/settings/settings.xml`): `URL du serveur`, `Jeton de la
  montre` (the server's watch token), and the Cloudflare Access service token `Client Id` / `Client Secret`,
  sent as `CF-Access-Client-Id` / `CF-Access-Client-Secret` on every request when set. Empty URL or token =
  no sync. `Communications` is declared in the manifest. Garmin Connect (phone) only offers an app's
  settings for apps installed through the Connect IQ Store (a private/beta listing is enough): a plain sideloaded
  `.prg` has no settings screen, so the watch stays offline until the app is listed.
  Not verified on a real watch yet.
- **Limits**: a stored value is capped around 8 kB and a session is 7+ kB, so sessions are stored in chunks
  (`Program.mc`); the CLI end-to-end suite asserts the served sessions stay under 8000 bytes and within the chunk limits.
  A response too big for the watch (`reponse invalide`, code -402) keeps the built-in program.

Tests: the watch suite (`mise run test:watch`, `SyncTests.mc`) runs the whole flow against a scripted server
(plan install, offline, Access refused, half-downloaded plan, queue and retry, home items); the CLI end-to-end
suite replays the same requests against a real Worker (`test_9_the_watch_sync_sequence`) and checks the
Access headers with a stub server. To see it in the simulator against a real local Worker:

```sh
mise run lab-server   # Worker + local D1 on localhost:8787, plan pushed, today's agenda seeded (stays in the foreground)
mise run lab          # build/muscu-lab.prg: settings default to that server (throwaway e2e tokens), prints sync steps
```

then in the simulator turn **Use Device HTTPS Requirements** off (Settings menu; the lab server is plain http,
the simulator otherwise answers every request with -1001) and load `build/muscu-lab.prg`
(`monkeydo build/muscu-lab.prg fr965`). The lab build logs one `sync: ...` line per answer in the console, never a
header or token, and saves one short session 8 seconds after start to watch the upload arrive
(`wtfo workouts`). Real builds have no default URL or token and none of that code.
