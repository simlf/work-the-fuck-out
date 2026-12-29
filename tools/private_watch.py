#!/usr/bin/env python3
"""Stage the private watch build: its four built-in values come from secrets/watch.env, never from the tracked files.

  python3 tools/private_watch.py check   exit 2 unless every value is set (names only in the message)
  python3 tools/private_watch.py stage   copy watch/ to build/private-watch/watch and write the values into the copy

secrets/ is git-ignored, so the values file never reaches a commit. The tracked watch/source/PrivateDefaults.mc keeps
every value empty; the copy under build/ is git-ignored too. The app uses a built-in value whenever the saved setting
is empty, so an earlier install that saved empty settings still syncs.
WTFO_WATCH_ENV names another values file (the tests use one).
"""
import argparse
import json
import os
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_ENV = ROOT / "secrets" / "watch.env"
DEFAULTS = Path("source") / "PrivateDefaults.mc"
# Setting id in the watch's properties.xml, and the name of its value in the values file.
KEYS = {
    "serverUrl": "WATCH_SERVER_URL",
    "watchToken": "WATCH_TOKEN",
    "cfAccessId": "WATCH_CF_ACCESS_ID",
    "cfAccessSecret": "WATCH_CF_ACCESS_SECRET",
}


class PrivateError(Exception):
    pass


def env_path():
    return Path(os.environ.get("WTFO_WATCH_ENV") or DEFAULT_ENV)


def read_values(path):
    """The four values, or PrivateError naming the file and the missing or empty keys (never a value)."""
    if not path.is_file():
        raise PrivateError(f"{path} does not exist: write the four values there (see docs/watch.md)")
    raw = {}
    for line in path.read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            name, _, value = line.partition("=")
            raw[name.strip()] = value.strip()
    empty = [name for name in KEYS.values() if not raw.get(name)]
    if empty:
        raise PrivateError(f"{path} has empty values for: {', '.join(empty)}")
    return {prop: raw[name] for prop, name in KEYS.items()}


def defaults_module(values):
    """The Monkey C module with each setting's built-in value; json quoting keeps quotes and backslashes in a value literal."""
    lines = ["import Toybox.Lang;", "", "// Written by tools/private_watch.py stage into the build copy only. Never committed.",
             "function privateDefault(key as String) as String {"]
    for prop, value in values.items():
        lines.append(f"    if (key.equals(\"{prop}\")) {{ return {json.dumps(value)}; }}")
    lines += ['    return "";', "}", ""]
    return "\n".join(lines)


def stage(root, values, out):
    """Copy the watch folder to out/watch and replace the copy's PrivateDefaults.mc with the values."""
    src = root / "watch"
    dst = out / "watch"
    if dst.exists():
        shutil.rmtree(dst)
    shutil.copytree(src, dst)
    (dst / DEFAULTS).write_text(defaults_module(values))
    return dst / "monkey.jungle"


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=["check", "stage"])
    args = parser.parse_args(argv)
    try:
        values = read_values(env_path())
        if args.command == "stage":
            jungle = stage(ROOT, values, ROOT / "build" / "private-watch")
            print(jungle.relative_to(ROOT))
    except PrivateError as err:
        print(f"error: {err}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
