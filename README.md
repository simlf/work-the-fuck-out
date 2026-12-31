# work-the-fuck-out

[![chainoftrust](https://chainoftrust.dev/badge/github/simlf/work-the-fuck-out.svg)](https://chainoftrust.dev/r/github/simlf/work-the-fuck-out)
[![ci](https://github.com/simlf/work-the-fuck-out/actions/workflows/ci.yml/badge.svg)](https://github.com/simlf/work-the-fuck-out/actions/workflows/ci.yml)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Gym sessions on a Garmin watch, with an API any AI agent can read to adjust your plan.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/wtfo-overview-dark.svg">
  <img alt="A Garmin watch runs the session and uploads workouts to a Cloudflare Worker. Any AI agent reads GET /v1/context and writes the agenda back." src="docs/assets/wtfo-overview-light.svg">
</picture>

## What it does

- **The watch runs the session.** A Connect IQ app on a Forerunner 965 plays your program: warm-ups, ramp-up sets, supersets, rest timers, reps and weight logging, double progression, and a nudge to try heavier when the reps stop rising. Offline, it falls back to its built-in program. Sessions are saved as Garmin Strength activities. A planned run opens in Garmin's own Run with its steps.
- **A Worker keeps the record.** A Cloudflare Worker with a D1 database stores the plan, the dated agenda, what you really did and your daily health, and refuses out-of-range values instead of clamping them.
- **Any agent arbitrates the plan.** An agent, for example Hermes, reads your workouts, runs and health through `GET /v1/context`, then adjusts the next days with `PUT /v1/agenda` or a new plan version. The `wtfo` CLI wraps both calls.

What the project is for, and what it refuses to become, is in [VISION.md](VISION.md).

## On the watch

<table>
  <tr>
    <td align="center" valign="top" width="33%"><img src="docs/assets/watch-warm-up.png" width="220" alt="Watch screen: warm-up drill Jumping jacks, a drawing of the movement over a 0:29 countdown inside a green ring, round 1/2, START stop."><br><sub>Warm-up drills on a timer</sub></td>
    <td align="center" valign="top" width="33%"><img src="docs/assets/watch-ramp-up.png" width="220" alt="Watch screen: A1 Montee 1/3, Developpe couche halteres 14 kg/main x6, 50% de 30 kg/main."><br><sub>Ramp-up sets from today's load</sub></td>
    <td align="center" valign="top" width="33%"><img src="docs/assets/watch-working-set.png" width="220" alt="Watch screen: A1a Superset tour 1/3, Tractions lestees 5-7 reps at +7.5 kg, RIR 2-3."><br><sub>Supersets with reps, load and RIR</sub></td>
  </tr>
  <tr>
    <td align="center" valign="top"><img src="docs/assets/watch-reps.png" width="220" alt="Watch screen: Reps faites ? for Tractions lestees, 7, cible 5-7 @ +7.5 kg, START ok."><br><sub>Log the reps you did</sub></td>
    <td align="center" valign="top"><img src="docs/assets/watch-rest.png" width="220" alt="Watch screen: REPOS, a 0:13 countdown inside a blue ring, Superset, reste 5 series, then Developpe couche halteres 30 kg/main x6-8."><br><sub>Rest timer, then what comes next</sub></td>
    <td align="center" valign="top"><img src="docs/assets/watch-swap.png" width="220" alt="Watch screen: Quel exercice ? menu listing Squat and Rowing buste supporte."><br><sub>Machine taken? Swap the exercise</sub></td>
  </tr>
</table>

Taken in the Connect IQ simulator on a Forerunner 965, with the demo build and the author's profile. The app's labels are in French.

## Quick start

Needs [mise](https://mise.jdx.dev) (`brew install mise`), Docker (OrbStack works) and, to build the watch app, the Garmin SDK Manager with the device files.

```sh
mise run setup    # tools, Docker check, compile image, backend deps, git hooks, signing key
mise run doctor   # what only a person can do: Garmin sign-in and device files
mise run check    # every test suite and build
mise tasks        # every task with its description
```

Then try it without a watch: `mise run sheet` writes your program as a printable page to `build/sheet.html`, and `mise run lab-server` starts a local Worker. With a watch plugged in over USB, `mise run watch:install` builds and installs the app.

## Make it yours

Everything personal lives in a profile, a folder under `profiles/`: program, start loads, weekly template, app id, time zone and signing key. The default is `starter`, a neutral program you can change freely.

```sh
mise run profile:new mine        # copy the starter with a fresh app id
mise set --file mise.local.toml WTFO_PROFILE=mine   # git-ignored; picks the profile
mise run profile                 # show the active profile
```

`profiles/author` is the maintainer's own profile, kept as a worked example and as the tests' fixture. Details: [docs/profiles.md](docs/profiles.md).

## Documentation

| Page | What it covers |
|---|---|
| [docs/profiles.md](docs/profiles.md) | profile files, settings and signing keys |
| [docs/development.md](docs/development.md) | layout, build, test suites, CI |
| [docs/cli.md](docs/cli.md) | the `wtfo` CLI and its configuration |
| [docs/agenda-and-limits.md](docs/agenda-and-limits.md) | dated agenda, foundation and bonus items, endurance plan, safety limits |
| [docs/run-history.md](docs/run-history.md) | what was actually done, matched to the plan; the recap of a strength session or a planned run |
| [docs/watch.md](docs/watch.md) | swapping an exercise, warm-up sets, installing on the watch |
| [docs/watch-sync.md](docs/watch-sync.md) | how the watch follows the server's plan and keeps a copy of its loads there |
| [docs/run-your-own.md](docs/run-your-own.md) | deploy the Worker for yourself |

## For agents

Start with [AGENTS.md](AGENTS.md): it indexes the docs and the `mise` tasks.

## License

[MIT](LICENSE), except the exercise drawings in [art/](art/README.md), which are CC BY-SA 4.0.
