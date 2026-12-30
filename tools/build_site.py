#!/usr/bin/env python3
"""Build the project's landing page into build/site/ (standard library only). See docs/site.md.

Reads  site/site.json (settings), site/en.json and site/fr.json (the copy), site/recap.json (the recap example),
       site/page.css, site/watch.js, site/favicon.svg, site/share.png, site/fonts/ and site/shots/;
       for the figures the page gives: profiles/starter, watch/drawings.json, art/png, backend/src/index.ts, mise.toml
Writes build/site/ (--out to change): one index.html per language, the files they load, robots.txt and _headers.

The page is public, so the build refuses to finish, and leaves the previous output in place, when:
- a built file names a host that site.json does not allow (a server address must never reach the page);
- a page loads anything that is not a file of the build (no request to a third party);
- the copy says in words something the repository no longer says, or names a file, task or link that does not exist;
- the two languages do not carry the same facts, links and commands.
"""
import argparse
import html
import json
import re
import shutil
import struct
import sys
import tomllib
from collections import Counter
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urlsplit

from build_program import drawing_poses
from wtfo_profile import Profile, ProfileError

ROOT = Path(__file__).resolve().parent.parent
SITE = ROOT / "site"
OUT = ROOT / "build" / "site"
PROJECT = "Work the fuck out"
WEEKDAYS = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
STYLES = {".c-o", ".c-g", ".c-b", ".c-r"}
# The warm-up screen the page shows before its script runs: seconds on the session clock and on the countdown.
WARM_CLOCK_S, WARM_LEFT_S = 13, 30
WARM_HINT = "1/2 - START stop"

# Sent with every file by the static-assets Worker (Cloudflare reads _headers from the assets folder).
# The policy lets the page load its own files and nothing else: no inline script or style, no request elsewhere.
# The referrer keeps the page's address without its path, so the repository's traffic page can tell which visits
# came from the landing page: with no tracker, that is the only count there is.
HEADERS = {
    "Content-Security-Policy": "default-src 'none'; img-src 'self'; style-src 'self'; script-src 'self'; font-src 'self'; "
                               "base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "strict-origin-when-cross-origin",
    "Cross-Origin-Opener-Policy": "same-origin",
    "Permissions-Policy": "camera=(), geolocation=(), microphone=(), payment=(), usb=()",
}

PLACEHOLDER = re.compile(r"\{(\w+)\}")
CODE = re.compile(r"`([^`]+)`")
LINK = re.compile(r"\[([^\]]+)\]\(([^)\s]+)\)")
MISE_RUN = re.compile(r"^mise run (\S+)")

# A dotted name ending like one of these is a file's name, not a host's.
FILE_ENDINGS = {"css", "html", "js", "json", "jsonc", "mc", "md", "png", "py", "svg", "toml", "ts", "txt", "webp", "yml"}
TEXT_FILES = {".html", ".css", ".js", ".txt", ".svg", ""}
URL_HOST = re.compile(rb"[a-z][a-z0-9+.-]*://([^/\s\"'<>()\\]+)", re.I)
RELATIVE_HOST = re.compile(r"(?<![:\w])//((?:[a-z0-9-]+\.)+[a-z0-9-]+)", re.I)
BARE_HOST = re.compile(r"(?<![\w./-])((?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,})(?![\w-])", re.I)
IPV4 = re.compile(r"(?<![\w.])\d{1,3}(?:\.\d{1,3}){3}(?![\w.])")
# Where prose lives in a script or a stylesheet: comments, strings and url() targets. The rest is code, whose dotted
# names (m.step, Math.floor) are not hosts.
PROSE = re.compile(r"/\*.*?\*/|//[^\n]*|'(?:\\.|[^'\\\n])*'|\"(?:\\.|[^\"\\\n])*\"|`(?:\\.|[^`\\])*`|url\([^)]*\)", re.S)


class SiteError(Exception):
    pass


def rel(path):
    return path.relative_to(ROOT) if path.is_relative_to(ROOT) else path


def load_json(path):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as err:
        raise SiteError(f"{rel(path)}: {err}")


