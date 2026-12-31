#!/bin/sh
# Local server for the watch simulator (mise run lab-server): the real Worker (wrangler dev) on :8787 with a
# local D1, seeded with the active profile's plan and today's agenda through the wtfo CLI. Ctrl-C stops it.
# LAB_DATE (YYYY-MM-DD) overrides the seeded agenda day; it defaults to today.
# LAB_PORT overrides 8787, the port the `mise run lab` build expects, so a test can run beside a lab server.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT/backend"
STATE=$(mktemp -d)
PORT=${LAB_PORT:-8787}
printf 'AGENT_TOKEN=e2e-agent\nWATCH_TOKEN=e2e-watch\n' > .dev.vars
# The script has left backend/ by the time this runs, and under set -e a failed kill (server already gone) would skip the rm.
trap 'kill $DEV 2>/dev/null || true; rm -rf "$STATE" "$ROOT/backend/.dev.vars"' EXIT INT TERM
npx wrangler d1 migrations apply DB --local --persist-to "$STATE" >/dev/null
npx wrangler dev --ip 127.0.0.1 --port "$PORT" --persist-to "$STATE" >"$STATE/dev.log" 2>&1 &
DEV=$!
for _ in $(seq 1 60); do
  curl -fs http://127.0.0.1:$PORT/health >/dev/null 2>&1 && break
  sleep 1
done
curl -fs http://127.0.0.1:$PORT/health >/dev/null || { cat "$STATE/dev.log"; exit 1; }
cd "$ROOT"
export WTFO_URL=http://127.0.0.1:$PORT WTFO_TOKEN=e2e-agent WTFO_SECRETS_FILE=/nonexistent
python3 cli/wtfo plan push --note "lab" >/dev/null
DAY=${LAB_DATE:-$(date +%F)}
printf '{"days": [{"date": "%s", "items": [{"kind": "strength", "ref": "next"}, {"kind": "run", "type": "z2", "duration_min": 45, "max_distance_m": 7000, "target": {"hr_bpm": [130, 145]}}]}]}' "$DAY" \
  | python3 cli/wtfo agenda push >/dev/null
echo "lab server ready: http://127.0.0.1:$PORT (plan pushed, agenda seeded for $DAY)"
wait $DEV
