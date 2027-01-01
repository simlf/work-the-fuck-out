import { Hono } from "hono";
import type { Context, Next } from "hono";
import { workoutFile, type RunItem } from "./fit";
import { BadLoads, deriveLoads, page, parseLoads, sameLoads, type DoneSession, type Entry, type Loads } from "./loads";
import { recap, type CompiledSession } from "./recap";
import { runRecap, type Lap } from "./run-recap";

export interface Env {
  DB: D1Database;
  AGENT_TOKEN: string;
  WATCH_TOKEN: string;
  // IANA zone of the user's calendar days (the profile's timezone setting, a wrangler var). Default Europe/Paris.
  TIMEZONE?: string;
}

type Role = "agent" | "watch";
type App = { Bindings: Env; Variables: { role: Role } };

class BadRequest extends Error {}

const app = new Hono<App>();

// A deployment serves one user, so the zone is configured once per isolate from the TIMEZONE var, before any route.
app.use("*", async (c, next) => {
  useTimezone(c.env.TIMEZONE);
  await next();
});

app.onError((err, c) => {
  if (err instanceof BadRequest || err instanceof BadLoads) {
    return c.json({ error: err.message }, 400);
  }
  console.error(err);
  return c.json({ error: "internal error" }, 500);
});

app.get("/health", (c) => c.json({ ok: true }));

// ---- auth ------------------------------------------------------------------
// Two bearer tokens: the agent token can do everything, the watch token only
// reads the plan and today's agenda, uploads what was done and keeps the copy of its loads.

