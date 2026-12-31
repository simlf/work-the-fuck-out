"""Tests for the wtfo CLI, run by backend/e2e.sh.

Unit tests (pace parser, item builder, merge into a day) need nothing. The end-to-end
class needs WTFO_URL, WTFO_TOKEN (agent) and WTFO_WATCH_TOKEN pointing at `wrangler dev`.
"""
import datetime
import importlib.machinery
import importlib.util
import io
import json
import os
import subprocess
import sys
import threading
import time
import unittest
import urllib.error
import urllib.request
from contextlib import redirect_stderr, redirect_stdout
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from unittest import mock

# The tests fixture is the author's profile (49-step session A, the committed agenda), whatever profile is active.
os.environ["WTFO_PROFILE"] = "author"
CLI = Path(__file__).resolve().parent / "wtfo"
_loader = importlib.machinery.SourceFileLoader("wtfo_cli", str(CLI))
cli = importlib.util.module_from_spec(importlib.util.spec_from_loader("wtfo_cli", _loader))
_loader.exec_module(cli)
URL = os.environ.get("WTFO_URL", "")
WATCH_TOKEN = os.environ.get("WTFO_WATCH_TOKEN", "")


def wtfo(*args, stdin=None, env=None):
    res = subprocess.run([sys.executable, str(CLI), *args], input=stdin, capture_output=True, text=True,
                         env={**os.environ, **(env or {})})
    return res.returncode, res.stdout, res.stderr


def ok(*args, **kw):
    code, out, err = wtfo(*args, **kw)
    if code != 0:
        raise AssertionError(f"wtfo {' '.join(args)} failed: {err}")
    return json.loads(out)


def watch_upload(record):
    """What the watch app sends after a session (same shape as its history record)."""
    req = urllib.request.Request(f"{URL}/v1/workouts", data=json.dumps(record).encode(), method="POST",
                                 headers={"Authorization": f"Bearer {WATCH_TOKEN}", "Content-Type": "application/json"})
    with urllib.request.urlopen(req) as res:
        return res.status


def server_today():
    """The server's own 'today' (the Worker's configured time zone): an empty agenda read returns it as `from`."""
    return ok("agenda", "show", "--json")["from"]


def in_days(date, n):

    return (datetime.date.fromisoformat(date) + datetime.timedelta(days=n)).isoformat()

def watch_call(method, path, payload=None, token=None):
    """One request as the watch app makes it: its own bearer token plus the Cloudflare Access headers (the
    local Worker ignores those, Access consumes them at the edge). Returns (status, parsed JSON)."""
    data = None if payload is None else json.dumps(payload).encode()
    headers = {"Authorization": f"Bearer {WATCH_TOKEN if token is None else token}", "Accept": "application/json",
               "CF-Access-Client-Id": "watch.access", "CF-Access-Client-Secret": "watch-secret"}
    if data is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(f"{URL}{path}", data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req) as res:
            return res.status, json.loads(res.read() or b"null")
    except urllib.error.HTTPError as err:
        return err.code, json.loads(err.read() or b"null")


class PaceParsing(unittest.TestCase):
    def test_pace_to_seconds_per_km(self):
        self.assertEqual(cli.parse_pace_time("6:10"), 370)
        self.assertEqual(cli.parse_pace_time("5:00"), 300)
        self.assertEqual(cli.parse_pace_time(" 4:05 "), 245)

    def test_range_is_sorted_fast_end_first(self):
        self.assertEqual(cli.parse_pace_range("6:10-5:50"), [350, 370])
        self.assertEqual(cli.parse_pace_range("5:50-6:10"), [350, 370])

    def test_nonsense_is_rejected_with_a_clear_message(self):
        cases = {
            "6:10": "range",
            "fast": "range",
            "6:10-": "M:SS",
            "6-7": "M:SS",
            "6:75-7:00": "seconds must be 00..59",
            "0:30-0:40": "outside",
            "20:00-21:00": "outside",
            "6:10-6:10": "must differ",
            "6:10-5:50-5:30": "range",
            "-6:10": "M:SS",
        }
        for text, needle in cases.items():
            with self.subTest(text):
                with self.assertRaises(cli.CliError) as cm:
                    cli.parse_pace_range(text)
                self.assertIn(needle, str(cm.exception))

    def test_hr_range(self):
        self.assertEqual(cli.parse_hr_range("130-145"), [130, 145])
        self.assertEqual(cli.parse_hr_range("145-130"), [130, 145])
        for bad in ("130", "a-b", "130-130", "10-20", "100-300", "130-"):
            with self.subTest(bad), self.assertRaises(cli.CliError):
                cli.parse_hr_range(bad)

    def test_dates(self):
        self.assertEqual(cli.parse_date("2026-12-01"), "2026-12-01")
        for bad in ("2026-13-01", "2026-02-30", "tomorrow", "26-12-01", ""):
            with self.subTest(bad), self.assertRaises(cli.CliError):
                cli.parse_date(bad)


