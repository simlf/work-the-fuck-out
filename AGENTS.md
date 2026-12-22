# Agent guide

Personal training system: a Garmin Connect IQ watch app, a Cloudflare Worker and a CLI. `README.md` explains it; `mise tasks` lists every task and `mise run check` must pass before a push.

Personal settings live in a profile under `profiles/` (`WTFO_PROFILE`); never edit the author's profile to suit another person.

## Skills

- `.claude/skills/install-watch/SKILL.md`: build the watch app and install it on a plugged-in watch over USB (`mise run watch:install`). Decrypting the author's signing key needs the person's consent, and the decrypted copy is deleted afterwards.
