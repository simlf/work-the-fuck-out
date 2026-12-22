# Run your own

The author's own setup is the `author` profile, published as an example; the `starter` profile is the same program without their numbers. To run it for yourself:

1. **Profile.** `mise run profile:new mine`, then set `WTFO_PROFILE = "mine"` in `mise.local.toml`. The copy has its own app id, and `mise run build` generates its signing key into `.keys/mine.der`. Back it up: a new key makes the watch treat the app as a different one and drop its saved weights and history.
2. **Worker.** In `backend/`, run `wrangler d1 create wtfo`, put the returned id in `wrangler.jsonc`, apply the migrations (`wrangler d1 migrations apply wtfo --remote`), set the secrets (`wrangler secret put AGENT_TOKEN`, `wrangler secret put WATCH_TOKEN`) and run `mise run deploy`, which passes the profile's `timezone` to the Worker as its `TIMEZONE` variable.
3. **CLI.** Set `WTFO_URL` and `WTFO_TOKEN` (add the Cloudflare Access variables if you put the Worker behind Access). Then `wtfo plan push` sends the profile's program.
4. **Program.** Edit the profile's `program.json`, `loads.json` and `week_template.json` to yours; the compiler and the CLI read them. Keep the exercise choices backed by studies you can cite.

The Connect IQ SDK is not part of this repository: the Docker image downloads it at build time, under Garmin's own terms. Do not redistribute a built image.

