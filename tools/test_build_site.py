"""Tests for the landing page builder (python3 -m unittest discover -s tools).

Intent: what the page's brief asks of a public page; each class quotes the words it serves.
The fixture is the page as `mise run site` builds it from site/ and the repository. A test of a refusal changes
one value of those sources and builds again.
"""
import copy
import json
import shutil
import tempfile
import unittest
from html.parser import HTMLParser
from pathlib import Path

from build_site import OUT, ROOT, SITE, SiteError, build, foreign_hosts, loaded

SETTINGS = json.loads((SITE / "site.json").read_text(encoding="utf-8"))
COPY = {lang: json.loads((SITE / f"{lang}.json").read_text(encoding="utf-8")) for lang in SETTINGS["languages"]}
RECAP = json.loads((SITE / "recap.json").read_text(encoding="utf-8"))
STARTER = ROOT / "profiles" / "starter"
VOID = {"meta", "link", "img", "br", "circle"}


class Node:
    """An element of a page as its markup gives it, no script run."""

    def __init__(self, tag, attrs, parent):
        self.tag, self.attrs, self.parent, self.children = tag, dict(attrs), parent, []

    def all(self, tag=None, cls=None):
        for child in self.children:
            if isinstance(child, Node):
                if tag in (None, child.tag) and (cls is None or cls in (child.attrs.get("class") or "").split()):
                    yield child
                yield from child.all(tag, cls)

    def one(self, tag=None, cls=None):
        found = list(self.all(tag, cls))
        assert len(found) == 1, f"{len(found)} elements for {tag} {cls}"
        return found[0]

    def words(self):
        return "".join(c.words() if isinstance(c, Node) else c for c in self.children)


class Tree(HTMLParser):
    def __init__(self):
        super().__init__()
        self.root = self.at = Node("", {}, None)

    def handle_starttag(self, tag, attrs):
        node = Node(tag, attrs, self.at)
        self.at.children.append(node)
        if tag not in VOID:
            self.at = node

    def handle_endtag(self, tag):
        node = self.at
        while node.parent and node.tag != tag:
            node = node.parent
        if node.parent:
            self.at = node.parent

    def handle_data(self, data):
        self.at.children.append(data)


def setUpModule():
    global TMP, BUILT, WEIGHTS
    TMP = Path(tempfile.mkdtemp())
    BUILT = TMP / "site"
    WEIGHTS = build(BUILT)


def tearDownModule():
    shutil.rmtree(TMP)


def page(lang, folder=None):
    tree = Tree()
    tree.feed(((folder or BUILT) / SETTINGS["languages"][lang] / "index.html").read_text(encoding="utf-8"))
    return tree.root


def another_copy():
    """A copy of the built page for a test to break."""
    folder = Path(tempfile.mkdtemp(dir=TMP)) / "site"
    shutil.copytree(BUILT, folder)
    return folder


def refused(testcase, settings=None, texts=None):
    """The error of a build that must not finish, and the folder it would have written."""
    out = TMP / "refused"
    with testcase.assertRaises(SiteError) as raised:
        build(out, settings=settings, copy=texts)
    return str(raised.exception), out


def changed(source, path, value):
    """A copy of the settings or of the texts with one value replaced."""
    result = copy.deepcopy(source)
    at = result
    for key in path[:-1]:
        at = at[key]
    at[path[-1]] = value
    return result