function timingSafeEqual(a: string, b: string): boolean {
  if (!a || !b || a.length !== b.length) {
    return false;
  }
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

function allow(...roles: Role[]) {
  return async (c: Context<App>, next: Next) => {
    const header = c.req.header("Authorization") ?? "";
    const token = header.startsWith("Bearer ") ? header.slice(7) : "";
    let role: Role | null = null;
    if (timingSafeEqual(token, c.env.AGENT_TOKEN)) {
      role = "agent";
    } else if (timingSafeEqual(token, c.env.WATCH_TOKEN)) {
      role = "watch";
    }
    if (role === null) {
      return c.json({ error: "unauthorized" }, 401);
    }
    if (!roles.includes(role)) {
      return c.json({ error: "forbidden" }, 403);
    }
    c.set("role", role);
    await next();
  };
}

const AGENT = allow("agent");
const ANY = allow("agent", "watch");

// ---- validation helpers ------------------------------------------------------

async function body(c: Context<App>): Promise<Record<string, unknown>> {
  let data: unknown;
  try {
    data = await c.req.json();
  } catch {
    throw new BadRequest("body must be JSON");
  }
  if (typeof data !== "object" || data === null || Array.isArray(data)) {
    throw new BadRequest("body must be a JSON object");
  }
  return data as Record<string, unknown>;
}

function isObject(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

function int(v: unknown, field: string, min = 0, max = Infinity): number {
  if (typeof v !== "number" || !Number.isInteger(v) || v < min || v > max) {
    throw new BadRequest(max === Infinity ? `${field} must be an integer >= ${min}` : `${field} must be an integer in ${min}..${max}`);
  }
  return v;
}

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

function dateParam(v: string | undefined, field: string): string | null {
  if (v === undefined) {
    return null;
  }
  if (!DATE_RE.test(v)) {
    throw new BadRequest(`${field} must be YYYY-MM-DD`);
  }
  return v;
}

const nowIso = () => new Date().toISOString();

// ---- plan ------------------------------------------------------------------

async function latestPlan(db: D1Database) {
  return db
    .prepare("SELECT version, created_at, note, rotation FROM plans ORDER BY version DESC LIMIT 1")
    .first<{ version: number; created_at: string; note: string | null; rotation: string }>();
}

app.put("/v1/plan", AGENT, async (c) => {
  const b = await body(c);
  if (!isObject(b.source)) throw new BadRequest("source must be the program object");
  if (!isObject(b.loads)) throw new BadRequest("loads must be an object");
  if (!isObject(b.sessions) || Object.keys(b.sessions).length === 0) {
    throw new BadRequest("sessions must map session id -> compiled session");
  }
  const rotation = b.rotation ?? ["A", "B", "C"];
  if (!Array.isArray(rotation) || rotation.some((r) => typeof r !== "string" || !(r in (b.sessions as object)))) {
    throw new BadRequest("rotation must list session ids present in sessions");
  }
  const sessions = b.sessions as Record<string, unknown>;
  for (const [id, s] of Object.entries(sessions)) {
    if (!isObject(s) || !Array.isArray(s.steps) || !isObject(s.ex) || typeof s.name !== "string") {
      throw new BadRequest(`session ${id} must have name, steps and ex`);
    }
  }
  const note = typeof b.note === "string" ? b.note : null;

  const res = await c.env.DB.prepare(
    "INSERT INTO plans (created_at, note, source, loads, rotation) VALUES (?, ?, ?, ?, ?) RETURNING version",
  )
    .bind(nowIso(), note, JSON.stringify(b.source), JSON.stringify(b.loads), JSON.stringify(rotation))
    .first<{ version: number }>();
  const version = res!.version;
  await c.env.DB.batch(
    Object.entries(sessions).map(([id, s]) =>
      c.env.DB.prepare("INSERT INTO plan_sessions (version, id, name, body) VALUES (?, ?, ?, ?)").bind(
        version,
        id,
        (s as { name: string }).name,
        JSON.stringify(s),
      ),
    ),
  );
  return c.json({ version }, 201);
});

// Small summary: what the watch checks to know whether to download sessions.
app.get("/v1/plan", ANY, async (c) => {
  const plan = await latestPlan(c.env.DB);
  if (!plan) return c.json({ error: "no plan yet" }, 404);
  const { results } = await c.env.DB.prepare("SELECT id, name FROM plan_sessions WHERE version = ? ORDER BY id")
    .bind(plan.version)
    .all<{ id: string; name: string }>();
  return c.json({
    version: plan.version,
    created_at: plan.created_at,
    note: plan.note,
    rotation: JSON.parse(plan.rotation),
    sessions: results,
  });
});

app.get("/v1/plan/source", AGENT, async (c) => {
  const plan = await c.env.DB.prepare("SELECT version, note, source, loads FROM plans ORDER BY version DESC LIMIT 1").first<{
    version: number;
    note: string | null;
    source: string;
    loads: string;
  }>();
  if (!plan) return c.json({ error: "no plan yet" }, 404);
  return c.json({ version: plan.version, note: plan.note, source: JSON.parse(plan.source), loads: JSON.parse(plan.loads) });
});

app.get("/v1/plan/sessions/:id", ANY, async (c) => {
  const plan = await latestPlan(c.env.DB);
  if (!plan) return c.json({ error: "no plan yet" }, 404);
  const row = await c.env.DB.prepare("SELECT body FROM plan_sessions WHERE version = ? AND id = ?")
    .bind(plan.version, c.req.param("id"))
    .first<{ body: string }>();
  if (!row) return c.json({ error: "unknown session" }, 404);
  return new Response(row.body, { headers: { "content-type": "application/json", "x-plan-version": String(plan.version) } });
});

// ---- workouts ----------------------------------------------------------------

type SetIn = { k: string; r: number; rd?: number; w?: number };

function parseSets(v: unknown): SetIn[] {
  if (!Array.isArray(v)) throw new BadRequest("sets must be an array");
  return v.map((s, i) => {
    if (!isObject(s) || typeof s.k !== "string" || s.k.length === 0) {
      throw new BadRequest(`sets[${i}].k must be the exercise key`);
    }
    const r = int(s.r, `sets[${i}].r`);
    const rd = s.rd === undefined || s.rd === null ? undefined : int(s.rd, `sets[${i}].rd`, 1);
    let w: number | undefined;
    if (s.w !== undefined && s.w !== null) {
      if (typeof s.w !== "number" || !Number.isFinite(s.w) || s.w < 0) throw new BadRequest(`sets[${i}].w must be >= 0`);
      w = s.w;
    }
    return { k: s.k, r, rd, w };
  });
}

// Body = the history record the watch stores: {id: session, start, dur, sets}, plus loads_pending: true for a
// session done before the app had its loads back.
app.post("/v1/workouts", ANY, async (c) => {
  const b = await body(c);
  if (typeof b.id !== "string" || b.id.length === 0) throw new BadRequest("id must be the session id");
  const start = int(b.start, "start", 1);
  const dur = int(b.dur, "dur");
  const sets = parseSets(b.sets);
  const planVersion = b.plan_version === undefined ? null : int(b.plan_version, "plan_version", 1);
  if (b.loads_pending !== undefined && typeof b.loads_pending !== "boolean") throw new BadRequest("loads_pending must be a boolean");

  const existing = await c.env.DB.prepare("SELECT id FROM workouts WHERE session = ? AND started_at = ?")
    .bind(b.id, start)
    .first<{ id: number }>();
  if (existing) {
    return c.json({ id: existing.id, duplicate: true }, 200);
  }
  const row = await c.env.DB.prepare(
    "INSERT INTO workouts (session, started_at, duration_s, plan_version, received_at, loads_pending) VALUES (?, ?, ?, ?, ?, ?) RETURNING id",
  )
    .bind(b.id, start, dur, planVersion, nowIso(), b.loads_pending === true ? 1 : 0)
    .first<{ id: number }>();
  const id = row!.id;
  if (sets.length > 0) {
    await c.env.DB.batch(
      sets.map((s, idx) =>
        c.env.DB.prepare("INSERT INTO sets (workout_id, idx, exercise, round, reps, weight) VALUES (?, ?, ?, ?, ?, ?)").bind(
          id,
          idx,
          s.k,
          s.rd ?? null,
          s.r,
          s.w ?? null,
        ),
      ),
    );
  }
  return c.json({ id, duplicate: false }, 201);
});

type WorkoutRow = { id: number; session: string; started_at: number; duration_s: number; plan_version: number | null };
type SetRow = { workout_id: number; exercise: string; round: number | null; reps: number; weight: number | null };

async function workoutsSince(db: D1Database, sinceEpoch: number, limit: number) {
  const { results: workouts } = await db
    .prepare(
      "SELECT id, session, started_at, duration_s, plan_version FROM workouts WHERE started_at >= ? ORDER BY started_at DESC LIMIT ?",
    )
    .bind(sinceEpoch, limit)
    .all<WorkoutRow>();
  if (workouts.length === 0) return [];
  const ids = workouts.map((w) => w.id);
  const { results: sets } = await db
    .prepare(`SELECT workout_id, exercise, round, reps, weight FROM sets WHERE workout_id IN (${ids.map(() => "?").join(",")}) ORDER BY workout_id, idx`)
    .bind(...ids)
    .all<SetRow>();
  return workouts.map((w) => ({
    id: w.id,
    session: w.session,
    date: new Date(w.started_at * 1000).toISOString(),
    duration_min: Math.round(w.duration_s / 60),
    plan_version: w.plan_version,
    sets: sets
      .filter((s) => s.workout_id === w.id)
      .map((s) => ({ exercise: s.exercise, round: s.round, reps: s.reps, weight: s.weight })),
  }));
}

function sinceEpoch(date: string | null, days: number): number {
  const ms = date ? Date.parse(`${date}T00:00:00Z`) : Date.now() - days * 86400_000;
  return Math.floor(ms / 1000);
}

app.get("/v1/workouts", AGENT, async (c) => {
  const since = dateParam(c.req.query("since"), "since");
  const limit = Math.min(Number(c.req.query("limit") ?? 50) || 50, 500);
  return c.json({ workouts: await workoutsSince(c.env.DB, sinceEpoch(since, 3650), limit) });
});

app.get("/v1/workouts/:id/recap", AGENT, async (c) => {
  const w = await c.env.DB.prepare("SELECT id, session, started_at, duration_s, plan_version FROM workouts WHERE id = ?")
    .bind(Number(c.req.param("id")))
    .first<WorkoutRow>();
  if (!w) return c.json({ error: "unknown workout" }, 404);
  const { results: sets } = await c.env.DB.prepare("SELECT exercise, reps, weight FROM sets WHERE workout_id = ? ORDER BY idx")
    .bind(w.id)
    .all<{ exercise: string; reps: number; weight: number | null }>();
  // Only the plan the watch ran says how its loads count; the latest one only helps to name a line.
  const row = await c.env.DB.prepare("SELECT body FROM plan_sessions WHERE version = ? AND id = ?")
    .bind(w.plan_version, w.session)
    .first<{ body: string }>();
  const out = recap({
    session: w.session,
    sets,
    plan: row ? (JSON.parse(row.body) as CompiledSession) : null,
    names: await exerciseNames(c.env.DB),
  });
  return c.json({
    id: w.id,
    session: w.session,
    date: new Date(w.started_at * 1000).toISOString(),
    duration_min: Math.round(w.duration_s / 60),
    ...out,
  });
});

// ---- exercises: per-exercise progress, the core of "what can I lift" ---------------

async function exerciseSummary(db: D1Database) {
  const { results } = await db
    .prepare(
      `SELECT s.exercise, w.started_at, s.reps, s.weight
         FROM sets s JOIN workouts w ON w.id = s.workout_id
        ORDER BY s.exercise, w.started_at, s.idx`,
    )
    .all<{ exercise: string; started_at: number; reps: number; weight: number | null }>();

  const names = await exerciseNames(db);
  const out: Record<string, unknown>[] = [];
  let i = 0;
  while (i < results.length) {
    const key = results[i].exercise;
    const rows = [];
    while (i < results.length && results[i].exercise === key) rows.push(results[i++]);
    const sessions = [...new Set(rows.map((r) => r.started_at))];
    const lastAt = sessions[sessions.length - 1];
    const last = rows.filter((r) => r.started_at === lastAt);
    const weights = rows.map((r) => r.weight).filter((w): w is number => w !== null);
    out.push({
      exercise: key,
      name: names[key] ?? null,
      sessions: sessions.length,
      last_date: new Date(lastAt * 1000).toISOString().slice(0, 10),
      last_weight: last[last.length - 1].weight,
      last_reps: last.map((r) => r.reps),
      first_weight: rows[0].weight,
      best_weight: weights.length ? Math.max(...weights) : null,
    });
  }
  return out;
}

async function exerciseNames(db: D1Database): Promise<Record<string, string>> {
  const plan = await latestPlan(db);
  if (!plan) return {};
  const { results } = await db.prepare("SELECT body FROM plan_sessions WHERE version = ?").bind(plan.version).all<{ body: string }>();
  const names: Record<string, string> = {};
  for (const r of results) {
    const ex = (JSON.parse(r.body) as { ex: Record<string, { n: string }> }).ex;
    for (const [k, v] of Object.entries(ex)) names[k] = v.n;
  }
  return names;
}

app.get("/v1/exercises", AGENT, async (c) => c.json({ exercises: await exerciseSummary(c.env.DB) }));

// ---- loads: the copy of the watch's working loads -----------------------------------------------

// Every exercise a plan version knows, with what progression needs.
async function planEntries(db: D1Database, version: number): Promise<Record<string, Entry>> {
  const { results } = await db.prepare("SELECT body FROM plan_sessions WHERE version = ?").bind(version).all<{ body: string }>();
  return Object.assign({}, ...results.map((r) => (JSON.parse(r.body) as { ex: Record<string, Entry> }).ex));
}

async function loadsFromSessions(db: D1Database): Promise<Loads> {
  const { results: workouts } = await db
    .prepare("SELECT id, session, plan_version FROM workouts WHERE loads_pending = 0 ORDER BY started_at, id")
    .all<{ id: number; session: string; plan_version: number | null }>();
  const { results: sets } = await db
    .prepare(
      `SELECT s.workout_id, s.exercise, s.reps, s.weight FROM sets s JOIN workouts w ON w.id = s.workout_id
        WHERE w.loads_pending = 0 ORDER BY s.workout_id, s.idx`,
    )
    .all<SetRow>();
  const setsOf = new Map<number, DoneSession["sets"]>();
  for (const s of sets) {
    if (!setsOf.has(s.workout_id)) setsOf.set(s.workout_id, []);
    setsOf.get(s.workout_id)!.push({ k: s.exercise, r: s.reps, w: s.weight });
  }
  const plan = await latestPlan(db);
  const entries = new Map<number, Record<string, Entry>>();
  const sessions: DoneSession[] = [];
  for (const w of workouts) {
    // A session of the watch's built-in program names no version: the latest plan describes the same exercises.
    const version = w.plan_version ?? plan?.version ?? 0;
    if (!entries.has(version)) entries.set(version, await planEntries(db, version));
    sessions.push({ session: w.session, entries: entries.get(version)!, sets: setsOf.get(w.id) ?? [] });
  }
  return deriveLoads(sessions, plan ? (JSON.parse(plan.rotation) as string[]) : ["A", "B", "C"]);
}

app.post("/v1/loads", ANY, async (c) => {
  const loads = parseLoads(await body(c));
  const source = c.req.header("X-Wtfo-App") === "beta" ? "beta" : "";
  // Each app sends its loads at every start: only a copy that differs from the last one it sent is news.
  const last = await c.env.DB.prepare("SELECT id, body FROM load_copies WHERE source = ? ORDER BY id DESC LIMIT 1")
    .bind(source)
    .first<{ id: number; body: string }>();
  if (last && sameLoads(loads, JSON.parse(last.body) as Loads)) return c.json({ id: last.id });
  const row = await c.env.DB.prepare("INSERT INTO load_copies (received_at, body, source) VALUES (?, ?, ?) RETURNING id")
    .bind(nowIso(), JSON.stringify(loads), source)
    .first<{ id: number }>();
  return c.json({ id: row!.id }, 201);
});

// The latest copy, or the one `id` names, one page at a time (`offset` = the previous answer's `next`).
// With no copy stored it is derived from the sessions received, and `id` is null.
app.get("/v1/loads", ANY, async (c) => {
  const offset = int(Number(c.req.query("offset") ?? 0), "offset");
  const wanted = c.req.query("id");
  const row =
    wanted === undefined
      ? await c.env.DB.prepare("SELECT id, body FROM load_copies ORDER BY id DESC LIMIT 1").first<{ id: number; body: string }>()
      : await c.env.DB.prepare("SELECT id, body FROM load_copies WHERE id = ?").bind(int(Number(wanted), "id", 1)).first<{ id: number; body: string }>();
  if (!row && wanted !== undefined) return c.json({ error: "unknown copy" }, 404);
  const loads = row ? (JSON.parse(row.body) as Loads) : await loadsFromSessions(c.env.DB);
  return c.json({ id: row?.id ?? null, ...page(loads, offset) });
});

// ---- health ---------------------------------------------------------------------

app.put("/v1/health/:date", AGENT, async (c) => {
  const date = dateParam(c.req.param("date"), "date")!;
  const b = await body(c);
  await c.env.DB.prepare(
    "INSERT INTO health (date, data, updated_at) VALUES (?, ?, ?) ON CONFLICT (date) DO UPDATE SET data = excluded.data, updated_at = excluded.updated_at",
  )
    .bind(date, JSON.stringify(b), nowIso())
    .run();
  return c.json({ date }, 200);
});

async function healthSince(db: D1Database, since: string) {
  const { results } = await db
    .prepare("SELECT date, data FROM health WHERE date >= ? ORDER BY date DESC")
    .bind(since)
    .all<{ date: string; data: string }>();
  return results.map((r) => ({ date: r.date, ...JSON.parse(r.data) }));
}

app.get("/v1/health", AGENT, async (c) => {
  const since = dateParam(c.req.query("since"), "since") ?? new Date(Date.now() - 28 * 86400_000).toISOString().slice(0, 10);
  return c.json({ health: await healthSince(c.env.DB, since) });
});

// Next strength session in the rotation: the one after the last rotation session done.
async function nextRotationSession(db: D1Database, rotationJson: string): Promise<string> {
  const rotation: string[] = JSON.parse(rotationJson);
  const last = await db
    .prepare(`SELECT session FROM workouts WHERE session IN (${rotation.map(() => "?").join(",")}) ORDER BY started_at DESC LIMIT 1`)
    .bind(...rotation)
    .first<{ session: string }>();
  return last ? rotation[(rotation.indexOf(last.session) + 1) % rotation.length] : rotation[0];
}

// ---- agenda: dated run, cardio + strength items, written by the agent, read as "today" by the watch ----
// Dates are the user's local calendar dates, chosen by the agent. The backend never derives
// "today" from UTC for the watch: /v1/today requires the date the watch computed itself.

const DEFAULT_TZ = "Europe/Paris";
let TZ = DEFAULT_TZ;
let localParts = makeLocalParts(TZ);

function makeLocalParts(zone: string): Intl.DateTimeFormat {
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: zone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    hourCycle: "h23",
  });
}

