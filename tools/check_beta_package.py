#!/usr/bin/env python3
"""Refuse a Store beta package that must not be sent to Garmin.

  python3 tools/check_beta_package.py build/muscu-beta-1.iq

Unpacks the package and fails when any file in it holds one of the four values of the watch's values file
(secrets/watch.env, or WTFO_WATCH_ENV; the server's host name alone counts too), or when the package is not the
profile's beta app. Without the values file there is nothing to search for, and that fails as well. Never prints a
value. Needs a tar that reads 7-zip (macOS has one).
"""
import argparse
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.parse import urlsplit

from private_watch import KEYS, PrivateError, env_path, read_values
from wtfo_profile import ProfileError, load as load_profile


def needles(values):
    """What must not appear, as (name in the values file, bytes)."""
    named = [(KEYS[prop], value) for prop, value in values.items()]
    host = urlsplit(values["serverUrl"]).hostname
    if host:
        named.append(("host name of " + KEYS["serverUrl"], host))
    return [(name, text.encode(codec)) for name, text in named for codec in ("utf-8", "utf-16-le", "utf-16-be")]


def problems(package, values, beta_app_id):
    """Why this package must not be sent, one line per reason; empty when it may."""
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(["tar", "-xf", str(package), "-C", tmp], check=True)
        files = sorted(p for p in Path(tmp).rglob("*") if p.is_file())
        found = []
        for path in files:
            data = path.read_bytes()
            for name in sorted({name for name, needle in needles(values) if needle in data}):
                found.append(f"{path.relative_to(tmp)} holds {name}")
        manifest = Path(tmp) / "manifest.xml"
        if not manifest.is_file() or beta_app_id not in manifest.read_text().replace("-", "").lower():
            found.append(f"the package is not the beta app {beta_app_id}")
        if not found:
            print(f"searched {len(files)} files: {', '.join(str(p.relative_to(tmp)) for p in files)}")
        return found


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("package", type=Path)
    args = parser.parse_args(argv)
    try:
        values = read_values(env_path())
        found = problems(args.package, values, load_profile().get("beta_app_id"))
    except (PrivateError, ProfileError, subprocess.CalledProcessError) as err:
        print(f"error: {err}", file=sys.stderr)
        return 2
    for line in found:
        print(f"error: {line}", file=sys.stderr)
    if found:
        return 1
    print("no server address or token in the package")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