class HostsTest(unittest.TestCase):
    """« aucune [...] adresse du serveur ni jeton ; un test échoue sur tout nom d'hôte hors d'une liste autorisée »"""

    def test_a_host_outside_the_list_fails_the_build_and_nothing_is_written(self):
        line = COPY["en"]["hero"]["note"] + " The API answers at api.example.org."
        said, out = refused(self, texts=changed(COPY, ["en", "hero", "note"], line))
        self.assertIn("api.example.org in index.html", said)
        self.assertFalse(out.exists())

    def test_every_way_of_writing_an_address_is_seen(self):
        folder = TMP / "addresses"
        folder.mkdir()
        files = {
            "url.html": '<a href="https://api.example.org/v1/context">context</a>',
            "userinfo.html": '<a href="https://user:secret@sync.example.net:8443/">sync</a>',
            "relative.html": '<script src="//cdn.example.com/lib.js"></script>',
            "bare.txt": "Ask example.dev for a token.",
            "mail.html": "<p>someone@mail.example.org</p>",
            "ip.html": "<p>curl 192.168.1.20:8787/v1/context</p>",
            "local.html": "<p>curl localhost:8787/v1/context</p>",
            "string.js": 'var api = "wtfo.example.io";',
            "comment.css": "/* served from static.example.co */",
            "image.webp": b"RIFF\x00\x01WEBPVP8X http://tracker.example/pixel \xff\xfe",
        }
        for name, content in files.items():
            (folder / name).write_bytes(content if isinstance(content, bytes) else content.encode())
        self.assertEqual(foreign_hosts(folder, ["github.com"]), [
            ("bare.txt", "example.dev"),
            ("comment.css", "static.example.co"),
            ("image.webp", "tracker.example"),
            ("ip.html", "192.168.1.20"),
            ("local.html", "localhost"),
            ("mail.html", "mail.example.org"),
            ("relative.html", "cdn.example.com"),
            ("string.js", "wtfo.example.io"),
            ("url.html", "api.example.org"),
            ("userinfo.html", "sync.example.net"),
        ])

    def test_file_names_code_and_allowed_hosts_are_not_taken_for_addresses(self):
        folder = TMP / "harmless"
        folder.mkdir()
        (folder / "page.html").write_text(
            '<link rel="stylesheet" href="page.css"><a href="https://github.com/simlf/work-the-fuck-out/blob/main/docs/watch.md">'
            "docs/watch.md</a> <code>mise.local.toml</code> CC BY-SA 4.0, version 1.2.3, GitHub.com", encoding="utf-8")
        (folder / "code.js").write_text("m.step = Math.floor(m.left / 60); el.textContent = m.name;", encoding="utf-8")
        self.assertEqual(foreign_hosts(folder, ["github.com"]), [])


class LoadsTest(unittest.TestCase):
    """« Aucun traceur, aucune requête vers un tiers », and a content policy that lets the page run only its own files."""

    def test_a_page_that_asks_another_site_or_runs_inline_code_is_refused(self):
        source = (BUILT / "index.html").read_text(encoding="utf-8")
        cases = {
            "an image from another site": '<img src="https://cdn.example.org/pixel.gif" alt="">',
            "a script from another site": '<script src="//cdn.example.org/tag.js"></script>',
            "a stylesheet from another site": '<link rel="stylesheet" href="https://fonts.example.org/css">',
            "a file the build does not have": '<img src="shots/watch-missing.webp" alt="">',
            "an inline script": "<script>document.title = 1</script>",
            "an inline style sheet": "<style>p { color: red }</style>",
            "a style attribute": '<p style="color: red">x</p>',
            "an event attribute": '<p onclick="go()">x</p>',
            "a frame": '<iframe src="frame.html"></iframe>',
        }
        for what, tag in cases.items():
            with self.subTest(what):
                folder = another_copy()
                (folder / "index.html").write_text(source.replace("</main>", tag + "</main>"), encoding="utf-8")
                with self.assertRaises(SiteError):
                    loaded(folder / "index.html")

    def test_a_stylesheet_that_asks_another_site_is_refused(self):
        for what, rule in {"a font from another site": '@font-face { font-family: X; src: url("https://fonts.example.org/x.woff2"); }',
                           "an imported sheet": '@import "more.css";'}.items():
            with self.subTest(what):
                folder = another_copy()
                with open(folder / "page.css", "a", encoding="utf-8") as f:
                    f.write(rule)
                with self.assertRaises(SiteError):
                    loaded(folder / "index.html")

    def test_the_policy_sent_with_every_file_allows_the_page_s_own_files_only(self):
        lines = (BUILT / "_headers").read_text(encoding="utf-8").splitlines()
        self.assertEqual(lines[0], "/*")
        policy = [line.split(": ", 1)[1] for line in lines if line.startswith("  Content-Security-Policy: ")]
        self.assertEqual(len(policy), 1)
        directives = dict(part.strip().split(" ", 1) for part in policy[0].split(";"))
        self.assertEqual(directives["default-src"], "'none'")
        self.assertEqual({source for sources in directives.values() for source in sources.split()}, {"'none'", "'self'"})


