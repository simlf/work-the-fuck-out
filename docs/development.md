# Development: layout, build and test

## Layout

| Path | What |
|---|---|
| `profiles/author/` | the author's profile: program, loads, week template, dated agendas and `settings.json` (app id, app name, watch models, signing key source, timezone). The tests' fixture |
| `profiles/starter/` | the author's program with the personal numbers removed (start loads, heart rates, dates, sandal notes), the rope instead of jumping jacks as first warm-up step, and its own app id. The default profile |
| `tools/build_program.py` | flattens the active profile's program into per-session step lists for the watch, writes `watch/manifest.xml` and the drawing resources |
| `art/` | the exercise drawings (CC BY-SA 4.0) and their credits; `mise run art` remakes them with `tools/make_art.py` |
| `watch/drawings.json` | which drawing each exercise name shows |
| `tools/build_agenda.py` | builds a dated agenda file from the profile's week template |
| `watch/` | Connect IQ app (Monkey C) |
| `backend/` | Cloudflare Worker + D1: plan, workouts, session and run recaps, agenda, run history, health, agent context API |
| `cli/wtfo` | command line for the owner and their agents (stdlib Python) |
| `backend/lab.sh` | local Worker (`wrangler dev`) seeded with the plan and today's agenda, for the simulator (`mise run lab-server`) |
| `site/`, `tools/build_site.py` | the public landing page and its builder (`mise run site`), see [site.md](site.md) |

## Build and test

Requirements: [mise](https://mise.jdx.dev) (`brew install mise`; do not pipe an install script into a shell),
OrbStack or another Docker, `openssl`, the FR965 device files from the Garmin SDK Manager, and the Mac
Connect IQ SDK for the simulator.

```sh
mise run setup    # mise install (node 22, python 3.12, sops, age, mtp-rs), Docker check, compile image, backend deps, git hooks, signing key
mise run doctor   # what only a person can do: Garmin SDK Manager sign-in and device files, Mac SDK
mise tasks        # every task with its description
```

The tasks that need the Worker's npm dependencies install them only when `backend/package.json` or
`package-lock.json` changed since the last install, so they can run beside a lab server. `mise run --force backend-deps`
reinstalls them.

Personal settings go in `mise.local.toml` (git-ignored). Other tasks: `mise run watch:install` (build and push to a plugged-in watch), `watch:check` (compare its saved data with the last copy), `beta <version>` (package the private Store beta, see [watch.md](watch.md)), `program`, `agenda <start> <weeks>`, `site` (build the landing page), `image`, `hooks`, `clean`.

```sh
mise run check   # every test suite + builds; the pre-push hook runs it (mise run hooks to enable)
mise run build   # build/muscu.prg (compiled in the container)
mise run demo    # build/muscu-demo.prg: autopilot walks through the screens in the simulator
mise run lab     # build/muscu-lab.prg: simulator build wired to `mise run lab-server` (see docs/watch-sync.md)
```

| Suite | Target | Runs in |
|---|---|---|
| program compiler, profiles, landing page | `mise run test:program` | host (Python) |
| Worker API | `mise run test:backend` | host (vitest in workerd, local D1) + type check |
| CLI end-to-end | `mise run test:e2e` | host: real `wrangler dev` + local D1 |
| lab server beside end-to-end | `mise run test:together` | host: `lab-server` on a free port, then `test:e2e`; the lab server must still answer |
| Docker builds | `mise run test:docker` | Docker: real compiles must leave no network, finished or interrupted, and a beta package must hold no server value |
| watch logic | `mise run test:watch` | Mac simulator (the Linux one segfaults on Apple Silicon) |

CI (GitHub Actions) runs the first four. The last two compile the watch app, which needs the Garmin device
files, and the watch suite also needs the Mac simulator. `swift tools/simshot.swift` prints the simulator window id, for
`screencapture -l <id>`.

A second workflow, `site`, builds the landing page on a push to `main` that touches what it is built from, and
publishes it once the repository holds the hosting's secrets ([site.md](site.md#hosting)).

## README screenshots

The watch screens in `docs/assets/watch-*.png` come from the demo build on the author's profile, signed with the
throwaway test key so no key is decrypted. The starter profile starts every load at 0, so its screens show `poids ?`.

```sh
export WTFO_PROFILE=author WTFO_KEY=.keys/test.der
python3 tools/build_program.py && tools/make-key.sh --test
tools/ciq.sh watch/demo.jungle build/muscu-demo.prg -w
"$(cat "$HOME/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg")/bin/monkeydo" build/muscu-demo.prg fr965
```

The autopilot moves on every 3 s. Capture the window during each step with `screencapture -o -l <id>`, then cut the
round display out (454 px, 908 px in a Retina capture) to a 440 px PNG, twice the 220 px the README shows, with a
transparent outside.

The landing page has its own screens, taken the same way with invented loads: see [site.md](site.md#screenshots).
