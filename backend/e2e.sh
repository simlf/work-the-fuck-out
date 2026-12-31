#!/bin/sh
# End-to-end: real Worker (wrangler dev) + local D1, driven by the wtfo CLI.
# Runs from mise run test:e2e or in CI.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT/backend"
STATE=$(mktemp -d)
# Own free port, so this can run while `mise run lab-server` holds 8787.
PORT=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
printf 'AGENT_TOKEN=e2e-agent\nWATCH_TOKEN=e2e-watch\n' > .dev.vars
# The script has left backend/ by the time this runs, and under set -e a failed kill (server already gone) would skip the rm.
trap 'kill $DEV 2>/dev/null || true; rm -rf "$STATE" "$ROOT/backend/.dev.vars"' EXIT
npx wrangler d1 migrations apply DB --local --persist-to "$STATE" >/dev/null
npx wrangler dev --port "$PORT" --persist-to "$STATE" >"$STATE/dev.log" 2>&1 &
DEV=$!
for i in $(seq 1 60); do
  curl -fs http://127.0.0.1:$PORT/health >/dev/null 2>&1 && break
  sleep 1
done
curl -fs http://127.0.0.1:$PORT/health >/dev/null || { cat "$STATE/dev.log"; exit 1; }
cd "$ROOT"
WTFO_URL=http://127.0.0.1:$PORT WTFO_TOKEN=e2e-agent WTFO_WATCH_TOKEN=e2e-watch python3 -m unittest -v cli/test_wtfo.py
