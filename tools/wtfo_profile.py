"""A profile is a folder under profiles/ holding one person's program and settings.

    profiles/NAME/settings.json     app id, app name, watch models, signing key source, timezone
    profiles/NAME/program.json      the training program (sessions, exercises)
    profiles/NAME/loads.json        load settings per exercise
    profiles/NAME/week_template.json  weekly agenda template (optional)
    profiles/NAME/agendas/          dated agendas built from the template (optional)

The active profile is named by WTFO_PROFILE (set in mise.local.toml; mise.toml defaults it to `starter`).
Shell scripts read a setting with: python3 tools/wtfo_profile.py get <key>   (dotted keys, e.g. signing_key.source)
"""
import json
import os
import re
import sys
from pathlib import Path
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

ROOT = Path(__file__).resolve().parent.parent
PROFILES = ROOT / "profiles"
DEFAULT_PROFILE = "starter"
NAME_RE = re.compile(r"^[a-z0-9][a-z0-9-]*$")
APP_ID_RE = re.compile(r"^[0-9a-f]{32}$")
REQUIRED = ["app_id", "app_name", "watch_models", "timezone", "signing_key"]


class ProfileError(Exception):
    pass


class Profile:
    def __init__(self, name):
        if not NAME_RE.match(name):
            raise ProfileError(f"profile name '{name}' must be lowercase letters, digits and dashes")
        self.name = name
        self.dir = PROFILES / name
        if not self.dir.is_dir():
            have = ", ".join(sorted(p.name for p in PROFILES.iterdir() if p.is_dir())) or "none"
            raise ProfileError(f"no profile '{name}' in {PROFILES} (have: {have}); create one with `mise run profile:new {name}`")
        try:
            self.settings = json.loads((self.dir / "settings.json").read_text())
        except (OSError, ValueError) as err:
            raise ProfileError(f"{self.dir / 'settings.json'}: {err}")
        missing = [k for k in REQUIRED if k not in self.settings]
        if missing:
            raise ProfileError(f"{self.dir / 'settings.json'}: missing {', '.join(missing)}")
        if not APP_ID_RE.match(str(self.settings["app_id"])):
            raise ProfileError("app_id must be 32 lowercase hex characters")
        if "beta_app_id" in self.settings and not APP_ID_RE.match(str(self.settings["beta_app_id"])):
            raise ProfileError("beta_app_id must be 32 lowercase hex characters")
        if "watch_file" in self.settings and not NAME_RE.match(str(self.settings["watch_file"])):
            raise ProfileError("watch_file must be lowercase letters, digits and dashes")
        if self.settings["signing_key"].get("source") not in ("generate", "sops"):
            raise ProfileError("signing_key.source must be 'generate' or 'sops'")
        try:
            ZoneInfo(str(self.settings["timezone"]))
        except (ZoneInfoNotFoundError, ValueError):
            raise ProfileError(f"timezone '{self.settings['timezone']}' is not an IANA time zone name (e.g. Europe/Paris)")
        if not self.settings["watch_models"]:
            raise ProfileError("watch_models must list at least one Connect IQ device id (e.g. fr965)")

    @property
    def program(self):
        return self.dir / "program.json"

    @property
    def loads(self):
        return self.dir / "loads.json"

    @property
    def week_template(self):
        return self.dir / "week_template.json"

    @property
    def agendas(self):
        return self.dir / "agendas"

    @property
    def watch_file(self):
        """The app's file name on the watch, without its extension. The watch names the app's saved data after it, so an app
        renamed after its first cable install must keep the old one in its settings."""
        return self.settings.get("watch_file") or re.sub("[^a-z0-9]", "-", self.settings["app_name"].lower())

    def get(self, dotted):
        if dotted == "name":
            return self.name
        if dotted == "watch_file":
            return self.watch_file
        value = self.settings
        for part in dotted.split("."):
            if not isinstance(value, dict) or part not in value:
                raise ProfileError(f"no setting '{dotted}' in profile '{self.name}'")
            value = value[part]
        return value


def active_name():
    return os.environ.get("WTFO_PROFILE") or DEFAULT_PROFILE


def load(name=None):
    return Profile(name or active_name())


def main(argv):
    if len(argv) < 2 or argv[0] != "get":
        sys.exit("usage: wtfo_profile.py get <setting> [<setting-b>...]   (profile from WTFO_PROFILE)")
    try:
        prof = load()
        values = [prof.get(k) for k in argv[1:]]
    except ProfileError as err:
        sys.exit(f"error: {err}")
    for v in values:
        print(" ".join(v) if isinstance(v, list) else v)


if __name__ == "__main__":
    main(sys.argv[1:])