class RunItem(unittest.TestCase):
    def test_full_item(self):
        item = cli.build_run_item("z2", duration_min=45, hr="130-145", pace="6:10-5:50", note="easy", required=False)
        self.assertEqual(item, {"kind": "run", "type": "z2", "duration_min": 45,
                                "target": {"hr_bpm": [130, 145], "pace_s_per_km": [350, 370]},
                                "note": "easy", "required": False})

    def test_a_run_is_a_bonus_unless_the_plan_makes_it_foundation(self):
        # VISION.md: only the weekly easy run is foundation, and only because the plan says so
        item = cli.build_run_item("long", distance_m=16000)
        self.assertEqual(item, {"kind": "run", "type": "long", "distance_m": 16000, "required": False})
        self.assertIs(cli.build_run_item("easy", duration_min=35, required=True)["required"], True)

    def test_run_add_defaults_to_optional_and_required_is_opt_in(self):
        parse = cli.parser().parse_args
        self.assertIs(parse(["run", "add", "2026-12-08", "easy", "--duration-min", "35"]).required, False)
        self.assertIs(parse(["run", "add", "2026-12-08", "easy", "--duration-min", "35", "--required"]).required, True)
        self.assertIs(parse(["run", "add", "2026-12-08", "easy", "--duration-min", "35", "--optional"]).required, False)

    def test_ceiling_goes_with_a_duration_not_a_distance(self):
        item = cli.build_run_item("easy", duration_min=35, max_distance_m=7000)
        self.assertEqual(item, {"kind": "run", "type": "easy", "duration_min": 35, "max_distance_m": 7000, "required": False})
        with self.assertRaisesRegex(cli.CliError, "max-distance-m"):
            cli.build_run_item("easy", distance_m=5000, max_distance_m=7000)
        with self.assertRaises(cli.CliError):
            cli.build_run_item("easy", duration_min=35, max_distance_m=0)

    def test_needs_exactly_one_extent(self):
        for kw in ({}, {"duration_min": 30, "distance_m": 5000}):
            with self.subTest(kw), self.assertRaises(cli.CliError):
                cli.build_run_item("easy", **kw)

    def test_rejects_unknown_type_and_non_positive_extent(self):
        with self.assertRaises(cli.CliError):
            cli.build_run_item("sprint", duration_min=10)
        with self.assertRaises(cli.CliError):
            cli.build_run_item("easy", duration_min=0)


class MergeIntoDay(unittest.TestCase):
    def test_keeps_existing_items_and_appends(self):
        existing = [{"kind": "strength", "ref": "A"}, {"kind": "run", "id": "2026-12-01-z2-1", "type": "z2", "duration_min": 30}]
        new = cli.build_run_item("z2", duration_min=45)
        merged = cli.merge_run_into_day(existing, new, "2026-12-01")
        self.assertEqual(merged[:2], existing)
        self.assertEqual(merged[2]["id"], "2026-12-01-z2-2")
        self.assertNotIn("id", new)  # input untouched

    def test_empty_day(self):
        merged = cli.merge_run_into_day([], cli.build_run_item("easy", duration_min=20), "2026-12-02")
        self.assertEqual([m["id"] for m in merged], ["2026-12-02-easy-1"])

    def test_explicit_duplicate_id_is_rejected(self):
        existing = [{"kind": "run", "id": "mine", "type": "z2", "duration_min": 30}]
        with self.assertRaises(cli.CliError):
            cli.merge_run_into_day(existing, cli.build_run_item("z2", duration_min=30, item_id="mine"), "2026-12-01")

    def test_run_add_reads_the_day_then_replaces_it(self):
        day = {"date": "2026-12-01", "items": [{"kind": "cardio", "x": 1}]}  # unknown kinds pass through
        calls = []

        def fake(method, path, payload=None):
            calls.append((method, path, payload))
            return {"days": [day]} if method == "GET" else {"days": 1, "items": 2}

        args = cli.parser().parse_args(["run", "add", "2026-12-01", "tempo", "--duration-min", "40", "--hr", "150-165"])
        with mock.patch.object(cli, "request", fake):
            out = cli.run_add(args)
        self.assertEqual(calls[0][:2], ("GET", "/v1/agenda?from=2026-12-01&to=2026-12-01"))
        self.assertEqual(calls[1][:2], ("PUT", "/v1/agenda"))
        sent = calls[1][2]["days"]
        self.assertEqual(len(sent), 1)
        self.assertEqual(sent[0]["items"][0], {"kind": "cardio", "x": 1})
        self.assertEqual(sent[0]["items"][1]["type"], "tempo")
        self.assertEqual(out["items"], 2)

    def test_dry_run_does_not_write(self):
        calls = []

        def fake(method, path, payload=None):
            calls.append(method)
            return {"days": []}

        args = cli.parser().parse_args(["run", "add", "2026-12-01", "z2", "--duration-min", "40", "--dry-run"])
        with mock.patch.object(cli, "request", fake):
            out = cli.run_add(args)
        self.assertEqual(calls, ["GET"])
        self.assertTrue(out["dry_run"])