class BudgetTest(unittest.TestCase):
    """« Budget : 350 Ko pour la page »"""

    def test_a_first_visit_downloads_at_most_350_kB_in_each_language(self):
        # Everything in the build is downloaded by a visitor who scrolls the whole page, except the other language's
        # page and four files no visit fetches: the share image, the font's licence, robots.txt and _headers.
        apart = {"share.png", "fonts/OFL.txt", "robots.txt", "_headers"}
        pages = {lang: f"{folder}index.html" for lang, folder in SETTINGS["languages"].items()}
        sizes = {str(p.relative_to(BUILT)): p.stat().st_size for p in BUILT.rglob("*") if p.is_file()}
        for lang in pages:
            with self.subTest(lang):
                others = apart | {name for code, name in pages.items() if code != lang}
                self.assertEqual(WEIGHTS[lang], sum(size for name, size in sizes.items() if name not in others))
                self.assertLessEqual(WEIGHTS[lang], 350_000)


class LanguagesTest(unittest.TestCase):
    """« anglais à la racine, français sous /fr/ », « liens hreflang croisés »"""

    def test_english_at_the_root_french_under_fr_each_pointing_at_the_other(self):
        expected = {
            "en": {"canonical": "https://wtfo.simonlefourn.fr/", "other": ("fr", "fr/")},
            "fr": {"canonical": "https://wtfo.simonlefourn.fr/fr/", "other": ("en", "../")},
        }
        for lang, want in expected.items():
            with self.subTest(lang):
                root = page(lang)
                self.assertEqual(root.one("html").attrs["lang"], lang)
                links = [link.attrs for link in root.all("link")]
                self.assertEqual([a["href"] for a in links if a.get("rel") == "canonical"], [want["canonical"]])
                self.assertEqual({a["hreflang"]: a["href"] for a in links if a.get("rel") == "alternate"}, {
                    "en": "https://wtfo.simonlefourn.fr/", "fr": "https://wtfo.simonlefourn.fr/fr/",
                    "x-default": "https://wtfo.simonlefourn.fr/"})
                switch = [(a.attrs["hreflang"], a.attrs["href"]) for a in root.one("nav").all("a") if "hreflang" in a.attrs]
                self.assertEqual(switch, [want["other"]])

    def test_a_french_text_that_drops_a_link_a_command_or_an_entry_fails_the_build(self):
        cases = {
            "a link": (["fr", "install", "more", 0], "Héberger ton serveur", "install.more[0]"),
            "a command": (["fr", "loop", "items", 2, "text"], "Un agent lit le contexte et écrit la suite.", "loop.items[2].text"),
            "an entry": (["fr", "honest", "no"], COPY["fr"]["honest"]["no"][:-1], "honest.no"),
        }
        for what, (path, value, where) in cases.items():
            with self.subTest(what):
                said, _ = refused(self, texts=changed(COPY, path, value))
                self.assertIn(f"at {where}", said)


