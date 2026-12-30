# Agent guide

Gym sessions on a Garmin watch (Connect IQ app), a Cloudflare Worker with an API, and the `wtfo` CLI. `README.md` is the human overview and `VISION.md` says what the project is for and refuses to become. `mise run check` must pass before a push.

Personal settings live in a profile under `profiles/` (`WTFO_PROFILE`, default `starter`); never edit the author's profile to suit another person. The test suites use `profiles/author` as their fixture.

## Docs

- `docs/profiles.md`: profile files, `settings.json`, signing keys.
- `docs/development.md`: repository layout, build, test suites, CI.
- `docs/cli.md`: the `wtfo` CLI (`context`, `plan push`, `agenda`, `run add`, `limits`) and its configuration.
- `docs/agenda-and-limits.md`: dated agenda, foundation and bonus items, endurance plan, safety limits.
- `docs/run-history.md`: recorded runs matched to the plan, and the recaps of a strength session and a planned run.
- `docs/watch.md`: exercise swaps, exercise drawings (adding one: `art/README.md`), warm-up sets, installing on the watch.
- `docs/watch-sync.md`: how the watch follows the server's plan.
- `docs/run-your-own.md`: deploy the Worker.
- `docs/site.md`: the public landing page under `site/`: its copy, what its build refuses, its screenshots, its hosting.

## Mise tasks

`mise tasks` lists every task with its description. The ones an agent uses most:

- `mise run check`: every test suite and build; the pre-push hook runs it.
- `mise run setup` and `mise run doctor`: install the tools; list what only a person can do.
- `mise run profile`, `profile:new NAME`: show or create a profile.
- `mise run program`, `agenda <Monday> <weeks>`: compile the program for the watch; build a dated agenda.
- `mise run sheet`: render the program as `build/sheet.html`.
- `mise run site`: build the landing page into `build/site/`.
- `mise run build`, `watch:install`, `watch:check`: compile the watch app; install it over USB after copying its saved data; compare that data with the last copy.
- `mise run lab-server`, `lab`, `demo`: local Worker and simulator builds.
- `mise run deploy`: deploy the Worker.

## Skills

- `.claude/skills/install-watch/SKILL.md`: build the watch app and install it on a plugged-in watch over USB (`mise run watch:install`). Decrypting the author's signing key needs the person's consent, and the decrypted copy is deleted afterwards.
- `.claude/skills/workout-sheet/SKILL.md`: generate the printable workout sheet (`mise run sheet`) and hand it to the person.

## Reading the API

Any agent reads the person's workouts, runs, progress and health with `cli/wtfo context` (`GET /v1/context`) and writes the plan with `cli/wtfo plan push` or `cli/wtfo agenda push`. See `docs/cli.md`.