class Formatting(unittest.TestCase):
    def test_items_are_readable(self):
        run = {"kind": "run", "id": "r1", "type": "z2", "duration_min": 45, "required": True,
               "target": {"hr_bpm": [130, 145], "pace_s_per_km": [350, 370]}, "note": "calm"}
        self.assertEqual(cli.fmt_item(run), "run  z2  45 min  HR 130-145  pace 5:50-6:10/km  required  [r1]  - calm")
        self.assertEqual(cli.fmt_item({"kind": "strength", "ref": "next", "session": "B", "name": "Full body B"}),
                         "strength  next -> B (Full body B)")
        self.assertIn("cardio", cli.fmt_item({"kind": "cardio", "mins": 20}))
        easy = {"kind": "run", "id": "e", "type": "easy", "duration_min": 35, "max_distance_m": 7000, "required": True,
                "target": {"hr_bpm": [110, 150]}}
        self.assertEqual(cli.fmt_item(easy), "run  easy  35 min  max 7 km  HR 110-150  required  [e]")
        hiit = {"kind": "cardio", "id": "h", "modality": "indoor-bike", "name": "4 x 4 min", "required": False, "low_impact": True,
                "steps": [{"t": "warm", "dur_s": 600}, {"t": "work", "dur_s": 240, "reps": 4}]}
        self.assertEqual(cli.fmt_item(hiit), 'cardio  indoor-bike  "4 x 4 min"  2 steps  low impact  optional  [h]')
        yoga = {"kind": "cardio", "modality": "yoga", "duration_min": 30, "target": {"zone": 1}, "required": False}
        self.assertEqual(cli.fmt_item(yoga), "cardio  yoga  30 min  zone 1  optional")
        # an item with no flag is a bonus, as on the server
        self.assertEqual(cli.fmt_item({"kind": "run", "type": "easy", "duration_min": 20}), "run  easy  20 min  optional")
        self.assertEqual(cli.fmt_days([]), "(nothing planned)")

    def test_main_prints_text_without_json_quoting_and_never_the_token(self):
        out, err = io.StringIO(), io.StringIO()
        res = {"from": "2026-12-01", "to": "2026-12-15", "days": [{"date": "2026-12-01", "items": [{"kind": "strength", "ref": "A"}]}]}
        with mock.patch.dict(os.environ, {"WTFO_URL": "http://x", "WTFO_TOKEN": "s3cret-token"}), \
                mock.patch.object(cli, "request", lambda *a, **k: res), redirect_stdout(out), redirect_stderr(err):
            self.assertEqual(cli.main(["agenda", "show"]), 0)
        self.assertIn("2026-12-01\n  strength  A", out.getvalue())
        self.assertNotIn("s3cret-token", out.getvalue() + err.getvalue())

    def test_limits_and_history_are_readable(self):
        limits = {"limits": {"run_max_distance_m": {"value": 7000, "until": "2027-01-15", "note": "sandals", "set_at": "x", "active": True}}}
        with mock.patch.object(cli, "request", lambda *a, **k: limits):
            self.assertEqual(cli.limits_show(cli.parser().parse_args(["limits", "show"])),
                             "run-max-distance  7000 m  until 2027-01-15  (active)  - sandals")
            self.assertEqual(cli.limits_show(cli.parser().parse_args(["limits", "show", "--json"])), limits)
        ended = {"limits": {"run_max_distance_m": {"value": 7000, "until": "2026-01-01", "note": None, "active": False}}}
        with mock.patch.object(cli, "request", lambda *a, **k: ended):
            self.assertEqual(cli.limits_show(cli.parser().parse_args(["limits", "show"])), "run-max-distance  7000 m  until 2026-01-01  (ended)")
        with mock.patch.object(cli, "request", lambda *a, **k: {"limits": {}}):
            self.assertEqual(cli.limits_show(cli.parser().parse_args(["limits", "show"])), "(no limit)")
        hist = {"from": "2026-12-02", "to": "2026-12-16", "versions": [
            {"id": 3, "date": "2026-12-05", "replaced_at": "2026-12-02T08:00:00.000Z", "items": [{"kind": "strength", "ref": "A"}]}]}
        with mock.patch.object(cli, "request", lambda *a, **k: hist):
            text = cli.agenda_history(cli.parser().parse_args(["agenda", "history"]))
        self.assertIn("2026-12-05  replaced 2026-12-02T08:00:00.000Z  (version 3, 1 items)\n  strength  A", text)
        with mock.patch.object(cli, "request", lambda *a, **k: {"from": "a", "to": "b", "versions": []}):
            self.assertIn("(no replaced day)", cli.agenda_history(cli.parser().parse_args(["agenda", "history"])))

    def test_limits_set_sends_exactly_the_value_the_owner_typed(self):
        calls = []
        with mock.patch.object(cli, "request", lambda m, path, payload=None: calls.append((m, path, payload)) or {"ok": 1}):
            cli.limits_set(cli.parser().parse_args(["limits", "set", "run-max-distance", "--meters", "8000", "--until", "2027-02-01", "--note", "feet ok"]))
        self.assertEqual(calls, [("PUT", "/v1/limits/run_max_distance_m", {"value": 8000, "until": "2027-02-01", "note": "feet ok"})])

    def test_limits_set_checks_before_sending_and_needs_every_argument(self):
        with mock.patch.object(cli, "request", side_effect=AssertionError("must not send")):
            for argv in (["--meters", "0", "--until", "2027-02-01"], ["--meters", "8000", "--until", "2027-02-30"]):
                with self.subTest(argv), self.assertRaises(cli.CliError):
                    cli.limits_set(cli.parser().parse_args(["limits", "set", "run-max-distance", *argv]))
            for argv in (["limits", "set", "run-max-distance", "--meters", "8000"], ["limits", "set", "run-max-distance", "--until", "2027-02-01"],
                         ["limits", "set", "--meters", "8000", "--until", "2027-02-01"], ["limits", "set", "swim-max", "--meters", "1", "--until", "2027-02-01"]):
                with self.subTest(argv), self.assertRaises(SystemExit), redirect_stderr(io.StringIO()):
                    cli.parser().parse_args(argv)

    def test_agenda_push_has_no_way_to_carry_a_limit(self):
        # `agenda push` forwards the file it is given: no flag of it sets or changes a limit
        for flag in (["--meters", "9000"], ["--until", "2027-02-01"], ["--limit", "9000"]):
            with self.subTest(flag), self.assertRaises(SystemExit), redirect_stderr(io.StringIO()):
                cli.parser().parse_args(["agenda", "push", "plan.json", *flag])

    def test_push_refuses_a_terminal_stdin_instead_of_hanging(self):
        with mock.patch.object(sys, "stdin", mock.Mock(isatty=lambda: True)):
            with self.assertRaises(cli.CliError):
                cli.agenda_push(cli.parser().parse_args(["agenda", "push"]))

    def test_push_checks_shape_before_sending(self):
        for raw in ("nope", "[]", '{"days": []}', '{"days": [{"date": "2026-02-30", "items": []}]}', '{"days": [{"date": "2026-12-01"}]}'):
            with self.subTest(raw), mock.patch.object(sys, "stdin", io.StringIO(raw)), \
                    mock.patch.object(cli, "request", side_effect=AssertionError("must not send")):
                with self.assertRaises(cli.CliError):
                    cli.agenda_push(cli.parser().parse_args(["agenda", "push", "-"]))


class StubServer:
    """A tiny local HTTP server that records the headers of every request and answers with a fixed reply."""

    def __init__(self, status=200, body=b"{}", content_type="application/json", location=None):
        self.seen = []
        outer = self

        class Handler(BaseHTTPRequestHandler):
            def _answer(self):
                outer.seen.append({"method": self.command, "path": self.path, "headers": {k.lower(): v for k, v in self.headers.items()}})
                length = int(self.headers.get("Content-Length") or 0)
                if length:
                    self.rfile.read(length)
                self.send_response(status)
                self.send_header("Content-Type", content_type)
                if location:
                    self.send_header("Location", location)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            do_GET = do_PUT = do_POST = _answer

            def log_message(self, *args):
                pass

        self.httpd = HTTPServer(("127.0.0.1", 0), Handler)
        self.url = f"http://127.0.0.1:{self.httpd.server_port}"
        # close() waits for the next poll, 0.5 s by default
        threading.Thread(target=self.httpd.serve_forever, args=(0.02,), daemon=True).start()

    def close(self):
        self.httpd.shutdown()
        self.httpd.server_close()