class FiguresTest(unittest.TestCase):
    """« Chiffres calculés depuis le dépôt à la construction » : the drawings' count, the starter week, a session's minutes."""

    def test_the_drawings_title_counts_the_drawings_of_the_watch(self):
        table = json.loads((ROOT / "watch" / "drawings.json").read_text(encoding="utf-8"))["exercises"]
        count = len(set(table.values()))
        self.assertGreater(count, 0)
        titles = {lang: [h.words() for h in page(lang).all("h2") if h.attrs["id"] == "art"] for lang in SETTINGS["languages"]}
        self.assertEqual(titles, {"en": [f"{count} drawings, up to three poses each"],
                                  "fr": [f"{count} dessins, jusqu’à trois poses chacun"]})

    def test_the_week_lists_the_starter_profile_s_days_and_minutes(self):
        days = json.loads((STARTER / "week_template.json").read_text(encoding="utf-8"))["days"]
        items = [(day, item) for day in ("mon", "tue", "wed", "thu", "fri", "sat", "sun") for item in days.get(day, [])]
        names = dict(zip(("mon", "tue", "wed", "thu", "fri", "sat", "sun"), COPY["en"]["week"]["days"]))
        expected = [(names[day], f"{item['duration_min']} min" if "duration_min" in item else "",
                     "Foundation" if item["kind"] == "strength" or item.get("required") else "Bonus") for day, item in items]
        rows = list(page("en").one("ol", "wtfo-week").all("li"))
        shown = [(row.one("span", "wtfo-day").words(), "".join(s.words() for s in row.all("small")), row.one("span", "wtfo-tag").words())
                 for row in rows]
        self.assertEqual(shown, expected)
        self.assertEqual(len(shown), 7)

    def test_a_session_s_minutes_are_the_starter_program_s(self):
        program = json.loads((STARTER / "program.json").read_text(encoding="utf-8"))
        low, high = program["target_duration_min"]
        note = list(page("en").one("ol", "wtfo-week").parent.all("p", "wtfo-small"))[-1].words()
        self.assertIn(f"aims for {low} to {high} minutes, with a hard cap at {program['hard_cap_min']}:", note)

    def test_a_figure_the_copy_spells_out_fails_the_build_once_the_repository_says_otherwise(self):
        # The copy says "seven kinds of run" and "the only watch tested" in words; in_words is where the build checks them.
        for key, value in {"run_types": 6, "watch_models": ["fr965", "fr265"], "foundation": {"strength": 4, "run": 1}}.items():
            with self.subTest(key):
                said, _ = refused(self, settings=changed(SETTINGS, ["in_words", key], value))
                self.assertIn(f"in_words.{key} says {value!r} and the repository says {SETTINGS['in_words'][key]!r}", said)


class WithoutScriptTest(unittest.TestCase):
    """« Lisible sans script » : the markup alone carries every section, the screenshots and the watch's first screen."""

    def test_the_markup_alone_shows_the_sections_the_screenshots_and_the_warm_up_screen(self):
        for lang in SETTINGS["languages"]:
            with self.subTest(lang):
                root = page(lang)
                self.assertEqual([h.attrs["id"] for h in root.all("h2")], ["shots", "loop", "week", "run", "honest", "art", "install"])
                shots = [img.attrs for part in ("wtfo-shots", "wtfo-runshot") for img in root.one(cls=part).all("img")]
                self.assertEqual([Path(a["src"]).name for a in shots], [
                    "watch-warm-up.webp", "watch-ramp-up.webp", "watch-working-set.webp", "watch-reps.webp", "watch-rest.webp",
                    "watch-swap.webp", "watch-run.webp"])
                self.assertTrue(all(len(a["alt"]) > 40 for a in shots))
                watch = root.one(cls="wtfo-watch")
                self.assertEqual(watch.one(cls="wtfo-stack").words(), "Jumping jacks0:30")
                self.assertEqual(watch.one(cls="wtfo-hint").words(), "1/2 - START stop")
                self.assertTrue(watch.one(cls="wtfo-face").attrs["aria-label"].endswith("Jumping jacks, 0:30, 1/2 - START stop"))
                # Buttons that only the script answers stay out of a page it does not run on.
                self.assertIn("hidden", watch.one(cls="wtfo-keys").attrs)
                self.assertIn("hidden", root.one(cls="wtfo-artctl").attrs)


class OneActionTest(unittest.TestCase):
    """« Une seule action : ouvrir le dépôt GitHub », the green button at the top and after the install commands."""

    def test_both_green_buttons_open_the_repository(self):
        for lang in SETTINGS["languages"]:
            with self.subTest(lang):
                buttons = [a.attrs["href"] for a in page(lang).all("a", "wtfo-cta")]
                self.assertEqual(buttons, ["https://github.com/simlf/work-the-fuck-out"] * 2)