function useTimezone(zone: string | undefined) {
  const wanted = zone && zone.trim() ? zone.trim() : DEFAULT_TZ;
  if (wanted === TZ) return;
  try {
    localParts = makeLocalParts(wanted);
  } catch {
    throw new Error(`TIMEZONE "${wanted}" is not an IANA time zone name`);
  }
  TZ = wanted;
}
const MAX_DAYS = 62;
const MAX_ITEMS_PER_DAY = 10;
const MAX_STEPS = 12;
const RECENT_DAYS = 14;
const RUN_TYPES = ["z2", "easy", "tempo", "interval", "long", "recovery", "free"] as const;
// yoga, mobility (and pilates and the like) and class (a group class: RPM, Hyrox, CrossFit...) are not cardio
// machines but are planned and recorded the same way: a duration, an optional intensity band, required or optional.
const CARDIO_MODALITIES = ["swim", "skierg", "bike", "indoor-bike", "elliptical", "stairs", "rower", "climb", "yoga", "mobility", "class", "other"] as const;
const STEP_TYPES = ["warm", "work", "steady", "cool"] as const;
const ID_RE = /^[A-Za-z0-9._~-]{1,64}$/;

function validDate(v: unknown, field: string): string {
  if (typeof v !== "string" || !DATE_RE.test(v)) throw new BadRequest(`${field} must be YYYY-MM-DD`);
  const d = new Date(`${v}T00:00:00Z`);
  if (Number.isNaN(d.getTime()) || d.toISOString().slice(0, 10) !== v) {
    throw new BadRequest(`${field} is not a real calendar date`);
  }
  return v;
}

function addDays(date: string, n: number): string {
  return new Date(Date.parse(`${date}T00:00:00Z`) + n * 86400_000).toISOString().slice(0, 10);
}