NO_ACCESS = {"WTFO_CF_ACCESS_CLIENT_ID": "", "WTFO_CF_ACCESS_CLIENT_SECRET": "", "WTFO_SECRETS_FILE": "/nonexistent"}
ACCESS = {"WTFO_CF_ACCESS_CLIENT_ID": "abc123.access", "WTFO_CF_ACCESS_CLIENT_SECRET": "very-secret-service-token"}


class CloudflareAccessHeaders(unittest.TestCase):
    """The API sits behind Cloudflare Access: the CLI sends the service token when it has one (no server needed)."""

    server = None

    def tearDown(self):
        if self.server:
            self.server.close()

    def run_cli(self, env, *args, body=b'{"version": 1}', status=200, content_type="application/json"):
        self.server = StubServer(status, body, content_type)
        env = {"WTFO_URL": self.server.url, "WTFO_TOKEN": "agent-bearer", **env}
        return wtfo(*args, env=env)

    def test_both_headers_are_sent_on_every_request(self):
        code, _, err = self.run_cli(ACCESS, "plan", "show")
        self.assertEqual(code, 0, err)
        headers = self.server.seen[0]["headers"]
        self.assertEqual(headers["cf-access-client-id"], "abc123.access")
        self.assertEqual(headers["cf-access-client-secret"], "very-secret-service-token")
        self.assertEqual(headers["authorization"], "Bearer agent-bearer")

    def test_writes_carry_them_too(self):
        self.server = StubServer(200, b'{"days": 1, "items": 1}')
        agenda = '{"days": [{"date": "2026-12-03", "items": [{"kind": "strength", "ref": "A"}]}]}'
        code, _, err = wtfo("agenda", "push", stdin=agenda, env={"WTFO_URL": self.server.url, "WTFO_TOKEN": "t", **ACCESS})
        self.assertEqual(code, 0, err)
        self.assertEqual(self.server.seen[0]["method"], "PUT")
        self.assertEqual(self.server.seen[0]["headers"]["cf-access-client-id"], "abc123.access")

    def test_nothing_extra_is_sent_without_a_service_token(self):
        code, _, err = self.run_cli(NO_ACCESS, "plan", "show")
        self.assertEqual(code, 0, err)
        headers = set(self.server.seen[0]["headers"])
        self.assertNotIn("cf-access-client-id", headers)
        self.assertNotIn("cf-access-client-secret", headers)

    def test_only_one_half_is_a_clear_error_and_nothing_is_sent(self):
        env = {**NO_ACCESS, "WTFO_CF_ACCESS_CLIENT_ID": "abc123.access"}
        code, out, err = self.run_cli(env, "plan", "show")
        self.assertEqual(code, 1)
        self.assertIn("needs both", err)
        self.assertEqual(self.server.seen, [])
        self.assertNotIn("abc123.access", out + err)

    def test_secret_never_printed_even_when_access_rejects_the_call(self):
        code, out, err = self.run_cli(ACCESS, "plan", "show", status=403, body=b"<html>Access denied</html>",
                                      content_type="text/html")
        self.assertEqual(code, 1)
        self.assertIn("HTTP 403", err)
        for text in (out, err):
            self.assertNotIn("very-secret-service-token", text)
            self.assertNotIn("abc123.access", text)
            self.assertNotIn("agent-bearer", text)

    def test_blocked_without_a_token_hints_at_the_missing_service_token(self):
        code, _, err = self.run_cli(NO_ACCESS, "plan", "show", status=403, body=b"<html>Access denied</html>",
                                    content_type="text/html")
        self.assertEqual(code, 1)
        self.assertIn("WTFO_CF_ACCESS_CLIENT_ID", err)

    def run_redirected(self, status, env, *args, stdin=None):
        """The CLI against a server that redirects to a login page, as Access does without a service token: a 302 to
        /cdn-cgi/access/login/<host> on the team's domain (seen on the deployed API; Cloudflare's own client,
        cloudflared, recognises it by that status and path). Here the login page is a second local server, which
        records whatever reaches it."""
        login = StubServer(200, b"<html><title>Sign in - Cloudflare Access</title></html>", "text/html")
        self.addCleanup(login.close)
        front = StubServer(status, b"", "text/html",
                           f"{login.url}/cdn-cgi/access/login/wtfo.example.workers.dev?kid=aud&redirect_url=%2Fv1%2Fplan")
        self.addCleanup(front.close)
        res = wtfo(*args, stdin=stdin, env={"WTFO_URL": front.url, "WTFO_TOKEN": "agent-bearer", **env})
        self.assertEqual(len(front.seen), 1)
        return res, login

    def test_the_access_login_redirect_says_what_to_set(self):
        # Bug: Access's 302 ended in a JSONDecodeError traceback on a read, and in an empty "HTTP 302: " on a write.
        agenda = '{"days": [{"date": "2026-12-03", "items": [{"kind": "strength", "ref": "A"}]}]}'
        for args, stdin in ((("plan", "show"), None), (("agenda", "push"), agenda)):
            with self.subTest(args):
                (code, _, err), login = self.run_redirected(302, NO_ACCESS, *args, stdin=stdin)
                self.assertEqual(code, 1)
                self.assertIn("HTTP 302: blocked before the API", err)
                self.assertIn(f"redirected to {login.url}/cdn-cgi/access/login/wtfo.example.workers.dev, not followed", err)
                self.assertIn("set WTFO_CF_ACCESS_CLIENT_ID and WTFO_CF_ACCESS_CLIENT_SECRET", err)
                self.assertNotIn("Traceback", err)

    def test_no_redirect_takes_the_credentials_to_another_server(self):
        # Bug: urllib followed the redirect and resent the bearer token, and the Access pair when it is set.
        for status in (301, 302, 303, 307, 308):
            with self.subTest(status):
                (code, _, err), login = self.run_redirected(status, ACCESS, "plan", "show")
                self.assertEqual(login.seen, [])
                self.assertEqual(code, 1)
                self.assertIn(f"HTTP {status}: blocked before the API", err)

    def test_whitespace_around_a_setting_is_dropped(self):
        # Bug: a token ending in a line break, as a pasted one often does, exited 1 with the token in a traceback.
        server = StubServer()
        self.addCleanup(server.close)
        env = {"WTFO_URL": server.url, "WTFO_TOKEN": "agent-bearer", **ACCESS}
        for name in env:
            with self.subTest(name):
                code, _, err = wtfo("plan", "show", env={**env, name: f" {env[name]}\r\n"})
                self.assertEqual(code, 0, err)
                self.assertEqual(server.seen[-1]["path"], "/v1/plan")
                headers = server.seen[-1]["headers"]
                self.assertEqual(headers["authorization"], "Bearer agent-bearer")
                self.assertEqual(headers["cf-access-client-id"], "abc123.access")
                self.assertEqual(headers["cf-access-client-secret"], "very-secret-service-token")

    def test_a_setting_that_cannot_be_a_header_is_refused_by_name_only(self):
        # Bug: http.client quoted the whole value in its error for a line break, and one character of it for a
        # non-ASCII one. It sent the others (escape, a line break and a space) as they were.
        server = StubServer()
        self.addCleanup(server.close)
        env = {"WTFO_URL": server.url, "WTFO_TOKEN": "agent-bearer", **ACCESS}
        for name in ("WTFO_TOKEN", "WTFO_CF_ACCESS_CLIENT_ID", "WTFO_CF_ACCESS_CLIENT_SECRET"):
            for char in ("\n", "\n ", "\r", "\x1b", "\u2026"):
                with self.subTest(name, char=char):
                    code, out, err = wtfo("plan", "show", env={**env, name: f"first-half{char}second-half"})
                    self.assertEqual(code, 1)
                    self.assertIn(f"wtfo: {name} contains a control or non-ASCII character", err)
                    for secret in ("first-half", "second-half", "u2026", "Traceback"):
                        self.assertNotIn(secret, out + err)
        self.assertEqual(server.seen, [])

    def test_the_secrets_file_follows_the_same_two_rules(self):
        # Same bug, with the values of secrets/wtfo.enc.yaml.
        secrets = {"url": "http://u\n", "agent_token": "agent-bearer\n", "cf_access_client_id": "abc123.access\n",
                   "cf_access_client_secret": "very-secret-service-token\n"}
        with mock.patch.dict(os.environ, {**NO_ACCESS, "WTFO_URL": "", "WTFO_TOKEN": ""}):
            with mock.patch.object(cli, "sops_values", return_value=secrets):
                self.assertEqual(cli.config(), ("http://u", "agent-bearer",
                                                {"CF-Access-Client-Id": "abc123.access",
                                                 "CF-Access-Client-Secret": "very-secret-service-token"}))
            for key in ("agent_token", "cf_access_client_id", "cf_access_client_secret"):
                err = io.StringIO()
                with self.subTest(key), redirect_stderr(err), \
                        mock.patch.object(cli, "sops_values", return_value={**secrets, key: "first-half\nsecond-half"}):
                    self.assertEqual(cli.main(["plan", "show"]), 1)
                    self.assertIn(f"wtfo: {key} in wtfo.enc.yaml contains a control", err.getvalue())
                    self.assertNotIn("half", err.getvalue())

    def test_an_answer_that_repeats_the_credentials_is_printed_without_them(self):
        # Intent: no error output contains the token or the Access pair, even when a proxy's error repeats the headers.
        sent = "Bearer agent-bearer abc123.access very-secret-service-token"
        for what, status, body, location in (
                ("the API's JSON error", 400, json.dumps({"error": f"bad request: {sent}"}), None),
                ("an error page", 502, f"<html>{sent}</html>", None),
                ("a page cut at 200 characters, inside the token", 502, "x" * 185 + sent, None),
                ("a redirect", 302, "", f"http://127.0.0.1/{sent.replace(' ', '/')}")):
            with self.subTest(what):
                server = StubServer(status, body.encode(), location=location)
                self.addCleanup(server.close)
                code, out, err = wtfo("plan", "show", env={"WTFO_URL": server.url, "WTFO_TOKEN": "agent-bearer", **ACCESS})
                self.assertEqual(code, 1)
                self.assertIn(f"HTTP {status}: ", err)
                self.assertIn("[hidden]", err)
                for secret in ("agent-b", "abc123", "very-secret"):
                    self.assertNotIn(secret, out + err)

    def test_the_api_own_403_keeps_its_message(self):
        code, _, err = self.run_cli(NO_ACCESS, "plan", "show", status=403, body=b'{"error": "forbidden"}')
        self.assertEqual(code, 1)
        self.assertIn("forbidden", err)
        self.assertNotIn("Cloudflare", err)

    def test_dry_run_prints_no_credentials(self):
        code, out, err = wtfo("plan", "push", "--dry-run", env={"WTFO_URL": "http://x", "WTFO_TOKEN": "agent-bearer", **ACCESS})
        self.assertEqual(code, 0, err)
        self.assertNotIn("very-secret-service-token", out + err)

    def test_plan_push_says_which_profile_it_sends(self):
        # A shell without mise falls back to the starter: the result must name the profile so nobody pushes the wrong one.
        for name in ("author", "starter"):
            code, out, err = wtfo("plan", "push", "--dry-run", env={"WTFO_PROFILE": name})
            self.assertEqual(code, 0, err)
            self.assertEqual(json.loads(out)["profile"], name)

    def test_config_reads_the_encrypted_file_when_the_environment_is_empty(self):
        secrets = {"url": "https://wtfo.example/", "agent_token": "tok", "cf_access_client_id": "id.access",
                   "cf_access_client_secret": "sec"}
        with mock.patch.dict(os.environ, {"WTFO_URL": "", "WTFO_TOKEN": "", "WTFO_CF_ACCESS_CLIENT_ID": "",
                                          "WTFO_CF_ACCESS_CLIENT_SECRET": ""}), \
                mock.patch.object(cli, "sops_values", return_value=secrets):
            url, token, access = cli.config()
        self.assertEqual((url, token), ("https://wtfo.example", "tok"))
        self.assertEqual(access, {"CF-Access-Client-Id": "id.access", "CF-Access-Client-Secret": "sec"})

    def test_environment_wins_over_the_file(self):
        secrets = {"url": "https://file", "agent_token": "file-tok", "cf_access_client_id": "file-id",
                   "cf_access_client_secret": "file-sec"}
        env = {"WTFO_URL": "http://env", "WTFO_TOKEN": "env-tok", **ACCESS}
        with mock.patch.dict(os.environ, env), mock.patch.object(cli, "sops_values", return_value=secrets):
            self.assertEqual(cli.config(), ("http://env", "env-tok",
                                            {"CF-Access-Client-Id": "abc123.access",
                                             "CF-Access-Client-Secret": "very-secret-service-token"}))

    def test_a_missing_service_token_in_the_file_is_fine(self):
        with mock.patch.dict(os.environ, {"WTFO_URL": "", "WTFO_TOKEN": "", "WTFO_CF_ACCESS_CLIENT_ID": "",
                                          "WTFO_CF_ACCESS_CLIENT_SECRET": ""}), \
                mock.patch.object(cli, "sops_values", return_value={"url": "http://u", "agent_token": "t"}):
            self.assertEqual(cli.config(), ("http://u", "t", {}))

    def test_an_unreadable_file_does_not_break_a_call_whose_url_and_token_come_from_the_environment(self):
        with mock.patch.dict(os.environ, {"WTFO_URL": "http://u", "WTFO_TOKEN": "t", "WTFO_CF_ACCESS_CLIENT_ID": "",
                                          "WTFO_CF_ACCESS_CLIENT_SECRET": ""}), \
                mock.patch.object(cli, "SECRETS", Path(__file__)), \
                mock.patch.object(cli, "sops_values", side_effect=cli.CliError("cannot decrypt")):
            self.assertEqual(cli.config(), ("http://u", "t", {}))


