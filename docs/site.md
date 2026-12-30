# Landing page

One static page that presents the project and sends its reader to the repository, in English at `/` and in French
at `/fr/`. `tools/build_site.py` (standard library only) builds it from `site/` and from the repository's own
files into `build/site/`.

```sh
mise run site                                     # build/site/, and the bytes a first visit downloads per language
python3 -m http.server -d build/site 8000         # read it in a browser
cd backend && npx wrangler dev --config ../site/wrangler.jsonc   # the same, served as the hosting serves it, headers included
```

The page is public and the project's server is private. The page therefore shows no real session, run, load or
health figure, no server address and no token: every number on a watch screen or in the recap example is invented,
and the page says so where it shows one.

## Sources

| Path | What |
|---|---|
| `site/site.json` | settings: the page's address, the repository's, whether search engines may list it, the languages, the allowed hosts, the link targets, the screenshots, the drawings shown, the install commands, and `in_words` (below). Its `_doc` describes each key |
| `site/en.json`, `site/fr.json` | the copy, one file per language, with the same keys |
| `site/recap.json` | the recap example of the running section: an invented run and what the API answers for it |
| `site/page.css`, `site/watch.js` | the page's one stylesheet and one script. The script plays the watch at the top and stops the drawings; the page reads whole without it |
| `site/shots/` | the watch screenshots, as WebP |
| `site/share.png` | the picture a link preview shows (1200 x 630) |
| `site/fonts/` | Roboto, variable in weight and width, Latin subset, with its licence (SIL Open Font License 1.1) |
| `site/wrangler.jsonc` | the page as a static-assets Worker |

The build also reads `profiles/starter` (the week, a session's minutes, the watch models), `watch/drawings.json`
and `art/png` (the drawings and their count), `backend/src/index.ts` (the kinds of run) and `mise.toml` (the
tasks the page names). It copies the drawings it shows into `build/site/art/`.

## Writing the copy

A text of `en.json` or `fr.json` may carry:

- `` `code` ``. A span starting with `mise run` must name a task of `mise.toml`.
- `[label](key)`, a link to the address `site.json` lists under `links`; `[label](repo:path)`, a file of the
  repository on GitHub, which must exist; `[label](file:path)`, a file of `site/`.
- `[label](.c-o)`, a word in one of the watch's colours: `.c-o` orange, `.c-g` green, `.c-b` blue, `.c-r` red.
- `{drawings}`, `{session_min}`, `{session_max}` and `{session_cap}`, figures the build reads from the repository.

The French page gets its non-breaking spaces from the build: write a plain space before `:`, `;`, `?`, `!` and
inside `« »`. The watch's own words stay in French in both languages, as on the watch.

A figure the copy spells out ("seven kinds of run", "the only watch tested") cannot be filled in. `site.json`
lists each one under `in_words`, and the build compares it with the repository: when they differ, change the
words in both languages, then the value.

## What the build refuses

The build stops, and leaves the previous `build/site/` in place, when:

- a built file names a host that `allowed_hosts` does not list. It reads every file: addresses with a scheme
  anywhere, and in text files also `//host`, bare names such as `example.org`, IPv4 addresses and `localhost`.
  Adding a host to the list is a decision about what the page may name; a server's address never belongs there;
- a page loads a file that is not part of the build, or carries what its own policy refuses: an inline script or
  style, a `style` or `on...` attribute, a frame, a form;
- the two languages do not have the same keys, or a text does not carry the same links, commands and figures as
  its translation;
- a link, a file, a task or a drawing the copy names does not exist.

`_headers` goes out with the build: Cloudflare's static assets send its Content-Security-Policy, which lets the
page load its own files and nothing else, with every file. When `indexable` is false, each page says `noindex`
and so does an `X-Robots-Tag` header; `robots.txt` lets crawlers in either way, since they must read a page to
learn that it says `noindex`.

`tools/test_build_site.py` covers these refusals, the languages, the figures and the weight of a first visit,
which must stay under 350 kB per language. `backend/test/site-recap.test.ts` fails when the API no longer answers
the recap example's title and lines.

## Screenshots

The seven screens under `site/shots/` come from the demo build in the simulator, as in
[README screenshots](development.md#readme-screenshots), with two differences: the loads are invented, and the
files are WebP. The playable watch at the top of the page uses the same loads (`demo` in `site.json`).

```sh
python3 tools/new_profile.py shots --from author     # a throwaway copy of the author's program
# in profiles/shots/loads.json, give the exercises the screens show an invented start load: the page's own use
# 2.5 kg for "Tractions lestees" and 22 kg for "Developpe couche halteres"
export WTFO_PROFILE=shots WTFO_KEY=.keys/test.der
python3 tools/build_program.py && tools/make-key.sh --test
tools/ciq.sh watch/demo.jungle build/muscu-demo.prg -w
"$(cat "$HOME/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg")/bin/monkeydo" build/muscu-demo.prg fr965
```

Capture and cut each screen to a 440 px PNG as the README section says, then `cwebp -q 80 -m 6 -sharp_yuv`.
The autopilot's last step opens the note of an invented planned run (`watch/source/Autopilot.mc`): that is the
running section's screen. Delete `profiles/shots` afterwards, and rewrite the screens' descriptions (`alt`) in
both languages when what they show changes.

`site/share.png` is the page's title beside the working-set screen, set in the page's font and colours. Remake
it when the title or that screen changes, and keep it small: link previews fetch it, visits do not.

## Hosting

The page is hosted apart from the project's server, as a Cloudflare Worker that only serves static files.
`.github/workflows/site.yml` tests and builds the page on every push to `main` that touches what the build
reads, then runs `wrangler deploy --config site/wrangler.jsonc`. It publishes only when the repository holds the
secrets `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID`; without them the run stops after the build.

Whoever hosts the page creates the Worker named in `site/wrangler.jsonc`, without a `workers.dev` address or
preview URLs, attaches the page's domain to it, and gives the repository a token that can deploy that Worker
and nothing else. To host a fork under another address, change `origin`, `repository` and `allowed_hosts` in
`site.json`, and the Worker's name in `wrangler.jsonc`.