// Only used as a default for the agent-facing reads, never for the watch's "today".
function localToday(): string {
  return new Intl.DateTimeFormat("en-CA", { timeZone: TZ, year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date());
}

function onlyKeys(o: Record<string, unknown>, allowed: string[], field: string) {
  for (const k of Object.keys(o)) {
    if (!allowed.includes(k)) throw new BadRequest(`${field}.${k} is not a known field`);
  }
}

function range(v: unknown, field: string, min: number, max: number): [number, number] {
  if (!Array.isArray(v) || v.length !== 2) throw new BadRequest(`${field} must be [low, high]`);
  const [lo, hi] = v;
  for (const x of [lo, hi]) {
    if (typeof x !== "number" || !Number.isInteger(x) || x < min || x > max) {
      throw new BadRequest(`${field} values must be integers in ${min}..${max}`);
    }
  }
  if (lo >= hi) throw new BadRequest(`${field} must have low < high`);
  return [lo, hi];
}

type Bands = { hr_bpm?: [number, number]; pace_s_per_km?: [number, number] };

function bands(o: Record<string, unknown>, field: string): Bands {
  const out: Bands = {};
  if (o.hr_bpm !== undefined) out.hr_bpm = range(o.hr_bpm, `${field}.hr_bpm`, 40, 220);
  if (o.pace_s_per_km !== undefined) out.pace_s_per_km = range(o.pace_s_per_km, `${field}.pace_s_per_km`, 120, 900);
  return out;
}

const EXTENT_MAX: Record<string, number> = { duration_min: 600, distance_m: 100000, dur_s: 36000, dist_m: 100000 };

// duration or distance, in seconds / meters. `required` false = may be absent.
function extent(o: Record<string, unknown>, keys: [string, string], field: string, required: boolean): Record<string, number> {
  const [dk, mk] = keys;
  const hasD = o[dk] !== undefined;
  const hasM = o[mk] !== undefined;
  if (hasD && hasM) throw new BadRequest(`${field}: give ${dk} or ${mk}, not both`);
  if (!hasD && !hasM) {
    if (required) throw new BadRequest(`${field}: ${dk} or ${mk} is required`);
    return {};
  }
  return hasD ? { [dk]: int(o[dk], `${field}.${dk}`, 1, EXTENT_MAX[dk]) } : { [mk]: int(o[mk], `${field}.${mk}`, 1, EXTENT_MAX[mk]) };
}

function str(v: unknown, field: string, max: number): string {
  if (typeof v !== "string" || v.length === 0 || v.length > max) throw new BadRequest(`${field} must be a string of 1..${max} chars`);
  return v;
}

// Cardio sessions (bike, rower...) take the same steps as runs but no pace: pace is a running notion.
function parseStep(v: unknown, field: string, pace = true) {
  if (!isObject(v)) throw new BadRequest(`${field} must be an object`);
  const keys = ["t", "reps", "dur_s", "dist_m", "hr_bpm", "pace_s_per_km", "rec"];
  onlyKeys(v, pace ? keys : keys.filter((k) => k !== "pace_s_per_km"), field);
  if (!(STEP_TYPES as readonly string[]).includes(v.t as string)) throw new BadRequest(`${field}.t must be one of ${STEP_TYPES.join(", ")}`);
  const step: Record<string, unknown> = { t: v.t, ...extent(v, ["dur_s", "dist_m"], field, true), ...bands(v, field) };
  if (v.reps !== undefined) step.reps = int(v.reps, `${field}.reps`, 1, 50);
  if (v.rec !== undefined) {
    if (!isObject(v.rec)) throw new BadRequest(`${field}.rec must be an object`);
    if (v.reps === undefined) throw new BadRequest(`${field}.rec needs reps`);
    onlyKeys(v.rec, pace ? ["dur_s", "dist_m", "hr_bpm", "pace_s_per_km"] : ["dur_s", "dist_m", "hr_bpm"], `${field}.rec`);
    step.rec = { ...extent(v.rec, ["dur_s", "dist_m"], `${field}.rec`, true), ...bands(v.rec, `${field}.rec`) };
  }
  return step;
}

function parseTarget(v: unknown, field: string, allowed: string[]): Record<string, unknown> {
  if (!isObject(v)) throw new BadRequest(`${field} must be an object`);
  onlyKeys(v, allowed, field);
  const target: Record<string, unknown> = { ...bands(v, field) };
  if (v.zone !== undefined) {
    const zone = int(v.zone, `${field}.zone`, 1);
    if (zone > 5) throw new BadRequest(`${field}.zone must be 1..5`);
    target.zone = zone;
  }
  return target;
}

function parseItemId(v: Record<string, unknown>, field: string, fallbackId: string): string {
  const id = v.id === undefined ? fallbackId : str(v.id, `${field}.id`, 64);
  if (!ID_RE.test(id)) throw new BadRequest(`${field}.id may only use letters, digits and . _ ~ -`);
  return id;
}

// The foundation of a week is three full-body sessions and one easy run (VISION.md); everything else is bonus, never
// owed. So a run or cardio item is foundation only when the plan says `required: true`: leaving it out means bonus.
// Strength items have no such field: they are always foundation.
function parseRequired(v: Record<string, unknown>, field: string): boolean {
  if (v.required !== undefined && typeof v.required !== "boolean") throw new BadRequest(`${field}.required must be a boolean`);
  return v.required ?? false;
}

function isFoundation(item: StoredItem): boolean {
  return item.kind === "strength" || item.required === true;
}

function parseRun(v: Record<string, unknown>, field: string, fallbackId: string) {
  onlyKeys(v, ["kind", "id", "type", "name", "duration_min", "distance_m", "max_distance_m", "target", "steps", "note", "required", "recap"], field);
  if (!(RUN_TYPES as readonly string[]).includes(v.type as string)) throw new BadRequest(`${field}.type must be one of ${RUN_TYPES.join(", ")}`);
  const hasSteps = v.steps !== undefined;
  const item: Record<string, unknown> = {
    kind: "run",
    id: parseItemId(v, field, fallbackId),
    type: v.type,
  };
  if (v.name !== undefined) item.name = str(v.name, `${field}.name`, 80);
  // duration_min or distance_m, exactly one, unless interval steps carry the totals.
  Object.assign(item, extent(v, ["duration_min", "distance_m"], field, !hasSteps));
  // A ceiling on a run planned by time or steps (e.g. 7 km while the feet adapt to sandals). Pointless next to a
  // planned distance, so refused there rather than silently kept.
  if (v.max_distance_m !== undefined) {
    if (v.distance_m !== undefined) throw new BadRequest(`${field}.max_distance_m is for runs planned by duration or steps, not with distance_m`);
    item.max_distance_m = int(v.max_distance_m, `${field}.max_distance_m`, 1, EXTENT_MAX.distance_m);
  }
  if (v.target !== undefined) item.target = parseTarget(v.target, `${field}.target`, ["zone", "hr_bpm", "pace_s_per_km"]);
  if (hasSteps) {
    if (!Array.isArray(v.steps) || v.steps.length === 0 || v.steps.length > MAX_STEPS) {
      throw new BadRequest(`${field}.steps must be a list of 1..${MAX_STEPS} steps`);
    }
    item.steps = v.steps.map((s, i) => parseStep(s, `${field}.steps[${i}]`));
  }
  if (v.note !== undefined) item.note = str(v.note, `${field}.note`, 500);
  item.required = parseRequired(v, field);
  // false: this run is never written up. A string: published as the name of the target pace.
  if (v.recap !== undefined) item.recap = v.recap === false ? false : str(v.recap, `${field}.recap`, 40);
  return item;
}

// Cardio on any machine or outdoors that is not a run: bike, SkiErg, elliptical, plus yoga, mobility and group
// classes. Same limits as runs, no pace (a running notion); the HR band is the main guide. Interval `steps` as for
// runs (e.g. 4 x 4 min hard on a bike, off the feet); with steps the duration is optional (the steps carry it).
function parseCardio(v: Record<string, unknown>, field: string, fallbackId: string) {
  onlyKeys(v, ["kind", "id", "modality", "name", "duration_min", "distance_m", "target", "steps", "note", "required", "low_impact"], field);
  if (!(CARDIO_MODALITIES as readonly string[]).includes(v.modality as string)) {
    throw new BadRequest(`${field}.modality must be one of ${CARDIO_MODALITIES.join(", ")}`);
  }
  const item: Record<string, unknown> = { kind: "cardio", id: parseItemId(v, field, fallbackId), modality: v.modality };
  if (v.name !== undefined) item.name = str(v.name, `${field}.name`, 80);
  const hasSteps = v.steps !== undefined;
  Object.assign(item, extent(v, ["duration_min", "distance_m"], field, !hasSteps));
  if (v.target !== undefined) item.target = parseTarget(v.target, `${field}.target`, ["zone", "hr_bpm"]);
  if (hasSteps) {
    if (!Array.isArray(v.steps) || v.steps.length === 0 || v.steps.length > MAX_STEPS) {
      throw new BadRequest(`${field}.steps must be a list of 1..${MAX_STEPS} steps`);
    }
    item.steps = v.steps.map((s, i) => parseStep(s, `${field}.steps[${i}]`, false));
  }
  if (v.note !== undefined) item.note = str(v.note, `${field}.note`, 500);
  item.required = parseRequired(v, field);
  if (v.low_impact !== undefined) {
    if (typeof v.low_impact !== "boolean") throw new BadRequest(`${field}.low_impact must be a boolean`);
    item.low_impact = v.low_impact;
  }
  return item;
}

function parseItem(v: unknown, field: string, fallbackId: string): Record<string, unknown> {
  if (!isObject(v)) throw new BadRequest(`${field} must be an object`);
  if (v.kind === "run") return parseRun(v, field, fallbackId);
  if (v.kind === "cardio") return parseCardio(v, field, fallbackId);
  if (v.kind === "strength") {
    onlyKeys(v, ["kind", "ref", "note"], field);
    const ref = v.ref === undefined ? "next" : str(v.ref, `${field}.ref`, 64);
    if (ref !== "next" && !ID_RE.test(ref)) throw new BadRequest(`${field}.ref must be "next" or a session id`);
    const item: Record<string, unknown> = { kind: "strength", ref };
    if (v.note !== undefined) item.note = str(v.note, `${field}.note`, 500);
    return item;
  }
  throw new BadRequest(`${field}.kind must be "run", "cardio" or "strength"`);
}

type StoredItem = Record<string, unknown>;

async function agendaRows(db: D1Database, from: string, to: string) {
  const { results } = await db
    .prepare("SELECT date, item, updated_at FROM agenda WHERE date >= ? AND date <= ? ORDER BY date, slot")
    .bind(from, to)
    .all<{ date: string; item: string; updated_at: string }>();
  return results.map((r) => ({ date: r.date, item: JSON.parse(r.item) as StoredItem, updated_at: r.updated_at }));
}

// Days that have at least one item, stored items as written (ref "next" not resolved).
async function agendaDays(db: D1Database, from: string, to: string) {
  const days: { date: string; items: StoredItem[] }[] = [];
  for (const r of await agendaRows(db, from, to)) {
    const last = days[days.length - 1];
    if (last && last.date === r.date) last.items.push(r.item);
    else days.push({ date: r.date, items: [r.item] });
  }
  return days;
}

// ---- limits: safety rules the server enforces, set only on purpose -----------------------------------------------
// A limit is data, not prose: an agenda push is checked against it and refused (400, with the reason), never clamped.
// Only PUT /v1/limits/:name (the `wtfo limits set` command) changes one; PUT /v1/agenda cannot, and refuses unknown keys.
// "Stop on unusual pain" stays a human rule (the owner's call, documented in docs/agenda-and-limits.md): there is no mechanism for it.

const LIMIT_NAMES = ["run_max_distance_m"] as const;
type LimitName = (typeof LIMIT_NAMES)[number];
type LimitRow = { name: LimitName; value: number; until: string; note: string | null; set_at: string };

async function currentLimits(db: D1Database): Promise<LimitRow[]> {
  const { results } = await db
    .prepare(
      "SELECT name, value, until, note, set_at FROM limits WHERE id IN (SELECT MAX(id) FROM limits GROUP BY name) ORDER BY name",
    )
    .all<LimitRow>();
  return results;
}

// Keyed by name; `active` says whether the limit still applies today (it applies up to and including `until`).
function limitsOut(rows: LimitRow[], today: string) {
  return Object.fromEntries(rows.map(({ name, ...r }) => [name, { ...r, active: today <= r.until }]));
}

// The longest distance an agenda run may allow: its planned distance, its ceiling and, when every step is given by
// distance, the sum of its steps. Null when nothing bounds it (a run planned by duration or steps only).
function runDistanceBound(item: StoredItem): number | null {
  const bounds: number[] = [];
  if (typeof item.distance_m === "number") bounds.push(item.distance_m);
  if (typeof item.max_distance_m === "number") bounds.push(item.max_distance_m);
  if (Array.isArray(item.steps)) {
    let total = 0;
    let known = true;
    for (const s of item.steps as Record<string, unknown>[]) {
      const rec = s.rec as Record<string, unknown> | undefined;
      if (typeof s.dist_m !== "number" || (rec && typeof rec.dist_m !== "number")) {
        known = false;
        break;
      }
      const reps = typeof s.reps === "number" ? s.reps : 1;
      total += reps * s.dist_m + (rec ? reps * (rec.dist_m as number) : 0);
    }
    if (known) bounds.push(total);
  }
  return bounds.length > 0 ? Math.max(...bounds) : null;
}

function checkLimits(item: StoredItem, date: string, field: string, limits: LimitRow[]) {
  if (item.kind !== "run") return;
  for (const l of limits) {
    if (l.name !== "run_max_distance_m" || date > l.until) continue;
    const rule = `the run limit of ${l.value} m until ${l.until}`;
    const owner = "Only `wtfo limits set` changes a limit, never an agenda push";
    const bound = runDistanceBound(item);
    if (bound === null) {
      throw new BadRequest(`${field}: this run has no distance ceiling and ${date} falls under ${rule}. Give max_distance_m (at most ${l.value}) or distance_m. ${owner}`);
    }
    if (bound > l.value) {
      throw new BadRequest(`${field}: this run may go to ${bound} m, beyond ${rule}. ${owner}`);
    }
  }
}

app.get("/v1/limits", AGENT, async (c) => {
  const { results: history } = await c.env.DB.prepare("SELECT id, name, value, until, note, set_at FROM limits ORDER BY id DESC LIMIT 50").all();
  return c.json({ limits: limitsOut(await currentLimits(c.env.DB), localToday()), history });
});

// Sets a limit (appends a row; the previous value stays in the history). Deliberately its own endpoint and command.
app.put("/v1/limits/:name", AGENT, async (c) => {
  const name = c.req.param("name") ?? "";
  if (!(LIMIT_NAMES as readonly string[]).includes(name)) {
    return c.json({ error: `unknown limit ${name}; known: ${LIMIT_NAMES.join(", ")}` }, 404);
  }
  const b = await body(c);
  onlyKeys(b, ["value", "until", "note"], "body");
  const value = int(b.value, "value", 1, EXTENT_MAX.distance_m);
  const until = validDate(b.until, "until");
  const note = b.note === undefined || b.note === null ? null : str(b.note, "note", 200);
  const previous = (await currentLimits(c.env.DB)).find((l) => l.name === name) ?? null;
  const setAt = nowIso();
  await c.env.DB.prepare("INSERT INTO limits (name, value, until, note, set_at) VALUES (?, ?, ?, ?, ?)").bind(name, value, until, note, setAt).run();
  const today = localToday();
  const prev = previous ? { value: previous.value, until: previous.until, note: previous.note, set_at: previous.set_at, active: today <= previous.until } : null;
  return c.json({ name, value, until, note, set_at: setAt, active: today <= until, previous: prev });
});

// Replaces every listed day atomically: validation happens before any write, and the
// deletes + inserts go through one D1 batch (a single transaction). Days before today (configured time zone) are never
// rewritten (the mirror of the future-date rule of the run history), and the items a replaced day held are kept in
// agenda_history. Run items are checked against the limits.
app.put("/v1/agenda", AGENT, async (c) => {
  const b = await body(c);
  onlyKeys(b, ["days"], "body");   // nothing but days: in particular no limit rides along with an agenda push
  if (!Array.isArray(b.days) || b.days.length === 0 || b.days.length > MAX_DAYS) {
    throw new BadRequest(`days must be a list of 1..${MAX_DAYS} {date, items}`);
  }
  const today = localToday();
  const limits = await currentLimits(c.env.DB);
  const seen = new Set<string>();
  const days = (b.days as unknown[]).map((d, i) => {
    if (!isObject(d)) throw new BadRequest(`days[${i}] must be an object`);
    onlyKeys(d, ["date", "items"], `days[${i}]`);
    const date = validDate(d.date, `days[${i}].date`);
    if (date < today) {
      throw new BadRequest(`days[${i}].date ${date} is before today (${today}, ${TZ}): past days are not rewritten, only today and later`);
    }
    if (seen.has(date)) throw new BadRequest(`days[${i}].date ${date} is listed twice`);
    seen.add(date);
    if (!Array.isArray(d.items) || d.items.length > MAX_ITEMS_PER_DAY) {
      throw new BadRequest(`days[${i}].items must be a list of at most ${MAX_ITEMS_PER_DAY} (empty clears the day)`);
    }
    const items = d.items.map((it, j) => parseItem(it, `days[${i}].items[${j}]`, `${date}-${isObject(it) && it.kind === "cardio" ? "cardio" : "run"}-${j + 1}`));
    items.forEach((item, j) => checkLimits(item, date, `days[${i}].items[${j}]`, limits));
    // run and cardio items share one id space per day (strength items have no id)
    const ids = items.filter((it) => it.kind === "run" || it.kind === "cardio").map((it) => it.id as string);
    if (new Set(ids).size !== ids.length) throw new BadRequest(`days[${i}] has duplicate item ids`);
    return { date, items };
  });

  const now = nowIso();
  const dates = days.map((d) => d.date).sort();
  const before = new Map<string, StoredItem[]>();
  for (const r of await agendaRows(c.env.DB, dates[0], dates[dates.length - 1])) {
    before.set(r.date, [...(before.get(r.date) ?? []), r.item]);
  }
  const stmts: D1PreparedStatement[] = [];
  let count = 0;
  for (const d of days) {
    // keep what is about to be replaced, unless the day is unchanged (re-pushing the same plan is not a change)
    const old = before.get(d.date);
    if (old && JSON.stringify(old) !== JSON.stringify(d.items)) {
      stmts.push(c.env.DB.prepare("INSERT INTO agenda_history (date, items, replaced_at) VALUES (?, ?, ?)").bind(d.date, JSON.stringify(old), now));
    }
    stmts.push(c.env.DB.prepare("DELETE FROM agenda WHERE date = ?").bind(d.date));
    d.items.forEach((item, slot) => {
      stmts.push(c.env.DB.prepare("INSERT INTO agenda (date, slot, item, updated_at) VALUES (?, ?, ?, ?)").bind(d.date, slot, JSON.stringify(item), now));
      count++;
    });
  }
  // Runs already recorded on these days are matched again against the new items, in the same transaction.
  const known = await runsBetween(c.env.DB, dates[0], dates[dates.length - 1], 5000);
  stmts.push(...rematchStatements(c.env.DB, known, new Map(days.map((d) => [d.date, d.items]))));
  await c.env.DB.batch(stmts);
  return c.json({ days: days.length, items: count });
});

// The versions PUT /v1/agenda replaced, newest first within a day: what the coach changed, readable and re-sendable.
app.get("/v1/agenda/history", AGENT, async (c) => {
  const from = dateParam(c.req.query("from"), "from") ?? localToday();
  const to = dateParam(c.req.query("to"), "to") ?? addDays(from, 14);
  validDate(from, "from");
  validDate(to, "to");
  if (to < from) throw new BadRequest("to must not be before from");
  if (Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`) > 366 * 86400_000) throw new BadRequest("range is limited to 366 days");
  const { results } = await c.env.DB.prepare(
    "SELECT id, date, items, replaced_at FROM agenda_history WHERE date >= ? AND date <= ? ORDER BY date, id DESC LIMIT 500",
  )
    .bind(from, to)
    .all<{ id: number; date: string; items: string; replaced_at: string }>();
  return c.json({ from, to, versions: results.map((r) => ({ id: r.id, date: r.date, replaced_at: r.replaced_at, items: JSON.parse(r.items) })) });
});

app.get("/v1/agenda", AGENT, async (c) => {
  const from = dateParam(c.req.query("from"), "from") ?? localToday();
  const to = dateParam(c.req.query("to"), "to") ?? addDays(from, 14);
  validDate(from, "from");
  validDate(to, "to");
  if (to < from) throw new BadRequest("to must not be before from");
  if (Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`) > 366 * 86400_000) throw new BadRequest("range is limited to 366 days");
  return c.json({ from, to, days: await agendaDays(c.env.DB, from, to) });
});