@unittest.skipUnless(URL and WATCH_TOKEN, "needs a running backend (backend/e2e.sh)")
class EndToEnd(unittest.TestCase):
    def test_1_plan_push_then_show(self):
        pushed = ok("plan", "push", "--note", "e2e")
        self.assertEqual([s["id"] for s in pushed["sessions"]], ["A", "B", "C", "S1", "S2"])
        shown = ok("plan", "show")
        self.assertEqual(shown["version"], pushed["version"])
        self.assertEqual(shown["note"], "e2e")
        session = ok("session", "A")
        self.assertEqual(len(session["steps"]), 49)
        self.assertEqual(ok("plan", "source")["source"]["program"], "fullbody_abc_v2")

    def test_2_watch_upload_shows_in_context(self):
        now = int(time.time())
        record = {"id": "A", "start": now - 3600, "dur": 2900,
                  "sets": [{"k": "A.squat", "r": 8, "rd": 1, "w": 80.0}, {"k": "A.squat", "r": 7, "rd": 2, "w": 80.0}]}
        self.assertEqual(watch_upload(record), 201)
        self.assertEqual(watch_upload(record), 200)  # resend after a flaky sync: no duplicate

        ctx = ok("context", "--days", "7")
        self.assertEqual(ctx["next_session"], "B")
        mine = [w for w in ctx["workouts"] if w["session"] == "A"]
        self.assertEqual(len(mine), 1)
        self.assertEqual([s["reps"] for s in mine[0]["sets"]], [8, 7])

        squat = [e for e in ok("exercises")["exercises"] if e["exercise"] == "A.squat"][0]
        self.assertEqual(squat["name"], "Squat")
        self.assertEqual(squat["last_weight"], 80)

    def test_3_health_roundtrip_from_stdin(self):
        ok("health", "set", "2026-11-26", stdin='{"hrv": 61, "sleep_h": 7.1}')
        got = ok("health", "get", "--since", "2026-11-26")["health"]
        self.assertIn({"date": "2026-11-26", "hrv": 61, "sleep_h": 7.1}, got)

    def test_4_errors_are_reported(self):
        code, _, err = wtfo("context", env={"WTFO_TOKEN": "wrong"})
        self.assertEqual(code, 1)
        self.assertIn("HTTP 401", err)
        code, _, err = wtfo("workouts", "--since", "last-week")
        self.assertEqual(code, 1)
        self.assertIn("since must be YYYY-MM-DD", err)
        code, _, err = wtfo("health", "set", "2026-11-26", stdin="not json")
        self.assertEqual(code, 1)
        self.assertIn("must be JSON", err)

    def test_5_watch_token_cannot_change_the_plan(self):
        code, _, err = wtfo("plan", "push", env={"WTFO_TOKEN": WATCH_TOKEN})
        self.assertEqual(code, 1)
        self.assertIn("HTTP 403", err)

    def test_6_agenda_push_run_add_and_today(self):
        day = in_days(server_today(), 2)
        agenda = {"days": [{"date": day, "items": [{"kind": "strength", "ref": "A", "note": "legs first"}]}]}
        self.assertEqual(ok("agenda", "push", stdin=json.dumps(agenda)), {"days": 1, "items": 1})
        # run shorthand adds to the day without wiping the strength item; the 7 km limit wants a ceiling on each run
        added = ok("run", "add", day, "z2", "--duration-min", "45", "--max-distance-m", "7000", "--hr", "130-145",
                   "--pace", "6:10-5:50", "--note", "calm", "--optional")
        self.assertEqual(added["items"], 2)
        self.assertEqual(added["added"]["target"], {"hr_bpm": [130, 145], "pace_s_per_km": [350, 370]})
        ok("run", "add", day, "long", "--distance-m", "6000")
        ok("run", "add", day, "easy", "--duration-min", "35", "--max-distance-m", "7000", "--required")

        today = ok("agenda", "today", "--date", day, "--json")
        self.assertEqual([i["kind"] for i in today["items"]], ["strength", "run", "run", "run"])
        self.assertEqual(today["items"][0]["session"], "A")
        # a run is a bonus unless asked for: only --required makes one foundation
        self.assertEqual([i.get("required") for i in today["items"]], [None, False, False, True])
        self.assertEqual(today["items"][2]["distance_m"], 6000)
        self.assertEqual(len({i["id"] for i in today["items"] if i["kind"] == "run"}), 3)

        shown = ok("agenda", "show", "--from", day, "--to", day, "--json")
        self.assertEqual(shown["days"][0]["items"], [{k: v for k, v in i.items() if k not in ("session", "name")}
                                                      for i in today["items"]])
        code, out, _ = wtfo("agenda", "show", "--from", day, "--to", day)
        self.assertEqual(code, 0)
        self.assertIn("run  z2  45 min  max 7 km  HR 130-145  pace 5:50-6:10/km  optional", out)
        self.assertIn("run  easy  35 min  max 7 km  required", out)
        code, out, _ = wtfo("agenda", "today", "--date", day)
        self.assertEqual(code, 0)
        self.assertIn("strength  A (", out)

        # default "today" is resolved by the server and works without a date
        self.assertEqual(wtfo("agenda", "today")[0], 0)

    def test_8_the_endurance_agenda_file_is_accepted_by_agenda_push(self):
        path = Path(__file__).resolve().parent.parent / "profiles" / "author" / "agendas" / "agenda_2026-12-07.json"
        agenda = json.loads(path.read_text())
        items = sum(len(d["items"]) for d in agenda["days"])
        # The file is dated (4 weeks from Monday 2026-12-07) and the server refuses days before today: move it by
        # whole weeks, so the weekdays stay, when its first Monday is behind us. Item ids keep their original dates.
        first = datetime.date.fromisoformat(agenda["days"][0]["date"])
        behind = (datetime.date.fromisoformat(server_today()) - first).days
        shift = max(0, -(-behind // 7)) * 7
        agenda = {"days": [{**d, "date": in_days(d["date"], shift)} for d in agenda["days"]]}
        self.assertEqual(ok("agenda", "push", stdin=json.dumps(agenda)), {"days": 28, "items": items})
        start, end = agenda["days"][0]["date"], agenda["days"][-1]["date"]
        shown = ok("agenda", "show", "--from", start, "--to", end, "--json")
        self.assertEqual(shown["days"], agenda["days"])
        code, out, _ = wtfo("agenda", "show", "--from", in_days(start, 1), "--to", in_days(start, 7))
        self.assertEqual(code, 0)
        self.assertIn("run  easy  35 min  max 7 km  HR 110-150  required  [2026-12-08-easy-run]", out)
        self.assertIn("cardio  indoor-bike", out)
        self.assertIn("cardio  bike  \"Velo long facile\"", out)
        self.assertIn("optional", out)

    def test_9_the_watch_sync_sequence(self):
        """What the watch app does on start and after a session, in the same order and with its own token."""
        day = server_today()  # the server refuses days before today, so a fixed date rots
        agenda = {"days": [{"date": day, "items": [
            {"kind": "strength", "ref": "next"},
            {"kind": "run", "type": "z2", "duration_min": 45, "max_distance_m": 7000, "target": {"hr_bpm": [130, 145]}},
        ]}]}
        ok("agenda", "push", stdin=json.dumps(agenda))

        # 1. GET /v1/plan: version, rotation, session ids and names
        status, plan = watch_call("GET", "/v1/plan")
        self.assertEqual(status, 200)
        ids = [s["id"] for s in plan["sessions"]]
        self.assertIsInstance(plan["version"], int)
        self.assertTrue(plan["rotation"] and set(plan["rotation"]) <= set(ids))
        self.assertTrue(all(isinstance(s["name"], str) for s in plan["sessions"]))

        # 2. GET /v1/plan/sessions/<id>: what the watch stores in chunks (limits of watch/source/Program.mc)
        for sid in ids:
            status, session = watch_call("GET", f"/v1/plan/sessions/{sid}")
            self.assertEqual(status, 200)
            self.assertIsInstance(session["name"], str)
            self.assertTrue(session["steps"])
            self.assertLessEqual(len(session["steps"]), 12 * 16)
            self.assertLessEqual(len(session["ex"]), 6 * 16)
            self.assertLess(len(json.dumps(session, ensure_ascii=False, separators=(",", ":")).encode()), 8000, sid)
            self.assertRegex(sid, r"^[A-Za-z0-9_-]{1,16}$")

        # 3. POST /v1/workouts for the sessions done: idempotent, so a lost answer can be retried
        now = int(time.time())
        record = {"id": plan["rotation"][0], "start": now - 7200, "dur": 3100, "plan_version": plan["version"],
                  "sets": [{"k": "A.squat", "r": 8, "rd": 1, "w": 82.5}, {"k": "A.squat", "r": 7, "rd": 2, "w": None}]}
        self.assertEqual(watch_call("POST", "/v1/workouts", record)[0], 201)
        status, again = watch_call("POST", "/v1/workouts", record)
        self.assertEqual((status, again["duplicate"]), (200, True))
        ctx = ok("context", "--days", "7")
        mine = [w for w in ctx["workouts"] if w["plan_version"] == plan["version"]]
        self.assertTrue(any(len(w["sets"]) == 2 and w["sets"][1]["weight"] is None for w in mine))

        # 4. GET /v1/today?date=<local date>: the strength session resolved, the run with its HR band and cap
        status, today = watch_call("GET", f"/v1/today?date={day}")
        self.assertEqual(status, 200)
        self.assertEqual(today["date"], day)
        strength, run = today["items"]
        self.assertIn(strength["session"], ids)
        self.assertEqual((run["kind"], run["type"], run["duration_min"], run["max_distance_m"]), ("run", "z2", 45, 7000))
        self.assertEqual(run["target"]["hr_bpm"], [130, 145])

        # then, the day holding a run, its workout file, which is not JSON
        req = urllib.request.Request(f"{URL}/v1/today/run.fit?date={day}", headers={"Authorization": f"Bearer {WATCH_TOKEN}"})
        with urllib.request.urlopen(req) as res:
            self.assertEqual((res.status, res.headers["content-type"]), (200, "application/vnd.ant.fit"))

        # 5. the copy of the loads: derived from the sessions until the watch sends one, then read back as sent
        status, derived = watch_call("GET", "/v1/loads")
        self.assertEqual((status, derived["id"]), (200, None))
        # test_2's session, at 80 kg, started after the one posted above: the latest session done wins
        self.assertEqual(derived["x"]["A.squat"]["w"], 80)
        copy = {"rot": 1, "x": {"A.squat": {"w": 85.0, "l": [8, 7], "lw": 82.5, "p": False}}}
        status, stored = watch_call("POST", "/v1/loads", copy)
        self.assertEqual(status, 201)
        status, back = watch_call("GET", f"/v1/loads?id={stored['id']}&offset=0")
        self.assertEqual((status, back), (200, {"id": stored["id"], "rot": 1, "x": copy["x"], "next": None}))

        # the watch token reads the plan and its own loads and posts what it did, nothing else
        self.assertEqual(watch_call("GET", "/v1/agenda")[0], 403)
        self.assertEqual(watch_call("GET", "/v1/plan", token="nope")[0], 401)

    def test_7_agenda_errors_exit_non_zero(self):
        day = in_days(server_today(), 1)
        code, _, err = wtfo("run", "add", day, "z2", "--duration-min", "30", "--pace", "fast")
        self.assertEqual(code, 1)
        self.assertIn("pace", err)
        code, _, err = wtfo("agenda", "push", stdin=json.dumps({"days": [{"date": day, "items": [{"kind": "swim"}]}]}))
        self.assertEqual(code, 1)
        self.assertIn("HTTP 400", err)
        code, _, err = wtfo("agenda", "show", "--from", "soon")
        self.assertEqual(code, 1)
        self.assertIn("YYYY-MM-DD", err)

    def test_90_limits_show_the_7_km_limit_that_ships_with_the_server(self):
        shown = ok("limits", "show", "--json")["limits"]["run_max_distance_m"]
        self.assertEqual((shown["value"], shown["until"]), (7000, "2027-01-15"))
        code, out, _ = wtfo("limits", "show")
        self.assertEqual(code, 0)
        self.assertIn("run-max-distance  7000 m  until 2027-01-15", out)
        self.assertEqual(ok("context")["limits"]["run_max_distance_m"]["value"], 7000)

    def test_91_the_server_refuses_a_run_beyond_the_limit_until_the_owner_changes_it(self):
        today = server_today()
        day = in_days(today, 3)
        # pin the limit to the e2e's own clock, so this test does not depend on the date it runs on
        set_ = ok("limits", "set", "run-max-distance", "--meters", "7000", "--until", in_days(today, 60), "--note", "e2e")
        self.assertEqual((set_["value"], set_["until"], set_["previous"]["value"]), (7000, in_days(today, 60), 7000))

        code, _, err = wtfo("run", "add", day, "z2", "--duration-min", "45")
        self.assertEqual(code, 1)
        self.assertIn("HTTP 400", err)
        self.assertIn("no distance ceiling", err)
        code, _, err = wtfo("run", "add", day, "z2", "--duration-min", "45", "--max-distance-m", "8000")
        self.assertEqual(code, 1)
        self.assertIn("beyond the run limit of 7000 m until", err)
        code, _, err = wtfo("run", "add", day, "long", "--distance-m", "12000")
        self.assertEqual(code, 1)
        self.assertIn("12000 m", err)
        self.assertEqual(wtfo("run", "add", day, "z2", "--duration-min", "45", "--max-distance-m", "7000")[0], 0)

        # the owner's explicit command is what moves it, and it is on the record
        ok("limits", "set", "run-max-distance", "--meters", "9000", "--until", in_days(today, 60))
        self.assertEqual(wtfo("run", "add", day, "easy", "--duration-min", "50", "--max-distance-m", "9000")[0], 0)
        history = ok("limits", "show", "--json")["history"]
        self.assertEqual([h["value"] for h in history][:2], [9000, 7000])
        code, _, err = wtfo("limits", "set", "run-max-distance", "--meters", "0", "--until", in_days(today, 60))
        self.assertEqual(code, 1)
        self.assertIn("--meters", err)

    def test_92_a_replaced_day_is_kept_and_read_back(self):
        day = in_days(server_today(), 200)   # beyond the endurance file other tests pushed
        first = {"days": [{"date": day, "items": [{"kind": "strength", "ref": "A"}]}]}
        second = {"days": [{"date": day, "items": [{"kind": "cardio", "modality": "yoga", "id": "yoga", "duration_min": 30, "required": False}]}]}
        ok("agenda", "push", stdin=json.dumps(first))
        ok("agenda", "push", stdin=json.dumps(second))
        ok("agenda", "push", stdin=json.dumps(second))   # the same plan again is not a change
        hist = ok("agenda", "history", "--from", day, "--to", day, "--json")
        self.assertEqual([v["items"] for v in hist["versions"]], [first["days"][0]["items"]])
        code, out, _ = wtfo("agenda", "history", "--from", day, "--to", day)
        self.assertEqual(code, 0)
        self.assertIn(f"{day}  replaced ", out)
        self.assertIn("  strength  A", out)
        # putting the version back is a plain push of its items
        ok("agenda", "push", stdin=json.dumps({"days": [{"date": day, "items": hist["versions"][0]["items"]}]}))
        self.assertEqual(ok("agenda", "show", "--from", day, "--to", day, "--json")["days"][0]["items"], first["days"][0]["items"])

    def test_93_past_days_are_refused(self):
        past = in_days(server_today(), -1)
        code, _, err = wtfo("agenda", "push", stdin=json.dumps({"days": [{"date": past, "items": []}]}))
        self.assertEqual(code, 1)
        self.assertIn("HTTP 400", err)
        self.assertIn(f"{past} is before today", err)
        code, _, err = wtfo("run", "add", past, "easy", "--duration-min", "30", "--max-distance-m", "5000")
        self.assertEqual(code, 1)
        self.assertIn("before today", err)

if __name__ == "__main__":
    unittest.main()
