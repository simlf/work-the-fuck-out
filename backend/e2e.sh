#!/bin/sh
# End-to-end: real Worker (wrangler dev) + local D1, driven by the wtfo CLI.
# Runs in the node container (make test-e2e) or in CI.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT/backend"
STATE=$(mktemp -d)
printf 'AGENT_TOKEN=e2e-agent\nWATCH_TOKEN=e2e-watch\n' > .dev.vars
trap 'kill $DEV 2>/dev/null; rm -rf "$STATE" .dev.vars' EXIT
npx wrangler d1 migrations apply DB --local --persist-to "$STATE" >/dev/null
npx wrangler dev --port 8787 --persist-to "$STATE" >"$STATE/dev.log" 2>&1 &
DEV=$!
for i in $(seq 1 60); do
  curl -fs http://127.0.0.1:8787/health >/dev/null 2>&1 && break
  sleep 1
done
curl -fs http://127.0.0.1:8787/health >/dev/null || { cat "$STATE/dev.log"; exit 1; }
cd "$ROOT"
WTFO_URL=http://127.0.0.1:8787 WTFO_TOKEN=e2e-agent WTFO_WATCH_TOKEN=e2e-watch python3 -m unittest -v cli/test_wtfo.py
