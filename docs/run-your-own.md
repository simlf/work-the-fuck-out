# Run your own

The author's own setup is the `author` profile, published as an example; the `starter` profile is the same program without their numbers, and its warm-up still opens with the rope (or shadow boxing) instead of jumping jacks. To run it for yourself:

1. **Profile.** `mise run profile:new mine`, then set `WTFO_PROFILE = "mine"` in `mise.local.toml`. The copy has its own app id, and `mise run build` generates its signing key into `.keys/mine.der`. Back it up: a new key makes the watch treat the app as a different one and drop what it saved: history and unsent sessions are lost, and the loads come back only from the server's [copy](watch-sync.md).
2. **Worker.** In `backend/`, run `wrangler d1 create wtfo`, put the returned id in `wrangler.jsonc`, apply the migrations (`wrangler d1 migrations apply wtfo --remote`), set the secrets (`wrangler secret put AGENT_TOKEN`, `wrangler secret put WATCH_TOKEN`) and run `mise run deploy`, which passes the profile's `timezone` to the Worker as its `TIMEZONE` variable.
3. **CLI.** Set `WTFO_URL` and `WTFO_TOKEN` (add the Cloudflare Access variables if you put the Worker behind Access). Then `wtfo plan push` sends the profile's program.
4. **Program.** Edit the profile's `program.json`, `loads.json` and `week_template.json` to yours; the compiler and the CLI read them. Keep the exercise choices backed by studies you can cite.

The Connect IQ SDK is not part of this repository: the Docker image downloads it at build time, under Garmin's own terms. Do not redistribute a built image.

## Updating

Each time you deploy a newer version, apply the D1 migrations it adds before the deploy. In `backend/`:

```sh
npx wrangler d1 migrations list wtfo --remote    # the migrations your database does not have yet
npx wrangler d1 migrations apply wtfo --remote   # apply them
mise run deploy
```

`mise run deploy` uploads the Worker and never touches the database. A Worker deployed ahead of its migrations reads tables and columns the database lacks, and the API answers 500: after `0006_run_facts.sql`, for example, `GET /v1/context` and `GET /v1/runs` fail until it is applied; after `0007_load_copies.sql`, uploads and `/v1/loads` fail; after `0008_run_laps.sql`, recording a run and reading a run's recap fail; after `0009_load_copy_source.sql`, sending a copy of the loads fails; after `0010_run_replaces.sql`, `GET /v1/context` and everything that reads or records runs fail. A watch app that sends its loads needs that Worker too: deploy before installing it. The migrations so far only add tables and columns, which the Worker still serving ignores, so applying them first keeps it answering until the deploy replaces it.

Some versions add something to the compiled program, such as the attributes the [session recap](run-history.md#recap-of-a-strength-session) counts from: run `wtfo plan push` after deploying those.