// The watch passes its own local date: the server never guesses the day for it.
function watchDate(c: Context<App>): string {
  const date = c.req.query("date");
  if (date === undefined) throw new BadRequest("date is required (YYYY-MM-DD, the watch's local date)");
  return validDate(date, "date");
}

// Watch-facing: one day, strength refs resolved against the rotation, run and cardio items as stored
// (already compact).
app.get("/v1/today", ANY, async (c) => {
  const date = watchDate(c);
  const rows = await agendaRows(c.env.DB, date, date);
  const plan = await latestPlan(c.env.DB);
  const next = plan ? await nextRotationSession(c.env.DB, plan.rotation) : null;
  const names = new Map<string, string>();
  if (plan) {
    const { results } = await c.env.DB.prepare("SELECT id, name FROM plan_sessions WHERE version = ?").bind(plan.version).all<{ id: string; name: string }>();
    for (const r of results) names.set(r.id, r.name);
  }
  const items = rows.map(({ item }) => {
    if (item.kind !== "strength") return item;
    const session = item.ref === "next" ? next : (item.ref as string);
    return { ...item, session, name: session ? (names.get(session) ?? null) : null };
  });
  const updated = rows.reduce((m, r) => (r.updated_at > m ? r.updated_at : m), "");
  return c.json({ date, plan_version: plan?.version ?? null, updated_at: updated || null, items });
});

// The day's first planned run as a Garmin workout file, for the watch to hand to its native Run app.
app.get("/v1/today/run.fit", ANY, async (c) => {
  const date = watchDate(c);
  const run = (await agendaRows(c.env.DB, date, date)).find((r) => r.item.kind === "run");
  if (!run) return c.json({ error: `no run planned on ${date}` }, 404);
  return new Response(workoutFile(run.item as RunItem, new Date()), {
    headers: { "content-type": "application/vnd.ant.fit", "content-disposition": `attachment; filename="run-${date}.fit"` },
  });
});

// ---- runs: what was actually done (runs and other cardio), matched to the agenda -----------
// Strength sessions stay in /v1/workouts. A run or cardio record carries the local calendar date it STARTED on
// (the configured time zone): the watch sends its own, an ingestion job may send the epoch and let the backend derive it.

const RUN_SOURCES = ["garmin", "watch", "manual"] as const;
const TIME_RE = /^([01]\d|2[0-3]):[0-5]\d$/;
const GARMIN_ID_RE = /^[A-Za-z0-9_-]{1,32}$/;
const RUNS_PAGE = 500;


// Local calendar date and HH:MM in the configured time zone for an epoch (DST aware).
function localDateTime(epochS: number): { date: string; time: string } {
  const p: Record<string, string> = {};
  for (const part of localParts.formatToParts(new Date(epochS * 1000))) p[part.type] = part.value;
  return { date: `${p.year}-${p.month}-${p.day}`, time: `${p.hour}:${p.minute}` };
}

function num(v: unknown, field: string, min: number, max: number): number {
  if (typeof v !== "number" || !Number.isFinite(v) || v < min || v > max) throw new BadRequest(`${field} must be a number in ${min}..${max}`);
  return v;
}

function optional<T>(v: unknown, parse: (x: unknown) => T): T | null {
  return v === undefined || v === null ? null : parse(v);
}

type RunIn = {
  date: string;
  start_time: string | null;
  kind: "run" | "cardio";
  modality: string | null;
  duration_s: number;
  distance_m: number | null;
  avg_hr: number | null;
  max_hr: number | null;
  avg_pace_s_per_km: number | null;
  source: string;
  garmin_activity_id: string | null;
  note: string | null;
  replaces: string | null;
  laps: Lap[] | null;
} & RunFacts;

// Facts a training platform adds to a run. The two zone arrays are stored as JSON text.
type RunFacts = {
  training_load: number | null;
  hr_zone_s: number[] | null;
  hr_zone_bpm: number[] | null;
  rpe: number | null;
  feel: number | null;
  elevation_gain_m: number | null;
  avg_cadence_spm: number | null;
};

