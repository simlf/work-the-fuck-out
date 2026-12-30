#!/usr/bin/env python3
"""Copy the app's saved data (weights, history, sessions still to upload) off a plugged-in watch, and compare the watch with a copy.

  python3 tools/watch_store.py save NAME            copy the store of NAME.prg into a new dated folder and print that folder
                                                    (prints nothing when the watch holds no store for it)
  python3 tools/watch_store.py check NAME [FOLDER]  compare the watch with the copy in FOLDER (default: the newest one);
                                                    exit 1 when the store is missing or smaller, 2 when it cannot be read
  python3 tools/watch_store.py traces NAME          print every file the watch shows for NAME.prg: the app, its saved data, its
                                                    settings (prints nothing when it shows none)

Copies go to ~/.local/share/wtfo/watch-data/NAME/ (WTFO_WATCH_DATA names another folder), never inside this checkout:
they hold one person's training data, and a checkout can be deleted with everything in it. No tool deletes them.
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APPS = "/GARMIN/Apps"
# The watch keeps the store of NAME.prg in three files. In the simulator, entries the app deletes shrink only .IMT, and
# there is no .IMT while the app runs; .DAT and .IDX keep their size, so a smaller one means a store started again.
COPIED = (".DAT", ".IDX", ".IMT")
COMPARED = (".DAT", ".IDX")
# One line of `mtp-rs ls`: "FILE        14456 handle=16778238 muscu.DAT"
LINE = re.compile(r"^(DIR|FILE)\s+(\d+)\s.*?handle=\d+\s(.+)$")


class StoreError(Exception):
    pass


class StoreLost(Exception):
    pass


def copies_folder():
    folder = Path(os.environ.get("WTFO_WATCH_DATA") or "~/.local/share/wtfo/watch-data").expanduser().resolve()
    if folder == ROOT or ROOT in folder.parents:
        raise StoreError(f"WTFO_WATCH_DATA is inside this checkout ({folder}); name a folder outside it")
    return folder


def mtp(*args):
    done = subprocess.run(["mtp-rs", *args], capture_output=True, text=True)
    if done.returncode != 0:
        raise StoreError(f"mtp-rs {args[0]} {args[1]} failed: {(done.stderr or done.stdout).strip()}")
    return done.stdout


def listing(folder):
    """[(kind, name, size)] of one folder on the watch."""
    found = [LINE.match(line) for line in mtp("ls", folder).splitlines()]
    return [(m[1], m[3], int(m[2])) for m in found if m]


def store_on_watch(name):
    """{extension: (path on the watch, size)} for the files of NAME's store that the watch holds."""
    data = [entry for kind, entry, _ in listing(APPS) if kind == "DIR" and entry.lower() == "data"]
    if not data:
        return {}
    files = {}
    for kind, entry, size in listing(f"{APPS}/{data[0]}"):
        stem, ext = os.path.splitext(entry)
        if kind == "FILE" and stem.lower() == name and ext.upper() in COPIED:
            files[ext.upper()] = (f"{APPS}/{data[0]}/{entry}", size)
    return files


def traces(name):
    """Paths of the files the watch shows for NAME.prg. A Forerunner 965 stops showing the .prg once it has loaded the app,
    so an installed app is often known only by what it saved."""
    def of_app(folder, entries):
        return [f"{folder}/{entry}" for kind, entry, _ in entries if kind == "FILE" and os.path.splitext(entry)[0].lower() == name]

    apps = listing(APPS)
    found = of_app(APPS, apps)
    for kind, entry, _ in apps:
        if kind == "DIR" and entry.upper() in ("DATA", "SETTINGS"):
            found += of_app(f"{APPS}/{entry}", listing(f"{APPS}/{entry}"))
    return found


def save(name):
    """Copy the store into a new dated folder and return it; None when the watch holds no store."""
    files = store_on_watch(name)
    if not files:
        return None
    home = copies_folder() / name
    final = home / datetime.now(timezone.utc).strftime("%Y-%m-%dT%H%M%SZ")
    # Copied under another name first: an interrupted copy must never become the one the next check compares with.
    partial = home / f".{final.name}.partial"
    partial.mkdir(mode=0o700, parents=True)
    try:
        for ext, (remote, size) in files.items():
            local = partial / f"{name}{ext}"
            mtp("get", remote, str(local))
            local.chmod(0o600)
            if local.stat().st_size != size:
                raise StoreError(f"{remote} is {size} bytes on the watch, but its copy has {local.stat().st_size}")
        partial.rename(final)
    except BaseException:
        shutil.rmtree(partial, ignore_errors=True)
        raise
    return final


def newest_copy(name):
    home = copies_folder() / name
    done = sorted(p for p in home.glob("[0-9]*") if p.is_dir()) if home.is_dir() else []
    return done[-1] if done else None


def check(name, copy):
    """What the comparison found, in one line; StoreLost when the watch holds less than the copy."""
    now = store_on_watch(name)
    lost, kept = [], []
    for ext in COMPARED:
        saved = copy / f"{name}{ext}"
        if not saved.is_file():
            continue
        before = saved.stat().st_size
        if ext not in now:
            lost.append(f"{name}{ext} is missing from the watch; the copy has {before} bytes")
        elif now[ext][1] < before:
            lost.append(f"{name}{ext} is {now[ext][1]} bytes on the watch; the copy has {before}")
        else:
            kept.append(f"{name}{ext} {now[ext][1]} bytes, {before} in the copy")
    if lost:
        raise StoreLost("\n  ".join(["the watch lost saved data of this app (weights, history, sessions still to upload):",
                                     *lost, f"The copy is kept in {copy}"]))
    return f"Saved data on the watch is not smaller than in {copy}: " + "; ".join(kept)


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("save").add_argument("name")
    commands.add_parser("traces").add_argument("name")
    checker = commands.add_parser("check")
    checker.add_argument("name")
    checker.add_argument("folder", nargs="?", type=Path)
    args = parser.parse_args(argv)
    try:
        if args.command == "save":
            folder = save(args.name)
            if folder:
                print(folder)
            return 0
        if args.command == "traces":
            print("\n".join(traces(args.name)))
            return 0
        copy = args.folder or newest_copy(args.name)
        print(check(args.name, copy) if copy else f"No earlier copy of {args.name}'s saved data to compare the watch with.")
    except StoreLost as err:
        print(f"error: {err}", file=sys.stderr)
        return 1
    except (StoreError, OSError) as err:
        print(f"error: {err}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