class DrawingsTest(unittest.TestCase):
    """« Poses 2 et 3 des dessins sans texte alternatif », « crédits CC BY-SA 4.0 »"""

    def test_a_drawing_says_its_name_once_whatever_its_poses(self):
        tiles = list(page("en").one("ul", "wtfo-art").all("li"))
        self.assertEqual([[img.attrs["alt"] for img in tile.all("img")] for tile in tiles],
                         [[name, "", ""] for name in SETTINGS["gallery"]])

    def test_the_credits_link_the_licence_in_the_page_s_language(self):
        expected = {"en": "https://creativecommons.org/licenses/by-sa/4.0/", "fr": "https://creativecommons.org/licenses/by-sa/4.0/deed.fr"}
        for lang, licence in expected.items():
            with self.subTest(lang):
                self.assertIn(licence, [a.attrs["href"] for a in page(lang).one("p", "wtfo-credits").all("a")])


class RobotsTest(unittest.TestCase):
    """« Balise robots selon la réponse "indexation" » : the answer was to let search engines list the page from day one."""

    def robots(self, folder):
        tags = {lang: [m.attrs["content"] for m in page(lang, folder).all("meta") if m.attrs.get("name") == "robots"]
                for lang in SETTINGS["languages"]}
        header = [line.strip() for line in (folder / "_headers").read_text(encoding="utf-8").splitlines() if "X-Robots-Tag" in line]
        return tags, header, (folder / "robots.txt").read_text(encoding="utf-8")

    def test_the_page_as_built_asks_to_be_listed(self):
        self.assertEqual(self.robots(BUILT), ({"en": ["index, follow"], "fr": ["index, follow"]}, [], "User-agent: *\nAllow: /\n"))

    def test_turned_off_every_page_and_every_file_says_noindex_and_crawlers_may_still_read_it(self):
        folder = TMP / "unlisted"
        build(folder, settings=changed(SETTINGS, ["indexable"], False))
        self.assertEqual(self.robots(folder), ({"en": ["noindex, nofollow"], "fr": ["noindex, nofollow"]},
                                               ["X-Robots-Tag: noindex, nofollow"], "User-agent: *\nAllow: /\n"))


class RecapTest(unittest.TestCase):
    """« exemple de récap inventé », which « porte l'adresse de la page ». backend/test/site-recap.test.ts owns that
    site/recap.json's expect is what the API answers; here, that the page shows it word for word, in French."""

    def test_the_example_is_the_api_s_answer_and_ends_on_the_page_s_address(self):
        for lang in SETTINGS["languages"]:
            with self.subTest(lang):
                recap = page(lang).one("div", "wtfo-recap")
                self.assertEqual(recap.one("h3").words(), RECAP["expect"]["title"])
                body, credit = list(recap.all("p"))[1:]
                self.assertEqual([c for c in body.children if isinstance(c, str)], RECAP["expect"]["lines"])
                self.assertEqual(credit.words(), "Séance prévue avec WTFO : wtfo.simonlefourn.fr")
        self.assertEqual(page("en").one("div", "wtfo-recap").one("h3").attrs["lang"], "fr")


class FooterTest(unittest.TestCase):
    """« pied de page lié à l'étude de cas du portfolio »"""

    def test_the_footer_links_the_case_study_in_the_page_s_language(self):
        expected = {"en": "https://simonlefourn.fr/projects/wtfo", "fr": "https://simonlefourn.fr/fr/projets/wtfo"}
        for lang, case in expected.items():
            with self.subTest(lang):
                self.assertIn(case, [a.attrs["href"] for a in page(lang).one("footer").all("a")])


class DeployTest(unittest.TestCase):
    """« Ajouter wrangler.jsonc et un flux de déploiement » : what the Worker serves is what the build wrote."""

    def test_the_worker_serves_the_folder_the_build_writes(self):
        lines = (SITE / "wrangler.jsonc").read_text(encoding="utf-8").splitlines()
        config = json.loads("\n".join(line for line in lines if not line.lstrip().startswith("//")))
        self.assertEqual((SITE / config["assets"]["directory"]).resolve(), OUT)


if __name__ == "__main__":
    unittest.main()