const FACT_COLS = ["training_load", "hr_zone_s", "hr_zone_bpm", "rpe", "feel", "elevation_gain_m", "avg_cadence_spm"] as const;
const ZONES_MIN = 3;
const ZONES_MAX = 10;

function intArray(v: unknown, field: string, min: number, max: number): number[] {
  if (!Array.isArray(v) || v.length < ZONES_MIN || v.length > ZONES_MAX) throw new BadRequest(`${field} must be an array of ${ZONES_MIN}..${ZONES_MAX} integers`);
  return v.map((x, i) => int(x, `${field}[${i}]`, min, max));
}

const MAX_LAPS = 500;

function parseLaps(v: unknown): Lap[] {
  if (!Array.isArray(v) || v.length === 0 || v.length > MAX_LAPS) throw new BadRequest(`laps must be a list of 1..${MAX_LAPS} laps`);
  return v.map((l, i) => {
    if (!isObject(l)) throw new BadRequest(`laps[${i}] must be an object`);
    onlyKeys(l, ["duration_s", "distance_m"], `laps[${i}]`);
    return { duration_s: num(l.duration_s, `laps[${i}].duration_s`, 0, 86400), distance_m: num(l.distance_m, `laps[${i}].distance_m`, 0, 200000) };
  });
}

const RUN_KEYS = [
  "date", "start_time", "started_at", "kind", "modality", "duration_s", "distance_m", "avg_hr", "max_hr",
  "avg_pace_s_per_km", "source", "garmin_activity_id", "note", "replaces", "laps", ...FACT_COLS,
];

// Strict: unknown keys and out-of-range values are rejected, never clamped.
function parseRunIn(b: Record<string, unknown>, role: Role): RunIn {
  onlyKeys(b, RUN_KEYS, "body");
  if (b.kind !== "run" && b.kind !== "cardio") throw new BadRequest('kind must be "run" or "cardio"');
  const kind = b.kind;

  let date: string;
  let startTime: string | null = null;
  if (b.started_at !== undefined) {
    const derived = localDateTime(int(b.started_at, "started_at", 1, 4102444800));
    date = derived.date;
    startTime = derived.time;
    // A sender that also gives its own local date/time must agree: catches a date taken after midnight.
    if (b.date !== undefined && b.date !== date) throw new BadRequest(`date does not match started_at in ${TZ} (${date})`);
    if (b.start_time !== undefined && b.start_time !== startTime) throw new BadRequest(`start_time does not match started_at in ${TZ} (${startTime})`);
  } else {
    date = validDate(b.date, "date");
    if (b.start_time !== undefined) {
      if (typeof b.start_time !== "string" || !TIME_RE.test(b.start_time)) throw new BadRequest("start_time must be HH:MM (24h, local)");
      startTime = b.start_time;
    }
  }
  if (date > addDays(localToday(), 1)) throw new BadRequest("date is in the future");

  let modality: string | null = null;
  if (kind === "cardio") {
    if (!(CARDIO_MODALITIES as readonly string[]).includes(b.modality as string)) {
      throw new BadRequest(`modality must be one of ${CARDIO_MODALITIES.join(", ")}`);
    }
    modality = b.modality as string;
  } else if (b.modality !== undefined) {
    throw new BadRequest("modality is only for cardio");
  }
  if (kind === "cardio" && b.avg_pace_s_per_km !== undefined) throw new BadRequest("avg_pace_s_per_km is only for runs");
  if (kind === "cardio" && b.laps !== undefined) throw new BadRequest("laps is only for runs");

  const duration = int(b.duration_s, "duration_s", 1, 86400);
  const avgHr = optional(b.avg_hr, (x) => int(x, "avg_hr", 30, 250));
  const maxHr = optional(b.max_hr, (x) => int(x, "max_hr", 30, 250));
  if (avgHr !== null && maxHr !== null && maxHr < avgHr) throw new BadRequest("max_hr must be >= avg_hr");

  const zoneS = optional(b.hr_zone_s, (x) => intArray(x, "hr_zone_s", 0, 86400));
  const zoneBpm = optional(b.hr_zone_bpm, (x) => intArray(x, "hr_zone_bpm", 30, 250));
  if (zoneS && zoneBpm && zoneS.length !== zoneBpm.length) throw new BadRequest("hr_zone_s and hr_zone_bpm must have the same length");
  if (zoneBpm && zoneBpm.some((x, i) => i > 0 && x < zoneBpm[i - 1])) throw new BadRequest("hr_zone_bpm must not decrease");
  if (zoneS && zoneS.reduce((a, x) => a + x, 0) > duration) throw new BadRequest("hr_zone_s adds up to more than duration_s");

  let garmin: string | null = null;
  if (b.garmin_activity_id !== undefined && b.garmin_activity_id !== null) {
    const g = typeof b.garmin_activity_id === "number" ? String(b.garmin_activity_id) : b.garmin_activity_id;
    if (typeof g !== "string" || !GARMIN_ID_RE.test(g) || (typeof b.garmin_activity_id === "number" && !Number.isSafeInteger(b.garmin_activity_id))) {
      throw new BadRequest("garmin_activity_id must be an id of 1..32 letters, digits, _ or -");
    }
    garmin = g;
  }
  let source: string = role === "watch" ? "watch" : "manual";
  if (b.source !== undefined) {
    if (!(RUN_SOURCES as readonly string[]).includes(b.source as string)) throw new BadRequest(`source must be one of ${RUN_SOURCES.join(", ")}`);
    source = b.source as string;
  }
  return {
    date,
    start_time: startTime,
    kind,
    modality,
    duration_s: duration,
    distance_m: optional(b.distance_m, (x) => num(x, "distance_m", 0, 200000)),
    avg_hr: avgHr,
    max_hr: maxHr,
    avg_pace_s_per_km: optional(b.avg_pace_s_per_km, (x) => num(x, "avg_pace_s_per_km", 60, 3600)),
    source,
    garmin_activity_id: garmin,
    note: optional(b.note, (x) => str(x, "note", 500)),
    replaces: optional(b.replaces, (x) => str(x, "replaces", 64)),
    laps: optional(b.laps, parseLaps),
    training_load: optional(b.training_load, (x) => int(x, "training_load", 0, 2000)),
    hr_zone_s: zoneS,
    hr_zone_bpm: zoneBpm,
    rpe: optional(b.rpe, (x) => int(x, "rpe", 1, 10)),
    feel: optional(b.feel, (x) => int(x, "feel", 1, 5)),
    elevation_gain_m: optional(b.elevation_gain_m, (x) => int(x, "elevation_gain_m", 0, 10000)),
    avg_cadence_spm: optional(b.avg_cadence_spm, (x) => int(x, "avg_cadence_spm", 30, 300)),
  };
}

type RunRow = {
  id: number;
  date: string;
  start_time: string | null;
  kind: "run" | "cardio";
  modality: string | null;
  duration_s: number;
  distance_m: number | null;
  avg_hr: number | null;
  max_hr: number | null;
  avg_pace_s_per_km: number | null;
  source: string;
  garmin_activity_id: string | null;
  planned: number;
  agenda_item_id: string | null;
  note: string | null;
  replaces: string | null;
} & { [K in keyof RunFacts]: K extends "hr_zone_s" | "hr_zone_bpm" ? string | null : RunFacts[K] };

const RUN_COLS =
  "id, date, start_time, kind, modality, duration_s, distance_m, avg_hr, max_hr, avg_pace_s_per_km, source, garmin_activity_id, planned, agenda_item_id, note, replaces, " +
  FACT_COLS.join(", ");

function runOut(r: RunRow) {
  const { planned, hr_zone_s, hr_zone_bpm, ...rest } = r;
  return {
    ...rest,
    hr_zone_s: hr_zone_s === null ? null : (JSON.parse(hr_zone_s) as number[]),
    hr_zone_bpm: hr_zone_bpm === null ? null : (JSON.parse(hr_zone_bpm) as number[]),
    planned: planned === 1,
  };
}

const factValue = (r: RunIn, k: (typeof FACT_COLS)[number]) => {
  const v = r[k];
  return Array.isArray(v) ? JSON.stringify(v) : v;
};

const lapsValue = (r: RunIn) => r.laps && JSON.stringify(r.laps);

// A repeat of a known activity never changes a stored value; it only fills the facts and laps still empty, so a later
// job can backfill runs recorded before these columns existed. Returns the row as stored afterwards.
async function fillEmptyFacts(db: D1Database, known: RunRow, r: RunIn): Promise<RunRow> {
  // Laps are not part of RunRow: they stay out of the run lists an agent reads.
  if (r.laps) await db.prepare("UPDATE runs SET laps = COALESCE(laps, ?) WHERE id = ?").bind(lapsValue(r), known.id).run();
  const cols = FACT_COLS.filter((k) => known[k] === null && r[k] !== null);
  if (cols.length === 0) return known;
  await db
    .prepare(`UPDATE runs SET ${cols.map((k) => `${k} = COALESCE(${k}, ?)`).join(", ")} WHERE id = ?`)
    .bind(...cols.map((k) => factValue(r, k)), known.id)
    .run();
  return (await db.prepare(`SELECT ${RUN_COLS} FROM runs WHERE id = ?`).bind(known.id).first<RunRow>())!;
}

