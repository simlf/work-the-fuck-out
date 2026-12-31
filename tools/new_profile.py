#!/usr/bin/env python3
"""Create profiles/NAME as a copy of a profile (default: starter) with a fresh app id.

    mise run profile:new NAME [--from PROFILE] [--app-name TEXT]

The copy keeps the source's program, loads and week template, drops its dated agendas, and gets its own
Connect IQ app id and a generated signing key: the watch tells apps apart by id, so two profiles never share one.
"""
import argparse
import json
import shutil
import sys
import uuid
from pathlib import Path

from wtfo_profile import NAME_RE, PROFILES, ProfileError


def new_profile(name, source="starter", app_name=None, profiles_dir=PROFILES):
    if not NAME_RE.match(name):
        raise ProfileError(f"profile name '{name}' must be lowercase letters, digits and dashes")
    src, dest = profiles_dir / source, profiles_dir / name
    if not src.is_dir():
        raise ProfileError(f"no profile '{source}' to copy")
    if dest.exists():
        raise ProfileError(f"profiles/{name} already exists")
    shutil.copytree(src, dest, ignore=shutil.ignore_patterns("agendas"))
    settings = json.loads((dest / "settings.json").read_text())
    settings["app_id"] = uuid.uuid4().hex
    settings["signing_key"] = {"source": "generate"}
    if app_name:
        settings["app_name"] = app_name
        # Both follow the new name: the source's file name would make the copy install over the source's app.
        settings.pop("activity_name", None)
        settings.pop("watch_file", None)
    (dest / "settings.json").write_text(json.dumps(settings, indent=2, ensure_ascii=False) + "\n")
    return dest


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("name")
    ap.add_argument("--from", dest="source", default="starter", help="profile to copy (default: starter)")
    ap.add_argument("--app-name", help="name shown on the watch (default: the source's)")
    args = ap.parse_args(argv)
    try:
        dest = new_profile(args.name, args.source, args.app_name)
    except ProfileError as err:
        sys.exit(f"error: {err}")
    print(f"created {dest.relative_to(PROFILES.parent)} with its own app id.")
    print(f"Use it: put WTFO_PROFILE = \"{args.name}\" under [env] in mise.local.toml, then `mise run build`.")


if __name__ == "__main__":
    main()