def png_size(path):
    return struct.unpack(">II", path.read_bytes()[16:24])


def webp_size(path):
    head = path.read_bytes()[:30]
    kind = head[12:16]
    if head[:4] != b"RIFF" or head[8:12] != b"WEBP" or kind not in (b"VP8 ", b"VP8L", b"VP8X"):
        raise SiteError(f"{rel(path)}: not a WebP image")
    if kind == b"VP8 ":
        width, height = struct.unpack("<HH", head[26:30])
        return width & 0x3FFF, height & 0x3FFF
    if kind == b"VP8L":
        bits = int.from_bytes(head[21:25], "little")
        return (bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1
    return int.from_bytes(head[24:27], "little") + 1, int.from_bytes(head[27:30], "little") + 1


def mmss(seconds):
    return f"{seconds // 60}:{seconds % 60:02d}"


def repo_facts(settings):
    """What the repository decides of the page: its figures, the starter week and the drawings it shows.
    Fails when site.json's in_words, the figures the copy spells out, no longer match the repository."""
    try:
        starter = Profile("starter")
    except ProfileError as err:
        raise SiteError(str(err))
    program = load_json(starter.program)
    table = load_json(ROOT / "watch" / "drawings.json")["exercises"]
    sets = {value.split("/")[1]: value.split("/")[0] for value in table.values()}
    poses = {drawing: drawing_poses(drawing) for drawing in sets}

    source = ROOT / "backend" / "src" / "index.ts"
    run_types = re.search(r"const RUN_TYPES = \[([^\]]*)\] as const;", source.read_text(encoding="utf-8"))
    if not run_types:
        raise SiteError(f"{rel(source)}: no RUN_TYPES list to count the kinds of run from")

    days = load_json(starter.week_template)["days"]
    week = [
        {"day": WEEKDAYS.index(day), "kind": item["kind"], "id": item.get("id"), "minutes": item.get("duration_min"),
         "foundation": item["kind"] == "strength" or item.get("required") is True}
        for day in WEEKDAYS for item in days.get(day, [])
    ]

    def drawing(name):
        if name not in table:
            raise SiteError(f"site/site.json names the drawing '{name}', which watch/drawings.json does not list")
        return table[name].split("/")[1]

    gallery = [(name, drawing(name)) for name in settings["gallery"]]
    gallery_sets = sorted({sets[stem] for _, stem in gallery})
    found = {
        "watch_models": starter.settings["watch_models"],
        "foundation": dict(Counter(row["kind"] for row in week if row["foundation"])),
        "run_types": len(re.findall(r'"[^"]+"', run_types.group(1))),
        "poses": max(len(p) for p in poses.values()),
        "own_drawings": sum(1 for group in sets.values() if group == "own"),
        "gallery_set": gallery_sets[0] if len(gallery_sets) == 1 else gallery_sets,
        "gallery_drawings": len(gallery),
    }
    said = settings["in_words"]
    for key in sorted(set(said) | set(found)):
        if said.get(key) != found.get(key):
            raise SiteError(f"site/site.json in_words.{key} says {said.get(key)!r} and the repository says {found.get(key)!r}: "
                            "change the words in site/en.json and site/fr.json, then that value")
    short = [name for name, stem in gallery if len(poses[stem]) != found["poses"]]
    if short:
        raise SiteError(f"the gallery cycles {found['poses']} poses a drawing, which {', '.join(short)} does not have")

    low, high = program["target_duration_min"]
    return {
        "drawings": len(sets),
        "session_min": low,
        "session_max": high,
        "session_cap": program["hard_cap_min"],
        "week": week,
        "gallery": [(name, poses[stem]) for name, stem in gallery],
        "warm_up": (settings["demo"]["warm_up"], poses[drawing(settings["demo"]["warm_up"])]),
    }


def mise_tasks():
    with open(ROOT / "mise.toml", "rb") as f:
        return set(tomllib.load(f)["tasks"])


def same_shape(a, b, where):
    """Both languages carry the same keys, the same lists and, in every text, the same figures, links and commands."""
    if type(a) is not type(b):
        raise SiteError(f"site/en.json and site/fr.json differ at {where}: one is {type(a).__name__}, the other {type(b).__name__}")
    if isinstance(a, dict):
        if set(a) != set(b):
            raise SiteError(f"site/en.json and site/fr.json differ at {where}: {', '.join(sorted(set(a) ^ set(b)))}")
        for key in a:
            same_shape(a[key], b[key], f"{where}.{key}" if where else key)
    elif isinstance(a, list):
        if len(a) != len(b):
            raise SiteError(f"site/en.json and site/fr.json differ at {where}: {len(a)} and {len(b)} entries")
        for i, (x, y) in enumerate(zip(a, b)):
            same_shape(x, y, f"{where}[{i}]")
    elif isinstance(a, str):
        def carried(text):
            return sorted(PLACEHOLDER.findall(text)), sorted(CODE.findall(text)), sorted(t for _, t in LINK.findall(text))
        if carried(a) != carried(b):
            raise SiteError(f"site/en.json and site/fr.json do not carry the same figures, links and commands at {where}")


class Writer:
    """One language's page. Texts of the copy go through text() or attr(), which fill the figures in."""

    def __init__(self, lang, settings, copy, facts, recap, tasks):
        self.lang = lang
        self.settings = settings
        self.copy = copy[lang]
        self.names = {code: copy[code]["name"] for code in settings["languages"]}
        self.facts = facts
        self.recap = recap
        self.tasks = tasks
        self.folder = settings["languages"][lang]
        # Addresses of the page's own files are relative, so the build also opens from a folder or under a path.
        self.up = "../" * self.folder.count("/")
        self.repo = settings["repository"]
        self.host = urlsplit(settings["origin"]).hostname

    def url(self, lang=None):
        return f"{self.settings['origin']}/{self.settings['languages'][lang or self.lang]}"

    def fill(self, text):
        def fact(match):
            name = match.group(1)
            if not isinstance(self.facts.get(name), (int, str)):
                raise SiteError(f"site/{self.lang}.json uses {{{name}}}, which the build does not compute")
            return str(self.facts[name])
        text = PLACEHOLDER.sub(fact, text)
        if self.lang == "fr":
            # French sets a non-breaking space before a double punctuation mark and inside quotation marks.
            text = re.sub(r" ([:;?!»])", "\u00a0\\1", text).replace("« ", "«\u00a0")
        return text

    def attr(self, text):
        return html.escape(self.fill(text), quote=True)

    def task(self, command):
        named = MISE_RUN.match(command)
        if named and named.group(1) not in self.tasks:
            raise SiteError(f"the page gives the command `{command}`, and mise.toml has no task {named.group(1)}")
        return command

    def target(self, to):
        if to.startswith("repo:"):
            if not (ROOT / to[5:]).exists():
                raise SiteError(f"site/{self.lang}.json links to {to[5:]}, which is not in the repository")
            return f"{self.repo}/blob/main/{to[5:]}"
        if to.startswith("file:"):
            if not (SITE / to[5:]).is_file():
                raise SiteError(f"site/{self.lang}.json links to site/{to[5:]}, which does not exist")
            return self.up + to[5:]
        link = self.settings["links"].get(to)
        if link is None:
            raise SiteError(f"site/{self.lang}.json links to '{to}', which site/site.json does not list under links")
        return link[self.lang] if isinstance(link, dict) else link

    def text(self, text):
        """A text of the copy as HTML: `code`, [label](link), and [label](.c-o) for a word in one of the watch's colours."""
        def link(match):
            label, to = match.groups()
            if to in STYLES:
                return f'<span class="{to[1:]}">{label}</span>'
            return f'<a href="{html.escape(self.target(to), quote=True)}">{label}</a>'
        out = html.escape(self.fill(text), quote=False)
        out = CODE.sub(lambda m: f"<code>{self.task(m.group(1))}</code>", out)
        return LINK.sub(link, out)

    def head(self, section, ident):
        c = self.copy[section]
        return (f'<p class="wtfo-kicker"><span>{c["code"]}</span> {self.text(c["label"])}</p>'
                f'<h2 class="wtfo-h2" id="{ident}">{self.text(c["title"])}</h2>')

    def meta(self):
        c, s = self.copy, self.settings
        share = SITE / "share.png"
        width, height = png_size(share)
        robots = "index, follow" if s["indexable"] else "noindex, nofollow"
        alternates = "".join(f'<link rel="alternate" hreflang="{code}" href="{self.url(code)}">\n' for code in s["languages"])
        default = next(iter(s["languages"]))
        return f"""<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{self.attr(c["title"])}</title>
<meta name="description" content="{self.attr(c["description"])}">
<meta name="robots" content="{robots}">
<meta name="color-scheme" content="dark">
<meta name="theme-color" content="#000000">
<link rel="canonical" href="{self.url()}">
{alternates}<link rel="alternate" hreflang="x-default" href="{self.url(default)}">
<meta property="og:type" content="website">
<meta property="og:site_name" content="{PROJECT}">
<meta property="og:title" content="{self.attr(c["title"])}">
<meta property="og:description" content="{self.attr(c["description"])}">
<meta property="og:url" content="{self.url()}">
<meta property="og:image" content="{s["origin"]}/share.png">
<meta property="og:image:width" content="{width}">
<meta property="og:image:height" content="{height}">
<meta property="og:image:alt" content="{self.attr(c["share_alt"])}">
<meta name="twitter:card" content="summary_large_image">
<link rel="icon" href="{self.up}favicon.svg" type="image/svg+xml">
<link rel="preload" href="{self.up}fonts/roboto-latin-var.woff2" as="font" type="font/woff2" crossorigin>
<link rel="stylesheet" href="{self.up}page.css">
<script src="{self.up}watch.js" defer></script>"""

    def watch(self):
        """The playable watch. Its markup is the warm-up screen, whole without the script."""
        c, demo = self.copy["watch"], self.settings["demo"]
        name, poses = self.facts["warm_up"]
        images = ""
        for i, pose in enumerate(poses, 1):
            width, height = png_size(pose)
            images += (f'<img data-pose="{i}" src="{self.up}art/{pose.name}" alt="" width="{width}" height="{height}"'
                       f'{"" if i == 1 else " hidden"}>')
        buttons = "".join(f'<span class="wtfo-btn wtfo-btn-{b}" aria-hidden="true"></span>' for b in ("light", "up", "down", "start", "back"))
        label = self.attr(c["label"])
        return f"""<div class="wtfo-watch" data-wtfo-watch data-label="{label}" data-clock="{WARM_CLOCK_S}" data-left="{WARM_LEFT_S}" data-pull="{demo["pull_up_added_kg"]}" data-bench="{demo["bench_per_hand_kg"]}">
  <div class="wtfo-case">
    {buttons}
    <div class="wtfo-face" data-k="face" data-ring="green" role="img" aria-label="{label}{html.escape(name)}, {mmss(WARM_LEFT_S)}, {WARM_HINT}">
      <svg class="wtfo-ring" viewBox="0 0 100 100" aria-hidden="true" focusable="false"><circle class="wtfo-ring-bg" cx="50" cy="50" r="48.9"/><circle class="wtfo-ring-fg" data-k="ring" cx="50" cy="50" r="48.9" pathLength="100" stroke-dasharray="100 100" transform="rotate(-90 50 50)"/></svg>
      <div class="wtfo-clock" data-k="clock" aria-hidden="true">{mmss(WARM_CLOCK_S)}</div>
      <div class="wtfo-stack" data-k="stack" aria-hidden="true"><div class="l-s c-w">{html.escape(name)}</div><div class="wtfo-draw" data-k="draw">{images}</div><div class="l-mild c-g">{mmss(WARM_LEFT_S)}</div></div>
      <div class="wtfo-hint" data-k="hint" aria-hidden="true">{WARM_HINT}</div>
    </div>
  </div>
  <p class="wtfo-demo">{self.text(c["note"])}</p>
  <div class="wtfo-keys" data-k="keys" hidden>
    <button type="button" data-key="down">DOWN</button>
    <button type="button" data-key="start" class="is-start">START</button>
    <button type="button" data-key="up">UP</button>
    <button type="button" data-key="pause" class="is-text" data-pause="{self.attr(c["pause"])}" data-play="{self.attr(c["play"])}">{self.text(c["pause"])}</button>
  </div>
  <p class="wtfo-help" data-k="help" hidden>{self.text(c["help"])}</p>
  <p class="wtfo-sr" data-k="status" aria-live="polite"></p>
</div>"""

    def shot(self, name, texts):
        path = SITE / "shots" / f"watch-{name}.webp"
        if not path.is_file():
            raise SiteError(f"{rel(path)} is missing: site/site.json lists the screenshot '{name}'")
        width, height = webp_size(path)
        return (f'<img src="{self.up}shots/{path.name}" alt="{self.attr(texts["alt"])}" width="{width}" height="{height}" '
                f'loading="lazy" decoding="async">')

    def shots(self):
        c = self.copy["shots"]
        if list(c["items"]) != self.settings["shots"]:
            raise SiteError(f"site/{self.lang}.json shots.items must describe, in order: {', '.join(self.settings['shots'])}")
        items = "".join(f'<li>{self.shot(name, t)}<span>{self.text(t["caption"])}</span></li>' for name, t in c["items"].items())
        return f"""<section class="wtfo-sec" aria-labelledby="shots">
      {self.head("shots", "shots")}
      <ul class="wtfo-shots" tabindex="0" aria-labelledby="shots">{items}</ul>
      <p class="wtfo-small">{self.text(c["note"])}</p>
    </section>"""

    def loop(self):
        c = self.copy["loop"]
        items = "".join(f'<li><span class="wtfo-num" aria-hidden="true">{i}</span><h3>{self.text(item["title"])}</h3><p>{self.text(item["text"])}</p></li>'
                        for i, item in enumerate(c["items"], 1))
        return f"""<section class="wtfo-sec" aria-labelledby="loop">
      {self.head("loop", "loop")}
      <ol class="wtfo-loop">{items}</ol>
      <p class="wtfo-small">{self.text(c["note"])}</p>
    </section>"""

    def week(self):
        c = self.copy["week"]
        rows = ""
        for row in self.facts["week"]:
            if row["kind"] == "strength":
                what = c["strength"]
            elif row["id"] in c["items"]:
                what = c["items"][row["id"]]
            else:
                raise SiteError(f"the starter week has the item '{row['id']}', which site/{self.lang}.json does not name under week.items")
            minutes = f' <small>{self.text(c["minutes"].replace("{n}", str(row["minutes"])))}</small>' if row["minutes"] else ""
            kind, tag = ("is-found", c["foundation"]) if row["foundation"] else ("is-bonus", c["bonus"])
            rows += (f'<li class="{kind}"><span class="wtfo-day">{self.text(c["days"][row["day"]])}</span>'
                     f'<span class="wtfo-what">{self.text(what)}{minutes}</span><span class="wtfo-tag">{self.text(tag)}</span></li>')
        return f"""<section class="wtfo-sec" aria-labelledby="week">
      {self.head("week", "week")}
      <p class="wtfo-p">{self.text(c["intro"])}</p>
      <ol class="wtfo-week">{rows}</ol>
      <p class="wtfo-small">{self.text(c["note"])}</p>
    </section>"""

    def run(self):
        c, example = self.copy["run"], self.recap["expect"]
        items = "".join(f'<li><h3>{self.text(item["title"])}</h3><p>{self.text(item["text"])}</p></li>' for item in c["items"])
        # The example stays word for word what the API answers, in French: it gets no figure filled in and no French spacing.
        said = "" if self.lang == "fr" else ' lang="fr"'
        lines = "<br>".join(html.escape(line) for line in example["lines"])
        credit = html.escape(self.recap["credit"].replace("{host}", self.host))
        return f"""<section class="wtfo-sec" aria-labelledby="run">
      {self.head("run", "run")}
      <p class="wtfo-p">{self.text(c["intro"])}</p>
      <ul class="wtfo-run">{items}</ul>
      <div class="wtfo-runshow">
        <figure class="wtfo-runshot">{self.shot("run", c["shot"])}<figcaption>{self.text(c["shot"]["caption"])}</figcaption></figure>
        <div>
          <div class="wtfo-recap"><p class="wtfo-rtag">{self.text(c["recap_tag"])}</p><h3{said}>{html.escape(example["title"])}</h3><p{said}>{lines}</p><p{said}>{credit}</p></div>
          <p class="wtfo-small">{self.text(c["recap_note"])}</p>
        </div>
      </div>
      <p class="wtfo-small">{self.text(c["note"])}</p>
    </section>"""

    def honest(self):
        c = self.copy["honest"]
        def listed(key):
            return "".join(f"<li>{self.text(item)}</li>" for item in c[key])
        return f"""<section class="wtfo-sec" aria-labelledby="honest">
      {self.head("honest", "honest")}
      <div class="wtfo-honest">
        <div class="is-yes"><h3>{self.text(c["yes_title"])}</h3><ul>{listed("yes")}</ul></div>
        <div class="is-no"><h3>{self.text(c["no_title"])}</h3><ul>{listed("no")}</ul></div>
      </div>
    </section>"""

    def art(self):
        c = self.copy["art"]
        tiles = ""
        for name, poses in self.facts["gallery"]:
            images = ""
            for i, pose in enumerate(poses, 1):
                width, height = png_size(pose)
                # One drawing in several poses: the first one carries its name, the others say nothing more.
                images += (f'<img class="p{i}" src="{self.up}art/{pose.name}" alt="{html.escape(name) if i == 1 else ""}" '
                           f'width="{width}" height="{height}" loading="lazy" decoding="async">')
            tiles += f'<li><span class="wtfo-tile">{images}</span><span aria-hidden="true">{html.escape(name)}</span></li>'
        return f"""<section class="wtfo-sec" aria-labelledby="art">
      {self.head("art", "art")}
      <p class="wtfo-p">{self.text(c["intro"])}</p>
      <p class="wtfo-artctl" hidden><button type="button" class="wtfo-linkbtn" data-key="art" data-stop="{self.attr(c["stop"])}" data-go="{self.attr(c["go"])}">{self.text(c["stop"])}</button></p>
      <ul class="wtfo-art">{tiles}</ul>
      <p class="wtfo-small wtfo-credits">{self.text(c["credits"])}</p>
    </section>"""

    def install(self):
        c = self.copy["install"]
        values = {"repository": self.repo, "folder": self.repo.rsplit("/", 1)[1]}
        lines = []
        for step in self.settings["install"]:
            if "says" in step:
                lines.append(f'<span class="wtfo-rem"># {self.text(c["says"][step["says"]])}</span>')
            command = PLACEHOLDER.sub(lambda m: values[m.group(1)], step["run"])
            lines.append(f"<span>{html.escape(self.task(command))}</span>")
        unused = set(c["says"]) - {step.get("says") for step in self.settings["install"]}
        if unused:
            raise SiteError(f"site/{self.lang}.json install.says has {', '.join(sorted(unused))}, which no command of site/site.json uses")
        more = "".join(self.text(link) for link in c["more"])
        return f"""<section class="wtfo-sec" aria-labelledby="install">
      {self.head("install", "install")}
      <p class="wtfo-p">{self.text(c["intro"])}</p>
      <pre class="wtfo-pre" tabindex="0" aria-labelledby="install"><code>{chr(10).join(lines)}</code></pre>
      <p class="wtfo-small">{self.text(c["note"])}</p>
      <p class="wtfo-actions"><a class="wtfo-cta" href="{self.repo}">{self.text(self.copy["hero"]["cta"])}</a><span class="wtfo-more">{more}</span></p>
    </section>"""

    def page(self):
        c, hero = self.copy, self.copy["hero"]
        others = "".join(
            f'<a href="{self.up}{folder}" hreflang="{code}" lang="{code}">{html.escape(self.names[code])}</a>'
            for code, folder in self.settings["languages"].items() if code != self.lang
        )
        footer = "".join(f"<p>{self.text(line)}</p>" for line in c["footer"])
        return f"""<!doctype html>
<html lang="{self.lang}">
<head>
{self.meta()}
</head>
<body>
<div class="wtfo" data-wtfo-page>
  <a class="wtfo-skip" href="#main">{self.text(c["skip"])}</a>
  <header class="wtfo-top">
    <span class="wtfo-mark">wtfo</span>
    <nav aria-label="{self.attr(c["nav"])}">{others}<a href="{self.repo}">GitHub</a></nav>
  </header>
  <main id="main">
    <section class="wtfo-hero">
      <div class="wtfo-hero-text">
        <p class="wtfo-kicker">{self.text(hero["kicker"])}</p>
        <h1 class="wtfo-h1">{PROJECT}<span class="c-o">.</span></h1>
        <p class="wtfo-lede">{self.text(hero["lede"])}</p>
        <p class="wtfo-actions"><a class="wtfo-cta" href="{self.repo}">{self.text(hero["cta"])}</a><a class="wtfo-cta2" href="#honest">{self.text(hero["honest"])}</a></p>
        <p class="wtfo-note">{self.text(hero["note"])}</p>
      </div>
      {self.watch()}
    </section>
    {self.shots()}
    {self.loop()}
    {self.week()}
    {self.run()}
    {self.honest()}
    {self.art()}
    {self.install()}
  </main>
  <footer class="wtfo-foot">{footer}</footer>
</div>
</body>
</html>
"""


class Loads(HTMLParser):
    """What a browser fetches to show a page, and what the page's own policy would refuse to run."""

    def __init__(self):
        super().__init__()
        self.files, self.refused = [], []

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag in ("img", "script") and a.get("src"):
            self.files.append(a["src"])
        if tag == "link" and a.get("rel") in ("stylesheet", "preload", "icon"):
            self.files.append(a["href"])
        if tag in ("style", "iframe", "object", "embed", "form", "base") or (tag == "script" and not a.get("src")):
            self.refused.append(f"<{tag}>")
        self.refused += [f"{name}= on <{tag}>" for name in a if name in ("style", "srcset") or name.startswith("on")]


def loaded(page):
    """The files a first visit of a built page downloads, the page itself first. Fails when the page would ask
    another site for one, or carries a script or style its own Content-Security-Policy refuses."""
    reader = Loads()
    reader.feed(page.read_text(encoding="utf-8"))
    if reader.refused:
        raise SiteError(f"{page}: the page's policy refuses {', '.join(sorted(set(reader.refused)))}")
    files = [page]
    for ref in reader.files:
        part = urlsplit(ref)
        target = (page.parent / part.path).resolve()
        if part.scheme or part.netloc or not target.is_file():
            raise SiteError(f"{page}: loads {ref}, which is not a file of the build")
        if target not in files:
            files.append(target)
        if target.suffix == ".css":
            style = target.read_text(encoding="utf-8")
            if "@import" in style:
                raise SiteError(f"{target}: @import hides what it loads from this check; link the stylesheet from the page")
            for inner in re.findall(r"url\(\s*[\"']?([^\"')]+)", style):
                font = (target.parent / inner).resolve()
                if urlsplit(inner).scheme or inner.startswith("//") or not font.is_file():
                    raise SiteError(f"{target}: loads {inner}, which is not a file of the build")
                if font not in files:
                    files.append(font)
    return files


def foreign_hosts(folder, allowed):
    """Every host name the built files carry outside the allowed ones, as (file, name) pairs.
    An address with a scheme counts in any file. In a text file so do an address starting with //, a bare dotted
    name ending like a domain (example.org), an IPv4 address and localhost; in a script or a stylesheet, bare names
    count only inside comments, strings and url(). A dotted name ending like a file's (page.css) is taken as one."""
    allowed = {host.lower() for host in allowed}
    found = []
    for path in sorted(p for p in folder.rglob("*") if p.is_file()):
        data = path.read_bytes()
        names = [m.decode("latin-1").rsplit("@", 1)[-1].split(":")[0] for m in URL_HOST.findall(data)]
        if path.suffix in TEXT_FILES:
            text = data.decode("utf-8")
            if path.suffix in (".js", ".css"):
                text = "\n".join(PROSE.findall(text))
            names += [name for name in BARE_HOST.findall(text) if name.rsplit(".", 1)[1].lower() not in FILE_ENDINGS]
            names += RELATIVE_HOST.findall(text) + IPV4.findall(text) + re.findall(r"\blocalhost\b", text, re.I)
        found += [(str(path.relative_to(folder)), name) for name in sorted(set(names)) if name.lower() not in allowed]
    return found


def weights(folder, settings):
    """Bytes a first visit downloads, per language: the page and every file it loads."""
    return {lang: sum(f.stat().st_size for f in loaded(folder / sub / "index.html")) for lang, sub in settings["languages"].items()}


def build(out=OUT, settings=None, copy=None):
    """Write the site into `out` and return the bytes a first visit downloads per language.
    A build that fails leaves `out` as it was."""
    settings = settings or load_json(SITE / "site.json")
    copy = copy or {lang: load_json(SITE / f"{lang}.json") for lang in settings["languages"]}
    recap = load_json(SITE / "recap.json")
    first, *others = settings["languages"]
    for lang in others:
        same_shape(copy[first], copy[lang], "")
    facts = repo_facts(settings)
    tasks = mise_tasks()

    out = Path(out)
    work = out.with_name(out.name + ".building")
    shutil.rmtree(work, ignore_errors=True)
    try:
        for lang, sub in settings["languages"].items():
            (work / sub).mkdir(parents=True, exist_ok=True)
            (work / sub / "index.html").write_text(Writer(lang, settings, copy, facts, recap, tasks).page(), encoding="utf-8")
        for name in ("page.css", "watch.js", "favicon.svg", "share.png"):
            shutil.copyfile(SITE / name, work / name)
        shutil.copytree(SITE / "fonts", work / "fonts")
        (work / "shots").mkdir()
        for name in [*settings["shots"], "run"]:
            shutil.copyfile(SITE / "shots" / f"watch-{name}.webp", work / "shots" / f"watch-{name}.webp")
        (work / "art").mkdir()
        for _, poses in [facts["warm_up"], *facts["gallery"]]:
            for pose in poses:
                shutil.copyfile(pose, work / "art" / pose.name)
        sent = dict(HEADERS)
        if not settings["indexable"]:
            sent["X-Robots-Tag"] = "noindex, nofollow"
        (work / "_headers").write_text("/*\n" + "".join(f"  {name}: {value}\n" for name, value in sent.items()), encoding="utf-8")
        # Crawlers stay welcome when the page is not indexable: they must read it to learn that it says noindex.
        (work / "robots.txt").write_text("User-agent: *\nAllow: /\n", encoding="utf-8")

        foreign = foreign_hosts(work, settings["allowed_hosts"])
        if foreign:
            raise SiteError("the build names hosts that site/site.json does not allow: "
                            + ", ".join(f"{name} in {file}" for file, name in foreign))
        report = weights(work, settings)
    except BaseException:
        shutil.rmtree(work, ignore_errors=True)
        raise
    shutil.rmtree(out, ignore_errors=True)
    work.rename(out)
    return report


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--out", default=str(OUT), help="folder to write (default: build/site)")
    args = ap.parse_args(argv)
    try:
        report = build(Path(args.out))
    except (SiteError, OSError) as err:
        sys.exit(f"error: {err}")
    except KeyError as err:
        sys.exit(f"error: the site's sources or the starter profile lack {err}")
    for lang, size in report.items():
        print(f"{lang}: a first visit downloads {size / 1000:.0f} kB")
    print(f"wrote {args.out}")


if __name__ == "__main__":
    main(sys.argv[1:])
