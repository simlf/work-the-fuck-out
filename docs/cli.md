# The wtfo CLI

```sh
cli/wtfo context --days 28     # plan, next session, recent workouts, runs (with load, heart-rate zones, effort), progress, health
cli/wtfo plan push --note "…"  # compile the active profile's program and upload it as a new plan version
cli/wtfo workouts --since 2026-11-01
cli/wtfo health set 2026-11-27 metrics.json
```

Run plans (agenda). Dates are local calendar dates (YYYY-MM-DD); the server's "today" is in the Worker's time zone (the profile's `timezone`, default Europe/Paris).

```sh
cli/wtfo run add 2026-12-03 z2 --duration-min 45 --max-distance-m 7000 --hr 130-145 --pace 6:10-5:50 --note "calm"
cli/wtfo run add 2026-12-08 easy --duration-min 35 --max-distance-m 7000 --required   # a foundation run
cli/wtfo agenda push agenda.json      # or pipe JSON on stdin; replaces the listed days
cli/wtfo agenda push profiles/author/agendas/agenda_2026-12-07.json   # the endurance plan, see docs/agenda-and-limits.md
cli/wtfo agenda show --from 2026-12-01 --to 2026-12-14 [--json]
cli/wtfo agenda today [--date 2026-12-03] [--json]   # one day as the watch sees it
cli/wtfo agenda history [--from D] [--to D] [--json]   # versions of days that a push replaced
cli/wtfo limits show                  # the safety limits the server enforces
cli/wtfo limits set run-max-distance --meters 7000 --until 2027-01-15   # owner only, see docs/agenda-and-limits.md
```

- `run add DATE TYPE` (`z2 easy tempo interval long recovery free`) needs `--duration-min` or
  `--distance-m`. It reads that day, adds the run and sends the day back, so the day's other items
  (strength, anything else) are kept. It picks a free id (`DATE-TYPE-N`) unless `--id` is given.
  `--dry-run` prints the day it would send. A run is a bonus (optional) unless `--required`: only the
  foundation of the week is required, see docs/agenda-and-limits.md. `--max-distance-m N` sets the ceiling of a
  run planned by duration, which the run limit asks for.
- `--pace M:SS-M:SS` is per km and stored as seconds (`6:10` = 370); `--hr LOW-HIGH` in bpm. Either
  order is accepted and sorted. Nonsense (`6:75`, `fast`, one end only, out of range) exits 1 with a message.
- `agenda push` takes `{"days": [{"date": "...", "items": [...]}]}` and passes every item through
  to the server, which validates it (any kind the server accepts, e.g. interval `steps`).
- Agent-friendly: no prompts, exit code 0/1, errors on stderr, the token is never printed.
  `agenda show` and `agenda today` print text; add `--json` for the raw response.

Done runs and cardio, `climb` included, are recorded and removed through the API (`POST` and `DELETE /v1/runs`, see
[run-history.md](run-history.md)); the CLI has no command for them.

Config: `WTFO_URL` and `WTFO_TOKEN`, or an optional SOPS-encrypted `secrets/wtfo.enc.yaml` (keys `url`, `agent_token`) that you create yourself.
The agent token can do everything; the watch token only reads the plan and today's agenda, uploads what was done and keeps the copy of its loads.
Whitespace around a value, such as the line break a pasted token ends in, is dropped. A control or non-ASCII character
inside one is an error that names the setting, never its value.

The deployed API sits behind Cloudflare Access (service tokens). When `WTFO_CF_ACCESS_CLIENT_ID` and
`WTFO_CF_ACCESS_CLIENT_SECRET` are set, or `cf_access_client_id` and `cf_access_client_secret` are in
`secrets/wtfo.enc.yaml`, the CLI sends them as `CF-Access-Client-Id` / `CF-Access-Client-Secret` on every
request (environment first, then the file). They are optional (not needed against a local Worker); giving only
one of the two is an error, and neither is ever printed. A 401/403 that does not come from the API itself
(the Access page, not JSON) is reported as "blocked before the API", and so is any redirect: without a service
token, Access answers 302 to its login page. The CLI never follows a redirect, so its tokens only go to
`WTFO_URL`; give the final address there, `https://` included. `WTFO_SECRETS_FILE` points the CLI at another
secrets file (tests use it).

