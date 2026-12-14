#!/bin/sh
# Fails with the install command when Docker is missing or its daemon is not running.
if docker info >/dev/null 2>&1; then
  echo "docker: running"
  exit 0
fi
echo "docker: not running. Compiling the watch app needs it." >&2
if ! command -v docker >/dev/null 2>&1; then
  echo "Install OrbStack (or Docker Desktop) with Homebrew, start it, then run: mise run setup" >&2
  echo "  brew install --cask orbstack" >&2
else
  echo "Start OrbStack or Docker Desktop, then run: mise run setup" >&2
fi
exit 1