// ---- matching rule ----
// A done run (or cardio) matches an agenda item of the SAME kind on the same local date. Within a day, runs are
// taken in start order (no start time last, then id) and each claims the closest item not yet claimed, so the
// result does not depend on the order the records arrived. Closest = (1) same modality, (2) fewest target bands
// (HR, pace) the average falls outside of, (3) smallest relative gap in duration or distance, (4) earliest slot.
// No free item of that kind = unplanned (an extra session). Strength is matched against workouts separately.
// A record that `replaces` an item claims none, and a replaced item is claimed only when no other one is free.

function plannedExtent(item: StoredItem): { duration_s?: number; distance_m?: number } {
  if (typeof item.duration_min === "number") return { duration_s: item.duration_min * 60 };
  if (typeof item.distance_m === "number") return { distance_m: item.distance_m };
  if (Array.isArray(item.steps)) {
    let total = 0;
    for (const s of item.steps as Record<string, unknown>[]) {
      const rec = s.rec as Record<string, unknown> | undefined;
      if (typeof s.dur_s !== "number" || (rec && typeof rec.dur_s !== "number")) return {};
      const reps = typeof s.reps === "number" ? s.reps : 1;
      total += reps * s.dur_s + (rec ? reps * (rec.dur_s as number) : 0);
    }
    return { duration_s: total };
  }
  return {};
}

type Matchable = Pick<RunRow, "id" | "date" | "start_time" | "kind" | "modality" | "duration_s" | "distance_m" | "avg_hr" | "avg_pace_s_per_km" | "replaces">;

function outside(v: number | null, band: unknown): number {
  if (v === null || !Array.isArray(band)) return 0;
  return v < band[0] || v > band[1] ? 1 : 0;
}

function matchScore(run: Matchable, item: StoredItem, slot: number): number[] {
  const target = (item.target ?? {}) as Record<string, unknown>;
  const planned = plannedExtent(item);
  let gap = 1;
  if (planned.duration_s) gap = Math.abs(run.duration_s - planned.duration_s) / planned.duration_s;
  else if (planned.distance_m && run.distance_m !== null) gap = Math.abs(run.distance_m - planned.distance_m) / planned.distance_m;
  return [
    run.kind === "cardio" && item.modality !== run.modality ? 1 : 0,
    outside(run.avg_hr, target.hr_bpm) + outside(run.avg_pace_s_per_km, target.pace_s_per_km),
    gap,
    slot,
  ];
}

function lessThan(a: number[], b: number[]): boolean {
  for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return a[i] < b[i];
  return false;
}

// runs: one local date's done runs. items: that date's agenda items in slot order. -> run id -> item id | null
function assignRuns(runs: Matchable[], items: StoredItem[]): Map<number, string | null> {
  const out = new Map<number, string | null>();
  const claimed = new Set<number>();
  const replaced = new Set(runs.map((r) => r.replaces));
  const ordered = [...runs].filter((r) => r.replaces === null).sort((a, b) => (a.start_time ?? "99:99").localeCompare(b.start_time ?? "99:99") || a.id - b.id);
  for (const run of ordered) {
    let best = -1;
    let bestScore: number[] = [];
    items.forEach((item, slot) => {
      if (item.kind !== run.kind || typeof item.id !== "string" || claimed.has(slot)) return;
      const score = [replaced.has(item.id) ? 1 : 0, ...matchScore(run, item, slot)];
      if (best === -1 || lessThan(score, bestScore)) {
        best = slot;
        bestScore = score;
      }
    });
    if (best === -1) out.set(run.id, null);
    else {
      claimed.add(best);
      out.set(run.id, items[best].id as string);
    }
  }
  return out;
}

// UPDATEs that bring the stored planned/agenda_item_id of these runs in line with the given agenda items.
function rematchStatements(db: D1Database, runs: RunRow[], itemsByDate: Map<string, StoredItem[]>): D1PreparedStatement[] {
  const byDate = new Map<string, RunRow[]>();
  for (const r of runs) {
    if (!itemsByDate.has(r.date)) continue;
    byDate.set(r.date, [...(byDate.get(r.date) ?? []), r]);
  }
  const stmts: D1PreparedStatement[] = [];
  for (const [date, rs] of byDate) {
    const assigned = assignRuns(rs, itemsByDate.get(date)!);
    for (const r of rs) {
      const itemId = assigned.get(r.id) ?? null;
      const planned = itemId === null ? 0 : 1;
      if (r.agenda_item_id !== itemId || r.planned !== planned) {
        stmts.push(db.prepare("UPDATE runs SET planned = ?, agenda_item_id = ? WHERE id = ?").bind(planned, itemId, r.id));
      }
    }
  }
  return stmts;
}

async function runsBetween(db: D1Database, from: string, to: string, limit = RUNS_PAGE): Promise<RunRow[]> {
  const { results } = await db
    .prepare(`SELECT ${RUN_COLS} FROM runs WHERE date >= ? AND date <= ? ORDER BY date DESC, start_time DESC, id DESC LIMIT ?`)
    .bind(from, to, limit)
    .all<RunRow>();
  return results;
}

async function findRun(db: D1Database, r: RunIn): Promise<RunRow | null> {
  if (r.garmin_activity_id !== null) {
    const row = await db.prepare(`SELECT ${RUN_COLS} FROM runs WHERE garmin_activity_id = ?`).bind(r.garmin_activity_id).first<RunRow>();
    if (row) return row;
  }
  if (r.start_time !== null) {
    return db.prepare(`SELECT ${RUN_COLS} FROM runs WHERE date = ? AND start_time = ? AND kind = ?`).bind(r.date, r.start_time, r.kind).first<RunRow>();
  }
  return null;
}

// `replaces` must name an item of the record's date that nothing stands for yet.
async function checkReplaces(db: D1Database, date: string, id: string) {
  const [day] = await daySummaries(db, date, date, localToday());
  const item = day?.items.find((i) => i.id === id);
  if (!item) throw new BadRequest(`replaces: no agenda item ${id} on ${date}`);
  if (item.status === "done" || item.status === "replaced") throw new BadRequest(`replaces: ${id} on ${date} is already ${item.status}`);
}

// Idempotent: the same garmin_activity_id, or the same date + start_time + kind, is the same activity; the first
// record wins and a repeat returns it with duplicate: true (200); nothing is overwritten, only empty run facts and laps
// are filled.
app.post("/v1/runs", ANY, async (c) => {
  const r = parseRunIn(await body(c), c.get("role"));
  const db = c.env.DB;
  const dup = await findRun(db, r);
  if (dup) return c.json({ ...runOut(await fillEmptyFacts(db, dup, r)), duplicate: true }, 200);
  // after the duplicate check: a repeat of the record that replaced an item must not be refused for it
  if (r.replaces !== null) await checkReplaces(db, r.date, r.replaces);

  const inserted = await db
    .prepare(
      `INSERT INTO runs (date, start_time, kind, modality, duration_s, distance_m, avg_hr, max_hr, avg_pace_s_per_km, source, garmin_activity_id, note, replaces, laps, received_at, ${FACT_COLS.join(", ")})
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ${FACT_COLS.map(() => "?").join(", ")})
       ON CONFLICT DO NOTHING RETURNING id`,
    )
    .bind(r.date, r.start_time, r.kind, r.modality, r.duration_s, r.distance_m, r.avg_hr, r.max_hr, r.avg_pace_s_per_km, r.source, r.garmin_activity_id, r.note, r.replaces, lapsValue(r), nowIso(), ...FACT_COLS.map((k) => factValue(r, k)))
    .first<{ id: number }>();
  if (!inserted) {
    // lost a race with the same activity
    const again = await findRun(db, r);
    if (again) return c.json({ ...runOut(await fillEmptyFacts(db, again, r)), duplicate: true }, 200);
    throw new Error("run insert conflicted but no existing row was found");
  }

  const dayRuns = (await runsBetween(db, r.date, r.date)).reverse();
  const items = (await agendaRows(db, r.date, r.date)).map((x) => x.item);
  const stmts = rematchStatements(db, dayRuns, new Map([[r.date, items]]));
  if (stmts.length > 0) await db.batch(stmts);
  const row = await db.prepare(`SELECT ${RUN_COLS} FROM runs WHERE id = ?`).bind(inserted.id).first<RunRow>();
  return c.json({ ...runOut(row!), duplicate: false }, 201);
});

// Takes back a record entered by hand; the day is then matched again without it. What Garmin or the watch
// recorded happened, so it stays. A record sent without a source is stored as manual, so a Garmin id counts too.
app.delete("/v1/runs/:id", AGENT, async (c) => {
  const db = c.env.DB;
  const run = await db.prepare(`SELECT ${RUN_COLS} FROM runs WHERE id = ?`).bind(Number(c.req.param("id"))).first<RunRow>();
  if (!run) return c.json({ error: "unknown run" }, 404);
  if (run.source !== "manual") throw new BadRequest(`only a record with source manual can be deleted; this one has source ${run.source}`);
  if (run.garmin_activity_id !== null) throw new BadRequest("a record with a garmin_activity_id is a Garmin activity and cannot be deleted");
  const others = (await runsBetween(db, run.date, run.date)).filter((r) => r.id !== run.id);
  const items = (await agendaRows(db, run.date, run.date)).map((x) => x.item);
  await db.batch([db.prepare("DELETE FROM runs WHERE id = ?").bind(run.id), ...rematchStatements(db, others, new Map([[run.date, items]]))]);
  return c.json({ ...runOut(run), deleted: true });
});

