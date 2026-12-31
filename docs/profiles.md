# Profiles

Everything personal lives in a profile, a folder under `profiles/`. Tools, the CLI, the lab and the watch build read the one named by `WTFO_PROFILE`, which `mise.toml` defaults to `starter`. To change it, put this in `mise.local.toml` (git-ignored):

```toml
[env]
WTFO_PROFILE = "mine"
```

- `mise run profile:new mine` copies the starter to `profiles/mine` with a fresh app id; edit its `program.json`, `loads.json`, `week_template.json` and `settings.json`. `mise run profile` shows the active one.
- `mise run sheet` renders the active profile's program (sessions, supersets, reps, RIR, rests, alternatives, loads) into `build/sheet.html`, a page that opens in a browser and prints. With `WTFO_URL` set it shows current loads from `wtfo context`. [workout-sheet.md](workout-sheet.md) tells an agent when to regenerate it.
- `settings.json`: `app_id` (32 hex characters, the watch tells apps apart by it), `beta_app_id` (optional: the app id of a private Store beta the watch can hand its server access to, see [watch.md](watch.md)), `app_name` (the name the watch shows), `activity_name` (optional: what a recorded session is called before its letter, `app_name` when absent; Garmin suggests at most 15 characters in all), `watch_file` (optional: the app's file name on the watch, `app_name` in lowercase with dashes when absent; an app renamed after its first cable install keeps the old one here, or `watch:install` would push a second file and look for the saved data under the new name), `watch_models` (Connect IQ device ids; the first is built), `timezone` (an IANA name, required; `mise run deploy` passes it to the Worker for its calendar days, which use Europe/Paris when the Worker is given none) and `signing_key` (`{"source": "generate"}`, or `sops` with a `sops_file` for an encrypted key that is never regenerated).
- The author's profile keeps the app id already on their watch and signs with a SOPS-encrypted key kept in a private repo, checked out next to this one (`WTFO_KEY_SOPS_FILE` overrides the path). Its build refuses to generate a key. Other profiles generate theirs in `.keys/<profile>.der`: back it up.
- The test suites always use the author's profile as their fixture, whatever profile is active. `mise run test:watch` signs with a throwaway key.
- Migrations are the author's history and stay as they are: `0005` seeds the author's 7 km run limit until 2027-01-15. Change it with `wtfo limits set` (see [agenda-and-limits.md](agenda-and-limits.md)).