// Local calendar dates, inclusive. Default: the last 28 days up to today.
app.get("/v1/runs", AGENT, async (c) => {
  const fromQ = dateParam(c.req.query("from"), "from");
  const toQ = dateParam(c.req.query("to"), "to");
  const to = toQ ?? localToday();
  const from = fromQ ?? addDays(to, -27);
  validDate(from, "from");
  validDate(to, "to");
  if (to < from) throw new BadRequest("to must not be before from");
  if (Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`) > 366 * 86400_000) throw new BadRequest("range is limited to 366 days");
  return c.json({ from, to, runs: (await runsBetween(c.env.DB, from, to)).map(runOut) });
});

// What to publish about one planned run, or why nothing is to be written. The fields handed to runRecap are picked
// one by one: the item's name and note hold private words and must not reach the text.
app.get("/v1/runs/:id/recap", AGENT, async (c) => {
  const run = await c.env.DB.prepare("SELECT id, date, kind, duration_s, distance_m, agenda_item_id, laps FROM runs WHERE id = ?")
    .bind(Number(c.req.param("id")))
    .first<Pick<RunRow, "id" | "date" | "kind" | "duration_s" | "distance_m" | "agenda_item_id"> & { laps: string | null }>();
  if (!run) return c.json({ error: "unknown run" }, 404);
  const answer = (out: object) => c.json({ id: run.id, date: run.date, ...out });
  if (run.kind !== "run") return answer({ reason: "only runs have a recap" });
  const rows = await agendaRows(c.env.DB, run.date, run.date);
  const item = rows.map((r) => r.item).find((i) => i.kind === "run" && i.id === run.agenda_item_id);
  if (!item) return answer({ reason: "no planned session for this run" });
  if (item.recap === false) return answer({ reason: "the recap is turned off for this session" });
  const planned = item as RunItem & { type: string; recap?: string };
  return answer(
    runRecap({
      type: planned.type,
      duration_min: planned.duration_min,
      distance_m: planned.distance_m,
      pace_s_per_km: planned.target?.pace_s_per_km,
      steps: planned.steps,
      words: planned.recap,
      done: { duration_s: run.duration_s, distance_m: run.distance_m, laps: run.laps === null ? null : (JSON.parse(run.laps) as Lap[]) },
    }),
  );
});

// ---- per-day done summary (context): agenda items vs what was done, strength included ----

type WorkoutDay = { session: string; date: string; time: string; duration_s: number };

async function workoutsByDay(db: D1Database, from: string, to: string): Promise<WorkoutDay[]> {
  // one day of slack each side: the local date is derived per workout, not from a UTC boundary
  const lo = Math.floor(Date.parse(`${from}T00:00:00Z`) / 1000) - 86400;
  const hi = Math.floor(Date.parse(`${to}T00:00:00Z`) / 1000) + 2 * 86400;
  const { results } = await db
    .prepare("SELECT session, started_at, duration_s FROM workouts WHERE started_at >= ? AND started_at < ? ORDER BY started_at")
    .bind(lo, hi)
    .all<{ session: string; started_at: number; duration_s: number }>();
  return results
    .map((w) => ({ session: w.session, duration_s: w.duration_s, ...localDateTime(w.started_at) }))
    .filter((w) => w.date >= from && w.date <= to);
}

// Strength workouts claim strength items in start order: one that was not replaced first, and among those the same
// session id first, then "next", then any.
function assignStrength(workouts: WorkoutDay[], items: StoredItem[], replaced: (slot: number) => boolean): (number | null)[] {
  const claimed = new Set<number>();
  return workouts.map((w) => {
    const preferences = [(it: StoredItem) => it.ref === w.session, (it: StoredItem) => it.ref === "next", () => true];
    let slot = -1;
    for (const skipReplaced of [true, false]) {
      for (const pred of preferences) {
        if (slot !== -1) break;
        slot = items.findIndex((it, s) => it.kind === "strength" && !claimed.has(s) && !(skipReplaced && replaced(s)) && pred(it));
      }
    }
    if (slot === -1) return null;
    claimed.add(slot);
    return slot;
  });
}

// status: "done" | "replaced" (a record stands for it) | "skipped" (day is over, nothing done) | "pending" (today or later).
// required: true for the foundation (strength items, and runs or cardio the plan marked required), false for a bonus.
// owed: the item was skipped and is foundation, so it is to be rescheduled; a skipped bonus is never owed.
function daySummary(date: string, today: string, items: StoredItem[], runs: RunRow[], workouts: WorkoutDay[]) {
  const strengthId = (slot: number) => `${date}-strength-${items.slice(0, slot + 1).filter((i) => i.kind === "strength").length}`;
  const sRuns = [...runs].sort((a, b) => (a.start_time ?? "99:99").localeCompare(b.start_time ?? "99:99") || a.id - b.id);
  const replacedIds = new Set(runs.map((r) => r.replaces));
  const matchedStrength = assignStrength(workouts, items, (slot) => replacedIds.has(strengthId(slot)));

  const doneIds = new Set<string>();
  const done: Record<string, unknown>[] = [];
  for (const r of sRuns) {
    if (r.agenda_item_id) doneIds.add(r.agenda_item_id);
    done.push({
      kind: r.kind,
      id: r.id,
      start_time: r.start_time,
      modality: r.modality,
      duration_s: r.duration_s,
      distance_m: r.distance_m,
      avg_hr: r.avg_hr,
      avg_pace_s_per_km: r.avg_pace_s_per_km,
      planned: r.planned === 1,
      agenda_item_id: r.agenda_item_id,
      replaces: r.replaces,
    });
  }
  workouts.forEach((w, i) => {
    const slot = matchedStrength[i];
    const itemId = slot === null ? null : strengthId(slot);
    if (itemId) doneIds.add(itemId);
    done.push({ kind: "strength", session: w.session, start_time: w.time, duration_min: Math.round(w.duration_s / 60), planned: slot !== null, agenda_item_id: itemId });
  });
  done.sort((a, b) => String(a.start_time ?? "99:99").localeCompare(String(b.start_time ?? "99:99")));

  const outItems = items.map((item, slot) => {
    const id = item.kind === "strength" ? strengthId(slot) : (item.id as string);
    const status = doneIds.has(id) ? "done" : replacedIds.has(id) ? "replaced" : date < today ? "skipped" : "pending";
    const required = isFoundation(item);
    // owed: a skipped foundation session is rescheduled and the plan adapted; a skipped bonus is never owed
    return { ...item, id, required, status, owed: status === "skipped" && required };
  });
  const count = (s: string) => outItems.filter((i) => i.status === s).length;
  const stoodFor = new Set<unknown>(outItems.filter((i) => i.status === "replaced").map((i) => i.id));
  const skippedFoundation = outItems.filter((i) => i.owed).length;
  return {
    date,
    items: outItems,
    done,
    summary: {
      planned: items.length,
      done: count("done"),
      skipped: count("skipped"),
      skipped_foundation: skippedFoundation,
      skipped_bonus: count("skipped") - skippedFoundation,
      // a record standing for a replaced item is not one on top of the plan
      extra: done.filter((d) => d.planned === false && !stoodFor.has(d.replaces)).length,
    },
  };
}

// Days from..to that have agenda items or any done activity, oldest first.
async function daySummaries(db: D1Database, from: string, to: string, today: string, onlyWithItems = false) {
  const [agendaByDay, runs, workouts] = await Promise.all([
    agendaDays(db, from, to),
    runsBetween(db, from, to),
    workoutsByDay(db, from, to),
  ]);
  const itemsOf = new Map(agendaByDay.map((d) => [d.date, d.items]));
  const dates = new Set<string>(agendaByDay.map((d) => d.date));
  if (!onlyWithItems) {
    for (const r of runs) dates.add(r.date);
    for (const w of workouts) dates.add(w.date);
  }
  return [...dates].sort().map((date) =>
    daySummary(date, today, itemsOf.get(date) ?? [], runs.filter((r) => r.date === date), workouts.filter((w) => w.date === date)),
  );
}

// ---- context: one call that gives an agent everything it needs ---------------

app.get("/v1/context", AGENT, async (c) => {
  const days = Math.min(Math.max(Number(c.req.query("days") ?? 28) || 28, 1), 365);
  const since = sinceEpoch(null, days);
  const plan = await latestPlan(c.env.DB);
  const workouts = await workoutsSince(c.env.DB, since, 200);

  const nextSession = plan ? await nextRotationSession(c.env.DB, plan.rotation) : null;
  const agendaFrom = localToday();
  const agendaTo = addDays(agendaFrom, 6);
  // today..+6 (only days with items) and the last RECENT_DAYS days up to today (days with items or anything done)
  const upcoming = await daySummaries(c.env.DB, agendaFrom, agendaTo, agendaFrom, true);
  const recentFrom = addDays(agendaFrom, -(RECENT_DAYS - 1));
  const recent = await daySummaries(c.env.DB, recentFrom, agendaFrom, agendaFrom);
  const runs = await runsBetween(c.env.DB, addDays(agendaFrom, -days), addDays(agendaFrom, 1), 200);

  return c.json({
    generated_at: nowIso(),
    window_days: days,
    plan: plan ? { version: plan.version, created_at: plan.created_at, note: plan.note } : null,
    next_session: nextSession,
    agenda: { from: agendaFrom, to: agendaTo, days: upcoming, recent: { from: recentFrom, to: agendaFrom, days: recent } },
    limits: limitsOut(await currentLimits(c.env.DB), agendaFrom),
    runs: runs.map(runOut),
    workouts,
    exercises: await exerciseSummary(c.env.DB),
    health: await healthSince(c.env.DB, new Date(since * 1000).toISOString().slice(0, 10)),
  });
});

app.notFound((c) => c.json({ error: "not found" }, 404));

export default app;
