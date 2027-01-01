import { exports } from "cloudflare:workers";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { env } from "cloudflare:test";
// Garmin's own FIT decoder: the workout files are read back by the code that defines the format.
import { Decoder, Stream } from "@garmin/fitsdk";
import app from "../src/index";
// Real compiled sessions of the author's profile, as the watch uses them (mise run fixtures writes them).
import sA from "./fixtures/sessions/sA.json";
import sB from "./fixtures/sessions/sB.json";
import sC from "./fixtures/sessions/sC.json";
// The ready-to-push agenda of the accepted endurance plan (built from profiles/author/week_template.json).
import ENDURANCE_AGENDA from "../../profiles/author/agendas/agenda_2026-12-07.json";
import JANUARY_AGENDA from "../../profiles/author/agendas/agenda_2027-01-04.json";

const AGENT = { Authorization: "Bearer agent-token" };
const WATCH = { Authorization: "Bearer watch-token" };

function call(path: string, init: RequestInit & { json?: unknown } = {}) {
  const headers = new Headers(init.headers);
  let reqBody = init.body;
  if (init.json !== undefined) {
    headers.set("content-type", "application/json");
    reqBody = JSON.stringify(init.json);
  }
  return exports.default.fetch(new Request(`https://wtfo.test${path}`, { ...init, headers, body: reqBody }));
}

const PLAN = {
  note: "initial program",
  source: { program: "fullbody_abc_v2" },
  loads: { Squat: { inc: 2.5 } },
  sessions: { A: sA, B: sB, C: sC },
};

// Days before today (Europe/Paris) are never rewritten by PUT /v1/agenda, but these tests keep fixed calendar dates.
// So the agenda is written as the coach would have on the first day it lists, and the clock is put back right
// after; the refusal itself is tested through `call`, with a fixed clock, in "past days".
const parisDay = (d: Date) => new Intl.DateTimeFormat("en-CA", { timeZone: "Europe/Paris", year: "numeric", month: "2-digit", day: "2-digit" }).format(d);

async function putAgenda(json: any, headers: Record<string, string> = AGENT) {
  const dates: string[] = (Array.isArray(json?.days) ? json.days : [])
    .map((d: any) => d?.date)
    .filter((x: unknown) => typeof x === "string" && /^\d{4}-\d{2}-\d{2}$/.test(x) && !Number.isNaN(Date.parse(`${x}T10:00:00Z`)))
    .sort();
  const fixed = vi.isFakeTimers() ? new Date() : null;   // a test that fixes the clock gets it back as it was
  if (dates.length > 0 && dates[0] < parisDay(new Date())) vi.setSystemTime(new Date(`${dates[0]}T10:00:00Z`));
  try {
    return await call("/v1/agenda", { method: "PUT", headers, json });
  } finally {
    if (fixed) vi.setSystemTime(fixed);
    else vi.useRealTimers();
  }
}

const DAY = 86400;
const T0 = Math.floor(Date.parse("2026-11-20T18:00:00Z") / 1000);

function workout(id: string, start: number, sets: unknown[]) {
  return { id, start, dur: 2900, sets };
}

beforeEach(async () => {
  for (const t of ["load_copies", "sets", "workouts", "plan_sessions", "plans", "health", "agenda", "agenda_history", "runs", "limits"]) {
    await env.DB.prepare(`DELETE FROM ${t}`).run();
  }
});

describe("auth", () => {
  it("health is public", async () => {
    const res = await call("/health");
    expect(res.status).toBe(200);
  });

  it("rejects missing or wrong token", async () => {
    expect((await call("/v1/plan")).status).toBe(401);
    expect((await call("/v1/plan", { headers: { Authorization: "Bearer nope" } })).status).toBe(401);
  });

  it("watch token cannot write the plan or read the context", async () => {
    expect((await call("/v1/plan", { method: "PUT", headers: WATCH, json: PLAN })).status).toBe(403);
    expect((await call("/v1/context", { headers: WATCH })).status).toBe(403);
    expect((await call("/v1/workouts", { headers: WATCH })).status).toBe(403);
  });
});

describe("plan", () => {
  it("404 before any plan", async () => {
    expect((await call("/v1/plan", { headers: WATCH })).status).toBe(404);
  });

  it("stores versions and serves compiled sessions to the watch", async () => {
    const r1 = await call("/v1/plan", { method: "PUT", headers: AGENT, json: PLAN });
    expect(r1.status).toBe(201);
    const v1 = ((await r1.json()) as { version: number }).version;
    const r2 = await call("/v1/plan", { method: "PUT", headers: AGENT, json: { ...PLAN, note: "deload week" } });
    const v2 = ((await r2.json()) as { version: number }).version;
    expect(v2).toBe(v1 + 1);

    const meta = (await (await call("/v1/plan", { headers: WATCH })).json()) as Record<string, unknown>;
    expect(meta.version).toBe(v2);
    expect(meta.note).toBe("deload week");
    expect(meta.rotation).toEqual(["A", "B", "C"]);
    expect((meta.sessions as { id: string }[]).map((s) => s.id)).toEqual(["A", "B", "C"]);

    const sess = await call("/v1/plan/sessions/A", { headers: WATCH });
    expect(sess.headers.get("x-plan-version")).toBe(String(v2));
    expect(await sess.json()).toEqual(sA);
    expect((await call("/v1/plan/sessions/Z", { headers: WATCH })).status).toBe(404);

    const src = (await (await call("/v1/plan/source", { headers: AGENT })).json()) as Record<string, unknown>;
    expect(src.source).toEqual(PLAN.source);
  });

  it("validates the plan", async () => {
    const bad = async (json: unknown) => (await call("/v1/plan", { method: "PUT", headers: AGENT, json })).status;
    expect(await bad({ ...PLAN, sessions: {} })).toBe(400);
    expect(await bad({ ...PLAN, sessions: { A: { name: "x" } } })).toBe(400);
    expect(await bad({ ...PLAN, rotation: ["A", "Q"] })).toBe(400);
    expect(await bad({ ...PLAN, source: "nope" })).toBe(400);
    const res = await call("/v1/plan", { method: "PUT", headers: { ...AGENT, "content-type": "application/json" }, body: "{" });
    expect(res.status).toBe(400);
  });
});

describe("workouts", () => {
  const sets = [
    { k: "A.squat", r: 8, rd: 1, w: 80 },
    { k: "A.squat", r: 7, rd: 2, w: 80 },
    { k: "C.planche", r: 45, rd: 1 },
  ];

  it("accepts the watch history record and is idempotent", async () => {
    const r1 = await call("/v1/workouts", { method: "POST", headers: WATCH, json: workout("A", T0, sets) });
    expect(r1.status).toBe(201);
    const r2 = await call("/v1/workouts", { method: "POST", headers: WATCH, json: workout("A", T0, sets) });
    expect(r2.status).toBe(200);
    expect(((await r2.json()) as { duplicate: boolean }).duplicate).toBe(true);

    const list = (await (await call("/v1/workouts?since=2026-11-01", { headers: AGENT })).json()) as { workouts: any[] };
    expect(list.workouts).toHaveLength(1);
    expect(list.workouts[0].session).toBe("A");
    expect(list.workouts[0].duration_min).toBe(48);
    expect(list.workouts[0].sets).toEqual([
      { exercise: "A.squat", round: 1, reps: 8, weight: 80 },
      { exercise: "A.squat", round: 2, reps: 7, weight: 80 },
      { exercise: "C.planche", round: 1, reps: 45, weight: null },
    ]);
  });

  it("accepts a workout where an exercise was swapped for an alternative, no schema change", async () => {
    await call("/v1/plan", { method: "PUT", headers: AGENT, json: PLAN });
    const alt = "A.squat~hack-squat-machine";
    expect(Object.keys(sA.ex)).toContain(alt);   // the compiled plan names it: "<planned key>~<slug>"
    // Exactly what the watch records: round 1 on the planned squat, rounds 2-3 on the alternative.
    const swapped = [
      { k: "A.squat", r: 8, rd: 1, w: 100 },
      { k: alt, r: 8, rd: 2, w: 120 },
      { k: alt, r: 7, rd: 3, w: 120 },
    ];
    expect((await call("/v1/workouts", { method: "POST", headers: WATCH, json: workout("A", T0, swapped) })).status).toBe(201);

    const list = (await (await call("/v1/workouts?since=2026-11-01", { headers: AGENT })).json()) as { workouts: any[] };
    expect(list.workouts[0].sets.map((s: any) => s.exercise)).toEqual(["A.squat", alt, alt]);

    // Progress is tracked per key: the alternative never mixes into the planned squat's history.
    const ex = (await (await call("/v1/exercises", { headers: AGENT })).json()) as { exercises: any[] };
    const byKey = Object.fromEntries(ex.exercises.map((e) => [e.exercise, e]));
    expect(byKey["A.squat"]).toMatchObject({ name: "Squat", last_weight: 100, last_reps: [8] });
    expect(byKey[alt]).toMatchObject({ name: "Hack squat machine", last_weight: 120, last_reps: [8, 7] });
  });

  it("rejects malformed records", async () => {
    const bad = async (json: unknown) => (await call("/v1/workouts", { method: "POST", headers: WATCH, json })).status;
    expect(await bad({ id: "A", start: T0, dur: 10, sets: "x" })).toBe(400);
    expect(await bad({ id: "A", start: T0, dur: 10, sets: [{ k: "A.squat", r: -1 }] })).toBe(400);
    expect(await bad({ id: "A", start: T0, dur: 10, sets: [{ k: "A.squat", r: 5, w: "heavy" }] })).toBe(400);
    expect(await bad({ id: "", start: T0, dur: 10, sets: [] })).toBe(400);
    expect(await bad({ id: "A", start: 1.5, dur: 10, sets: [] })).toBe(400);
  });

  it("since must be a date", async () => {
    expect((await call("/v1/workouts?since=yesterday", { headers: AGENT })).status).toBe(400);
  });
});

// The copy of the watch's working loads: the watch stores it and reads it back, and an
// emptied watch with no copy yet takes what the received sessions imply by the watch's own progression rule.
describe("loads", () => {
  const read = async (query = "") => (await (await call(`/v1/loads${query}`, { headers: WATCH })).json()) as any;
  const store = async (json: unknown, headers: Record<string, string> = WATCH) => call("/v1/loads", { method: "POST", headers, json });
  const send = (id: string, start: number, sets: unknown[], extra: object = {}) =>
    call("/v1/workouts", { method: "POST", headers: WATCH, json: { ...workout(id, start, sets), ...extra } });
  const rounds = (k: string, w: number | undefined, reps: number[]) => reps.map((r, i) => ({ k, r, rd: i + 1, ...(w === undefined ? {} : { w }) }));

  const COPY = {
    rot: 2,
    x: {
      "A.tractions-lestees": { w: 10, l: [7, 7, 7], lw: 7.5, h: "+2.5 kg, repars a 5 reps", p: true },
      "A.developpe-couche-halteres": { w: 30, l: [8, 7, 6], lw: 30, p: false },
    },
  };

  it("keeps each changed copy and answers with the latest one", async () => {
    const first = (await (await store(COPY)).json()) as { id: number };
    const second = (await (await store({ ...COPY, rot: 0 })).json()) as { id: number };
    expect(second.id).toBeGreaterThan(first.id);
    expect(await read()).toEqual({ id: second.id, rot: 0, x: COPY.x, next: null });
    expect(await read(`?id=${first.id}`)).toEqual({ id: first.id, rot: 2, x: COPY.x, next: null });
    const rows = await env.DB.prepare("SELECT COUNT(*) AS n FROM load_copies").first<{ n: number }>();
    expect(rows!.n).toBe(2);
  });

  // Intent (the beta trial): after the beta empties its own memory, all loads come back. The cable app sends its
  // older, unchanged loads at its start in between, to hand the access over again.
  it("does not take an app's unchanged copy for a newer one than the other app's", async () => {
    const BETA = { ...WATCH, "X-Wtfo-App": "beta" };
    const changed = { ...COPY, x: { ...COPY.x, "A.tractions-lestees": { ...COPY.x["A.tractions-lestees"], w: 12.5 } } };
    const cable = (await (await store(COPY)).json()) as { id: number };
    await store(COPY, BETA);
    const beta = (await (await store(changed, BETA)).json()) as { id: number };
    // the same values in another key order, as a watch's dictionary may give them
    const again = await store({ x: Object.fromEntries(Object.entries(COPY.x).reverse()), rot: COPY.rot });
    expect(await again.json()).toEqual({ id: cable.id });
    expect(await read()).toEqual({ id: beta.id, rot: 2, x: changed.x, next: null });
    // a real change from the cable app is news, also when it returns to values the other app once had
    await store({ ...COPY, rot: 0 });
    const back = (await (await store(COPY)).json()) as { id: number };
    expect(back.id).toBeGreaterThan(beta.id);
    expect((await read()).id).toBe(back.id);
  });

  it("pages a copy of every exercise of the program so each answer stays small", async () => {
    const x: Record<string, unknown> = {};
    for (const key of [sA, sB, sC].flatMap((s) => Object.keys(s.ex))) {
      x[key] = { w: 102.5, l: [12, 12, 12, 12], lw: 102.5, h: "+2.5 kg, repars a 10 reps", p: true };
    }
    const { id } = (await (await store({ rot: 1, x })).json()) as { id: number };
    const got: Record<string, unknown> = {};
    let offset: number | null = 0;
    let pages = 0;
    while (offset !== null) {
      const res = await call(`/v1/loads?id=${id}&offset=${offset}`, { headers: WATCH });
      const text = await res.text();
      expect(text.length).toBeLessThan(8000);
      const part = JSON.parse(text);
      Object.assign(got, part.x);
      offset = part.next;
      pages++;
      // A newer copy stored meanwhile must not mix into the one being read.
      if (pages === 1) await store(COPY);
    }
    expect(pages).toBeGreaterThan(1);
    expect(got).toEqual(x);
  });

  it("stores nothing from an empty or malformed copy", async () => {
    for (const bad of [
      {}, { x: {} }, { rot: -1, x: COPY.x }, { x: { "A.squat": {} } }, { x: { "A.squat": { w: "80" } } },
      { x: { "A.squat": { kg: 80 } } }, { x: { "A squat": { w: 80 } } }, { x: COPY.x, note: "?" },
    ]) {
      expect((await store(bad)).status, JSON.stringify(bad)).toBe(400);
    }
    expect((await store(COPY, {})).status).toBe(401);
    expect((await call("/v1/loads")).status).toBe(401);
    expect((await call("/v1/loads?id=999", { headers: WATCH })).status).toBe(404);
    expect(await read()).toEqual({ id: null, x: {}, next: null });
  });

  it("derives a copy from the sessions received while the watch has sent none", async () => {
    const { version } = (await (await call("/v1/plan", { method: "PUT", headers: AGENT, json: PLAN })).json()) as { version: number };
    await send("A", T0, [
      // every planned set at the top of 5-7: the load goes up one step
      ...rounds("A.tractions-lestees", 7.5, [7, 7, 7]),
      // one set below the top of 6-8
      ...rounds("A.developpe-couche-halteres", 30, [8, 8, 7]),
      // swapped after the first round: the planned squat does not progress, the machine logs on its own
      { k: "A.squat", r: 8, rd: 1, w: 80 },
      { k: "A.squat~hack-squat-machine", r: 8, rd: 2, w: 120 },
      { k: "A.squat~hack-squat-machine", r: 8, rd: 3, w: 120 },
      // bodyweight exercise at the top of 8-12
      ...rounds("A.releves-de-genoux-suspendu", undefined, [12, 12, 12]),
    ], { plan_version: version });
    expect(await read()).toEqual({
      id: null,
      rot: 1,
      next: null,
      x: {
        "A.tractions-lestees": { w: 10, l: [7, 7, 7], lw: 7.5, h: "+2.5 kg, repars a 5 reps", p: true },
        "A.developpe-couche-halteres": { w: 30, l: [8, 8, 7], lw: 30, p: false },
        "A.squat": { w: 80 },
        "A.squat~hack-squat-machine": { w: 120, l: [8, 8], lw: 120, p: false },
        "A.releves-de-genoux-suspendu": { l: [12, 12, 12], h: "Top atteint : rends-le plus dur", p: false },
      },
    });
  });

  // Intent (the approved progression plan): the server's replay learns the watch's try. The first set one step up
  // and the others back at the working weight raise the load only when the first one reaches the bottom of 6-8.
  it("raises a try only when it was held, and keeps the first set's reps after a failed one", async () => {
    const { version } = (await (await call("/v1/plan", { method: "PUT", headers: AGENT, json: PLAN })).json()) as { version: number };
    const bench = "A.developpe-couche-halteres";
    const tried = (first: number) => [
      { k: bench, r: first, rd: 1, w: 32 },
      { k: bench, r: 7, rd: 2, w: 30 },
      { k: bench, r: 6, rd: 3, w: 30 },
    ];
    await send("A", T0, rounds(bench, 30, [7, 7, 7]), { plan_version: version });
    await send("A", T0 + 7 * DAY, tried(5), { plan_version: version });
    expect((await read()).x[bench]).toEqual({ w: 30, l: [7, 7, 6], lw: 30, p: false });
    await send("A", T0 + 14 * DAY, tried(6), { plan_version: version });
    expect((await read()).x[bench]).toEqual({ w: 32, l: [6, 7, 6], lw: 30, h: "+2 kg, repars a 6 reps", p: true });
  });

  it("derives from the sessions in the order they were done, and never from one done without its loads", async () => {
    await call("/v1/plan", { method: "PUT", headers: AGENT, json: PLAN });
    // The later session arrives first, as when the watch uploads an old one late.
    await send("B", T0 + 2 * DAY, []);
    await send("A", T0 + 7 * DAY, rounds("A.developpe-couche-halteres", 32, [6, 6, 6]));
    await send("A", T0, rounds("A.developpe-couche-halteres", 30, [8, 8, 8]));
    await send("C", T0 + 9 * DAY, rounds("A.developpe-couche-halteres", 14, [8, 8, 8]), { loads_pending: true });
    const got = await read();
    expect(got.x["A.developpe-couche-halteres"]).toEqual({ w: 32, l: [6, 6, 6], lw: 32, p: false });
    expect(got.rot).toBe(1);
    expect((await send("A", T0 + 10 * DAY, [], { loads_pending: "yes" })).status).toBe(400);
  });
});

describe("exercises and context", () => {
  it("summarises progress per exercise", async () => {
    await call("/v1/plan", { method: "PUT", headers: AGENT, json: PLAN });
    await call("/v1/workouts", {
      method: "POST", headers: WATCH,
      json: workout("A", T0, [{ k: "A.squat", r: 8, rd: 1, w: 80 }, { k: "A.squat", r: 8, rd: 2, w: 80 }]),
    });
    await call("/v1/workouts", {
      method: "POST", headers: WATCH,
      json: workout("A", T0 + 7 * DAY, [{ k: "A.squat", r: 6, rd: 1, w: 82.5 }, { k: "A.squat", r: 6, rd: 2, w: 82.5 }]),
    });
    const ex = (await (await call("/v1/exercises", { headers: AGENT })).json()) as { exercises: any[] };
    expect(ex.exercises).toEqual([
      {
        exercise: "A.squat", name: "Squat", sessions: 2, last_date: "2026-11-27",
        last_weight: 82.5, last_reps: [6, 6], first_weight: 80, best_weight: 82.5,
      },
    ]);
  });

  it("context gives plan, next session in rotation, workouts and health", async () => {
    const put = await call("/v1/plan", { method: "PUT", headers: AGENT, json: PLAN });
    const version = ((await put.json()) as { version: number }).version;
    let ctx = (await (await call("/v1/context", { headers: AGENT })).json()) as any;
    expect(ctx.next_session).toBe("A");

    const now = Math.floor(Date.now() / 1000);
    await call("/v1/workouts", { method: "POST", headers: WATCH, json: workout("A", now - 3 * DAY, []) });
    await call("/v1/workouts", { method: "POST", headers: WATCH, json: workout("S1", now - DAY, []) });  // bonus: no effect
    const today = new Date().toISOString().slice(0, 10);
    expect((await call(`/v1/health/${today}`, { method: "PUT", headers: AGENT, json: { hrv: 62, sleep_h: 7.4 } })).status).toBe(200);
    await call(`/v1/health/${today}`, { method: "PUT", headers: AGENT, json: { hrv: 64, sleep_h: 7.4 } });

    ctx = await (await call("/v1/context?days=7", { headers: AGENT })).json();
    expect(ctx.plan.version).toBe(version);
    expect(ctx.next_session).toBe("B");
    expect(ctx.workouts.map((w: any) => w.session)).toEqual(["S1", "A"]);
    expect(ctx.health).toEqual([{ date: today, hrv: 64, sleep_h: 7.4 }]);
  });

  it("health date is validated", async () => {
    expect((await call("/v1/health/tomorrow", { method: "PUT", headers: AGENT, json: {} })).status).toBe(400);
  });
});

describe("agenda", () => {
  const Z2 = {
    kind: "run", type: "z2", name: "Zone 2 base", duration_min: 45,
    target: { zone: 2, hr_bpm: [132, 146], pace_s_per_km: [370, 400] }, note: "Nasal breathing",
  };
  const today = async (date: string, headers = WATCH) => (await call(`/v1/today?date=${date}`, { headers })).json() as Promise<any>;

  it("auth matrix: watch reads today, only the agent writes and reads the agenda", async () => {
    const body = { days: [{ date: "2026-12-01", items: [Z2] }] };
    expect((await putAgenda(body, {} as any)).status).toBe(401);
    expect((await putAgenda(body, WATCH)).status).toBe(403);
    expect((await putAgenda(body)).status).toBe(200);
    expect((await call("/v1/agenda", { headers: WATCH })).status).toBe(403);
    expect((await call("/v1/agenda?from=2026-12-01&to=2026-12-02", { headers: AGENT })).status).toBe(200);
    expect((await call("/v1/today?date=2026-12-01")).status).toBe(401);
    expect((await call("/v1/today?date=2026-12-01", { headers: WATCH })).status).toBe(200);
    expect((await call("/v1/today?date=2026-12-01", { headers: AGENT })).status).toBe(200);
    // nothing was written by the rejected watch call
    expect((await call("/v1/today?date=2026-12-01", { headers: WATCH }).then((r) => r.json())) as any).toMatchObject({ items: [{ kind: "run" }] });
  });

  it("stores a run item and serves it to the watch with defaults filled", async () => {
    const res = await putAgenda({ days: [{ date: "2026-12-01", items: [Z2] }] });
    expect(await res.json()).toEqual({ days: 1, items: 1 });
    const t = await today("2026-12-01");
    expect(t.date).toBe("2026-12-01");
    expect(t.plan_version).toBeNull();
    expect(typeof t.updated_at).toBe("string");
    expect(t.items).toEqual([{ ...Z2, id: "2026-12-01-run-1", required: false }]);   // bonus unless the plan says required
    expect((await today("2026-12-02")).items).toEqual([]);
  });

  it("accepts interval steps and a distance based tempo run", async () => {
    const interval = {
      kind: "run", type: "interval", id: "iv1", required: false,
      steps: [
        { t: "warm", dur_s: 600, hr_bpm: [110, 130] },
        { t: "work", reps: 5, dur_s: 240, pace_s_per_km: [295, 305], rec: { dur_s: 90, hr_bpm: [90, 135] } },
        { t: "cool", dur_s: 600 },
      ],
    };
    const tempo = { kind: "run", type: "tempo", distance_m: 8000, target: { pace_s_per_km: [295, 305] } };
    expect((await putAgenda({ days: [{ date: "2026-12-02", items: [interval, tempo] }] })).status).toBe(200);
    const t = await today("2026-12-02");
    expect(t.items[0]).toEqual(interval);
    expect(t.items[1]).toMatchObject({ id: "2026-12-02-run-2", distance_m: 8000, required: false });
  });

  it("rejects bad heart rate, pace, dates and shapes", async () => {
    const run = (extra: Record<string, unknown>) => ({ kind: "run", type: "z2", duration_min: 30, ...extra });
    const bad = async (items: unknown[], date = "2026-12-01") => (await putAgenda({ days: [{ date, items }] })).status;
    // heart rate
    expect(await bad([run({ target: { hr_bpm: [146, 132] } })])).toBe(400);   // low >= high
    expect(await bad([run({ target: { hr_bpm: [140, 140] } })])).toBe(400);
    expect(await bad([run({ target: { hr_bpm: [30, 140] } })])).toBe(400);    // below 40
    expect(await bad([run({ target: { hr_bpm: [120, 250] } })])).toBe(400);   // above 220
    expect(await bad([run({ target: { hr_bpm: [120.5, 140] } })])).toBe(400);
    expect(await bad([run({ target: { hr_bpm: [120] } })])).toBe(400);
    expect(await bad([run({ target: { hr_bpm: ["120", "140"] } })])).toBe(400);
    // pace
    expect(await bad([run({ target: { pace_s_per_km: [400, 370] } })])).toBe(400);  // fast must come first
    expect(await bad([run({ target: { pace_s_per_km: [100, 300] } })])).toBe(400);
    expect(await bad([run({ target: { pace_s_per_km: [300, 1000] } })])).toBe(400);
    // zone, type, kind, extent
    expect(await bad([run({ target: { zone: 6 } })])).toBe(400);
    expect(await bad([run({ type: "sprint" })])).toBe(400);
    expect(await bad([{ kind: "swim" }])).toBe(400);
    expect(await bad([{ kind: "run", type: "z2" }])).toBe(400);                      // no duration or distance
    expect(await bad([run({ distance_m: 5000 })])).toBe(400);                        // both
    expect(await bad([run({ duration_min: 0 })])).toBe(400);
    expect(await bad([run({ duration_min: 601 })])).toBe(400);
    expect(await bad([run({ duration_min: undefined, distance_m: 100001 })])).toBe(400);
    expect(await bad([run({ steps: [{ t: "work", dur_s: 36001 }] })])).toBe(400);
    expect(await bad([run({ steps: [{ t: "work", dist_m: 100001 }] })])).toBe(400);
    expect(await bad([run({ steps: [{ t: "work", reps: 51, dur_s: 60, rec: { dur_s: 30 } }] })])).toBe(400);
    expect(await bad([run({ required: "yes" })])).toBe(400);
    expect(await bad([run({ pace: "fast" })])).toBe(400);                            // unknown field
    expect(await bad([run({ steps: [] })])).toBe(400);
    expect(await bad([run({ steps: [{ t: "work" }] })])).toBe(400);                  // step without extent
    expect(await bad([run({ steps: Array.from({ length: 13 }, () => ({ t: "work", dur_s: 60 })) })])).toBe(400);
    expect(await bad([run({ steps: [{ t: "work", dur_s: 60, rec: { dur_s: 30 } }] })])).toBe(400);  // rec needs reps
    expect(await bad([run({ id: "a b" })])).toBe(400);
    expect(await bad([run({ id: "x" }), run({ id: "x" })])).toBe(400);               // duplicate ids
    expect(await bad(Array.from({ length: 11 }, () => run({})))).toBe(400);
    // dates
    expect(await bad([run({})], "2026-02-30")).toBe(400);
    expect(await bad([run({})], "2026-13-01")).toBe(400);
    expect(await bad([run({})], "2026-1-5")).toBe(400);
    expect(await bad([run({})], "tomorrow")).toBe(400);
    expect((await putAgenda({ days: [{ items: [run({})] }] })).status).toBe(400);
    expect((await putAgenda({ days: [] })).status).toBe(400);
    expect((await putAgenda({})).status).toBe(400);
    expect((await putAgenda({ days: [{ date: "2026-12-01", items: [] }, { date: "2026-12-01", items: [] }] })).status).toBe(400);
    expect((await call("/v1/agenda", { method: "PUT", headers: { ...AGENT, "content-type": "application/json" }, body: "{" })).status).toBe(400);
    // nothing leaked into the agenda
    expect((await call("/v1/agenda?from=2026-01-01&to=2026-12-31", { headers: AGENT }).then((r) => r.json())) as any).toMatchObject({ days: [] });
  });

  it("accepts leap day and rejects it in a non leap year", async () => {
    expect((await putAgenda({ days: [{ date: "2028-02-29", items: [Z2] }] })).status).toBe(200);
    expect((await putAgenda({ days: [{ date: "2027-02-29", items: [Z2] }] })).status).toBe(400);
  });

  it("replaces a day atomically: a rejected request changes nothing, a good one leaves no old slots", async () => {
    const strength = { kind: "strength", ref: "A" };
    await putAgenda({ days: [{ date: "2026-12-01", items: [Z2, strength] }, { date: "2026-12-02", items: [Z2] }] });

    // second day invalid: the valid first day must not be touched either
    const res = await putAgenda({ days: [{ date: "2026-12-01", items: [] }, { date: "2026-12-02", items: [{ kind: "run", type: "z2" }] }] });
    expect(res.status).toBe(400);
    expect((await today("2026-12-01")).items).toHaveLength(2);
    expect((await today("2026-12-02")).items).toHaveLength(1);

    // shrinking a day drops the extra slot, other days stay
    const ok = await putAgenda({ days: [{ date: "2026-12-01", items: [{ kind: "run", type: "easy", duration_min: 30 }] }] });
    expect(await ok.json()).toEqual({ days: 1, items: 1 });
    const t1 = await today("2026-12-01");
    expect(t1.items).toHaveLength(1);
    expect(t1.items[0]).toMatchObject({ type: "easy", duration_min: 30 });
    expect((await today("2026-12-02")).items).toHaveLength(1);

    // empty items clears the day
    await putAgenda({ days: [{ date: "2026-12-02", items: [] }] });
    expect((await today("2026-12-02")).items).toEqual([]);
  });

  it("resolves strength ref next with the rotation, and a fixed ref to its name", async () => {
    const version = ((await (await call("/v1/plan", { method: "PUT", headers: AGENT, json: PLAN })).json()) as { version: number }).version;
    await putAgenda({ days: [{ date: "2026-12-01", items: [{ kind: "strength", ref: "next" }, { kind: "strength", ref: "C" }, { kind: "strength", ref: "Q" }] }] });
    let t = await today("2026-12-01");
    expect(t.plan_version).toBe(version);
    expect(t.items[0]).toMatchObject({ kind: "strength", ref: "next", session: "A", name: (sA as any).name });
    expect(t.items[1]).toMatchObject({ ref: "C", session: "C", name: (sC as any).name });
    expect(t.items[2]).toMatchObject({ ref: "Q", session: "Q", name: null });   // unknown to the plan: reported, not an error

    const now = Math.floor(Date.now() / 1000);
    await call("/v1/workouts", { method: "POST", headers: WATCH, json: workout("A", now - DAY, []) });
    t = await today("2026-12-01");
    expect(t.items[0]).toMatchObject({ session: "B", name: (sB as any).name });
    await call("/v1/workouts", { method: "POST", headers: WATCH, json: workout("C", now, []) });
    expect((await today("2026-12-01")).items[0]).toMatchObject({ session: "A" });   // rotation wraps
  });

  it("strength ref next has no session before any plan", async () => {
    await putAgenda({ days: [{ date: "2026-12-01", items: [{ kind: "strength" }] }] });
    expect((await today("2026-12-01")).items[0]).toMatchObject({ ref: "next", session: null, name: null });
  });

  it("date boundaries: the watch's own date picks the day, inclusive range edges, no UTC drift", async () => {
    await putAgenda({
      days: [
        { date: "2026-12-31", items: [Z2] },
        { date: "2027-01-01", items: [{ kind: "run", type: "easy", duration_min: 20 }] },
      ],
    });
    expect((await today("2026-12-31")).items[0].type).toBe("z2");
    expect((await today("2027-01-01")).items[0].type).toBe("easy");   // year boundary
    expect((await today("2026-12-30")).items).toEqual([]);

    const range = async (q: string) => (await (await call(`/v1/agenda${q}`, { headers: AGENT })).json()) as any;
    expect((await range("?from=2026-12-31&to=2026-12-31")).days.map((d: any) => d.date)).toEqual(["2026-12-31"]);
    expect((await range("?from=2026-12-31&to=2027-01-01")).days.map((d: any) => d.date)).toEqual(["2026-12-31", "2027-01-01"]);
    expect((await range("?from=2027-01-01&to=2027-01-05")).days.map((d: any) => d.date)).toEqual(["2027-01-01"]);
    // ref next is returned unresolved to the agent
    await putAgenda({ days: [{ date: "2027-01-02", items: [{ kind: "strength", ref: "next" }] }] });
    expect((await range("?from=2027-01-02&to=2027-01-02")).days[0].items).toEqual([{ kind: "strength", ref: "next" }]);
  });

  it("today and agenda queries are validated", async () => {
    expect((await call("/v1/today", { headers: WATCH })).status).toBe(400);   // no UTC guessing for the watch
    expect((await call("/v1/today?date=2026-02-30", { headers: WATCH })).status).toBe(400);
    expect((await call("/v1/today?date=today", { headers: WATCH })).status).toBe(400);
    expect((await call("/v1/agenda?from=2026-12-05&to=2026-12-01", { headers: AGENT })).status).toBe(400);
    expect((await call("/v1/agenda?from=2026-02-30", { headers: AGENT })).status).toBe(400);
    expect((await call("/v1/agenda?from=2026-01-01&to=2028-01-01", { headers: AGENT })).status).toBe(400);
  });

  it("agenda read defaults to today..+14 days", async () => {
    const res = (await (await call("/v1/agenda", { headers: AGENT })).json()) as any;
    expect(res.from).toMatch(/^\d{4}-\d{2}-\d{2}$/);
    expect(Date.parse(res.to) - Date.parse(res.from)).toBe(14 * 86400_000);
    expect(res.days).toEqual([]);
  });

  describe("run distance cap", () => {
    const run = (extra: Record<string, unknown> = {}) => ({ kind: "run", type: "easy", id: "easy", duration_min: 35, ...extra });
    const bad = async (items: unknown[]) => (await putAgenda({ days: [{ date: "2026-12-08", items }] })).status;

    it("keeps max_distance_m next to a duration and a heart-rate band, and serves it to the watch", async () => {
      const easy = run({ max_distance_m: 7000, target: { hr_bpm: [110, 150] }, required: true, note: "7 km maximum" });
      expect((await putAgenda({ days: [{ date: "2026-12-08", items: [easy] }] })).status).toBe(200);
      expect((await today("2026-12-08")).items[0]).toEqual(easy);
      expect(await bad([run({ max_distance_m: 1 })])).toBe(200);
      expect(await bad([run({ max_distance_m: 100000 })])).toBe(200);
      // also next to interval steps
      expect(await bad([{ kind: "run", type: "interval", id: "iv", max_distance_m: 7000, steps: [{ t: "work", dur_s: 60 }] }])).toBe(200);
    });

    it("rejects a bad cap with 400, never clamping, and a cap next to a planned distance", async () => {
      expect(await bad([run({ max_distance_m: 0 })])).toBe(400);
      expect(await bad([run({ max_distance_m: 100001 })])).toBe(400);
      expect(await bad([run({ max_distance_m: 7.5 })])).toBe(400);
      expect(await bad([run({ max_distance_m: "7000" })])).toBe(400);
      expect(await bad([run({ max_distance_m: -1 })])).toBe(400);
      expect(await bad([run({ duration_min: undefined, distance_m: 5000, max_distance_m: 7000 })])).toBe(400);
      expect((await today("2026-12-08")).items).toEqual([]);
    });
  });

  describe("cardio items", () => {
    const MODALITIES = ["swim", "skierg", "bike", "indoor-bike", "elliptical", "stairs", "rower", "yoga", "mobility", "class", "other"];
    const cardio = (extra: Record<string, unknown> = {}) => ({ kind: "cardio", modality: "bike", duration_min: 30, ...extra });
    const bad = async (items: unknown[]) => (await putAgenda({ days: [{ date: "2026-12-03", items }] })).status;

    it("accepts every modality and serves it unchanged to the watch, with defaults filled", async () => {
      // a day holds at most MAX_ITEMS_PER_DAY items, so the modalities are split over two days
      const days = [MODALITIES.slice(0, 10), MODALITIES.slice(10)].map((mods, d) => ({
        date: `2026-12-0${3 + d}`, mods, items: mods.map((modality) => cardio({ modality })),
      }));
      expect(await (await putAgenda({ days: days.map(({ date, items }) => ({ date, items })) })).json()).toEqual({ days: 2, items: MODALITIES.length });
      for (const { date, mods } of days) {
        const t = await today(date);
        expect(t.items).toHaveLength(mods.length);
        t.items.forEach((it: any, i: number) => {
          expect(it).toEqual({ kind: "cardio", id: `${date}-cardio-${i + 1}`, modality: mods[i], duration_min: 30, required: false });
        });
      }
    });

    it("keeps every optional field, accepts distance, and reads back through agenda, today and context", async () => {
      const full = {
        kind: "cardio", id: "legs-tired", modality: "skierg", name: "Easy SkiErg", distance_m: 5000,
        target: { zone: 2, hr_bpm: [120, 140] }, note: "After heavy squats", required: false, low_impact: true,
      };
      const start = ((await (await call("/v1/agenda", { headers: AGENT })).json()) as any).from as string;
      const day = new Date(Date.parse(`${start}T00:00:00Z`) + 2 * DAY * 1000).toISOString().slice(0, 10);
      await putAgenda({ days: [{ date: day, items: [full, Z2] }] });
      expect((await today(day)).items[0]).toEqual(full);
      const agenda = (await (await call(`/v1/agenda?from=${day}&to=${day}`, { headers: AGENT })).json()) as any;
      expect(agenda.days[0].items[0]).toEqual(full);
      expect(agenda.days[0].items[1]).toMatchObject({ kind: "run", type: "z2" });   // run unchanged next to it
      const ctx = (await (await call("/v1/context", { headers: AGENT })).json()) as any;
      // context adds the per-item status to the stored item
      expect(ctx.agenda.days[0].items[0]).toEqual({ ...full, status: "pending", owed: false });
    });

    it("rejects a bad modality, a bad extent, a bad target and unknown keys with 400, never clamping", async () => {
      expect(await bad([cardio({ modality: "diving" })])).toBe(400);
      expect(await bad([{ kind: "cardio", duration_min: 30 }])).toBe(400);               // no modality
      expect(await bad([cardio({ distance_m: 5000 })])).toBe(400);                       // both extents
      expect(await bad([{ kind: "cardio", modality: "bike" }])).toBe(400);               // no extent
      expect(await bad([cardio({ duration_min: 0 })])).toBe(400);
      expect(await bad([cardio({ duration_min: 601 })])).toBe(400);
      expect(await bad([cardio({ duration_min: undefined, distance_m: 100001 })])).toBe(400);
      expect(await bad([cardio({ target: { hr_bpm: [150, 130] } })])).toBe(400);         // low >= high
      expect(await bad([cardio({ target: { hr_bpm: [140, 140] } })])).toBe(400);
      expect(await bad([cardio({ target: { hr_bpm: [30, 140] } })])).toBe(400);
      expect(await bad([cardio({ target: { hr_bpm: [120, 250] } })])).toBe(400);
      expect(await bad([cardio({ target: { hr_bpm: [120] } })])).toBe(400);
      expect(await bad([cardio({ target: { zone: 0 } })])).toBe(400);
      expect(await bad([cardio({ target: { zone: 6 } })])).toBe(400);
      expect(await bad([cardio({ target: { pace_s_per_km: [300, 400] } })])).toBe(400);  // pace is for runs
      expect(await bad([cardio({ note: "x".repeat(501) })])).toBe(400);
      expect(await bad([cardio({ required: "yes" })])).toBe(400);
      expect(await bad([cardio({ low_impact: "yes" })])).toBe(400);
      expect(await bad([cardio({ steps: [{ t: "work", dur_s: 60, pace_s_per_km: [300, 400] }] })])).toBe(400);  // no pace on a bike
      expect(await bad([cardio({ steps: [{ t: "work", reps: 4, dur_s: 240, rec: { dur_s: 180, pace_s_per_km: [300, 400] } }] })])).toBe(400);
      expect(await bad([cardio({ steps: [{ t: "sprint", dur_s: 60 }] })])).toBe(400);    // unknown step type
      expect(await bad([cardio({ steps: [{ t: "work" }] })])).toBe(400);                 // a step needs dur_s or dist_m
      expect(await bad([cardio({ steps: [] })])).toBe(400);
      expect(await bad([cardio({ steps: Array.from({ length: 13 }, () => ({ t: "work", dur_s: 60 })) })])).toBe(400);
      expect(await bad([cardio({ max_distance_m: 5000 })])).toBe(400);                   // the cap is for runs
      expect(await bad([cardio({ type: "z2" })])).toBe(400);
      expect(await bad([cardio({ id: "a b" })])).toBe(400);
      expect(await bad([cardio({ name: "" })])).toBe(400);
      // nothing was stored
      expect((await today("2026-12-03")).items).toEqual([]);
    });

    it("takes interval steps like a run, without pace, and the steps carry the duration", async () => {
      const hiit = {
        kind: "cardio", modality: "indoor-bike", id: "hiit", name: "4 x 4 min", required: false, low_impact: true,
        steps: [
          { t: "warm", dur_s: 600, hr_bpm: [100, 140] },
          { t: "work", reps: 4, dur_s: 240, hr_bpm: [181, 200], rec: { dur_s: 180, hr_bpm: [100, 140] } },
          { t: "cool", dur_s: 300, hr_bpm: [90, 130] },
        ],
      };
      expect((await putAgenda({ days: [{ date: "2026-12-05", items: [hiit] }] })).status).toBe(200);
      expect((await today("2026-12-05")).items[0]).toEqual(hiit);
      // with a duration next to the steps is fine too, both extents at once is not
      expect(await bad([{ ...hiit, duration_min: 43 }])).toBe(200);
      expect(await bad([{ ...hiit, duration_min: 43, distance_m: 20000 }])).toBe(400);
    });

    it("yoga, mobility and a group class are plain optional items: a duration, an optional band, required or not", async () => {
      const items = [
        { kind: "cardio", modality: "yoga", id: "yoga", name: "Yoga", duration_min: 45, required: false, low_impact: true, target: { zone: 1 } },
        { kind: "cardio", modality: "mobility", id: "mobility", duration_min: 15, required: false },
        { kind: "cardio", modality: "class", id: "hyrox", name: "Hyrox", duration_min: 60, required: false, target: { zone: 4, hr_bpm: [150, 190] } },
        { kind: "cardio", modality: "indoor-bike", id: "rpm", name: "RPM", duration_min: 45, required: false },
      ];
      expect((await putAgenda({ days: [{ date: "2026-12-05", items }] })).status).toBe(200);
      expect((await today("2026-12-05")).items).toEqual(items);
    });

    it("accepts the limits themselves and a note of exactly 500 chars", async () => {
      expect(await bad([cardio({ duration_min: 600, note: "x".repeat(500), target: { zone: 5, hr_bpm: [40, 220] } })])).toBe(200);
      expect(await bad([cardio({ duration_min: undefined, distance_m: 100000 })])).toBe(200);
    });

    it("item ids are unique per day across run and cardio items", async () => {
      const run = { kind: "run", type: "z2", duration_min: 30 };
      expect(await bad([cardio({ id: "x" }), cardio({ id: "x" })])).toBe(400);
      expect(await bad([cardio({ id: "x" }), { ...run, id: "x" }])).toBe(400);
      expect(await bad([{ ...run, id: "x" }, cardio({ id: "x" })])).toBe(400);
      expect(await bad([cardio({ id: "x" }), cardio({ id: "y" }), { ...run, id: "z" }])).toBe(200);
      // the same id on another day is fine
      expect((await putAgenda({ days: [{ date: "2026-12-04", items: [cardio({ id: "x" })] }] })).status).toBe(200);
    });

    it("the watch token can read cardio but not write it", async () => {
      const body = { days: [{ date: "2026-12-03", items: [cardio()] }] };
      expect((await putAgenda(body, WATCH)).status).toBe(403);
      expect((await today("2026-12-03")).items).toEqual([]);
      expect((await putAgenda(body)).status).toBe(200);
      const res = await call("/v1/today?date=2026-12-03", { headers: WATCH });
      expect(res.status).toBe(200);
      expect(((await res.json()) as any).items[0]).toMatchObject({ kind: "cardio", modality: "bike" });
      expect((await call("/v1/agenda", { headers: WATCH })).status).toBe(403);
    });
  });

  it("context carries the next 7 days of agenda and keeps its old fields", async () => {
    const start = ((await (await call("/v1/agenda", { headers: AGENT })).json()) as any).from as string;
    const inWindow = new Date(Date.parse(`${start}T00:00:00Z`) + 3 * DAY * 1000).toISOString().slice(0, 10);
    const outside = new Date(Date.parse(`${start}T00:00:00Z`) + 9 * DAY * 1000).toISOString().slice(0, 10);
    await putAgenda({ days: [{ date: inWindow, items: [Z2] }, { date: outside, items: [Z2] }] });
    const ctx = (await (await call("/v1/context", { headers: AGENT })).json()) as any;
    expect(ctx.agenda.from).toBe(start);
    expect(ctx.agenda.days.map((d: any) => d.date)).toEqual([inWindow]);
    expect(ctx.agenda.days[0].items[0]).toMatchObject({ kind: "run", type: "z2" });
    for (const k of ["generated_at", "window_days", "plan", "next_session", "workouts", "exercises", "health"]) {
      expect(ctx).toHaveProperty(k);
    }
  });
});

describe("endurance agenda file (profiles/author/agendas/agenda_2026-12-07.json)", () => {
  // The file is plain JSON of several item shapes: type it loosely, the Worker is what validates it.
  const FILE = ENDURANCE_AGENDA as { days: { date: string; items: Record<string, any>[] }[] };
  const itemCount = FILE.days.reduce((n, d) => n + d.items.length, 0);

  it("is accepted as is by PUT /v1/agenda, which is what `wtfo agenda push` sends", async () => {
    const res = await putAgenda(ENDURANCE_AGENDA);
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ days: 28, items: itemCount });
  });

  it("reads back item for item, required and bonus told apart, strength refs resolved for the watch", async () => {
    await putAgenda(ENDURANCE_AGENDA);
    const back = (await (await call("/v1/agenda?from=2026-12-07&to=2027-01-03", { headers: AGENT })).json()) as any;
    expect(back.days).toEqual(ENDURANCE_AGENDA.days);
    const items = back.days.flatMap((d: any) => d.items);
    const required = items.filter((i: any) => i.kind === "strength" || i.required === true);
    expect(required).toHaveLength(16); // 3 strength + 1 easy run, 4 weeks
    expect(items.filter((i: any) => i.kind !== "strength" && i.required === false)).toHaveLength(items.length - 16);
    const monday = (await (await call("/v1/today?date=2026-12-07", { headers: WATCH })).json()) as any;
    expect(monday.items).toEqual([{ kind: "strength", ref: "next", note: "Full body (rotation A-B-C)", session: null, name: null }]);
    const tuesday = (await (await call("/v1/today?date=2026-12-08", { headers: WATCH })).json()) as any;
    expect(tuesday.items[0]).toMatchObject({ kind: "run", type: "easy", required: true, max_distance_m: 7000, target: { hr_bpm: [110, 150] } });
  });

  it("uses every kind the plan needs: capped easy run, intervals off the feet, long ride, mini-run, yoga, group class", async () => {
    const items = FILE.days.flatMap((d) => d.items);
    const has = (f: (i: any) => boolean) => items.some(f);
    expect(has((i) => i.kind === "run" && i.required === true && i.max_distance_m === 7000 && i.target.hr_bpm[1] === 150)).toBe(true);
    expect(has((i) => i.kind === "cardio" && Array.isArray(i.steps) && i.steps.some((s: any) => s.reps === 4 && s.dur_s === 240 && s.hr_bpm[0] === 181))).toBe(true);
    expect(has((i) => i.kind === "cardio" && i.modality === "bike" && i.required === false && i.target.hr_bpm[1] === 146)).toBe(true);
    expect(has((i) => i.kind === "run" && i.required === false && i.duration_min <= 20)).toBe(true);
    expect(has((i) => i.kind === "cardio" && i.modality === "yoga" && i.required === false)).toBe(true);
    expect(has((i) => i.kind === "cardio" && i.modality === "class" && i.required === false)).toBe(true);
  });
});

describe("January agenda file (profiles/author/agendas/agenda_2027-01-04.json)", () => {
  beforeEach(async () => {
    const limit = { value: 7000, until: "2027-01-15", note: "sandals" };
    expect((await call("/v1/limits/run_max_distance_m", { method: "PUT", headers: AGENT, json: limit })).status).toBe(200);
  });

  it("is accepted as is: 7000 m runs under the 7000 m limit until 2027-01-15, longer ceilings after it", async () => {
    const file = JANUARY_AGENDA as { days: { date: string; items: Record<string, any>[] }[] };
    const res = await putAgenda(file);
    expect(res.status).toBe(200);
    const items = file.days.flatMap((d) => d.items);
    expect(await res.json()).toEqual({ days: 28, items: items.length });
    const back = (await (await call("/v1/agenda?from=2027-01-19&to=2027-01-26", { headers: AGENT })).json()) as any;
    const ceilings = back.days.flatMap((d: any) => d.items).filter((i: any) => i.id?.endsWith("easy-run")).map((i: any) => i.max_distance_m);
    expect(ceilings).toEqual([7700, 8470]);
  });

  it("is refused if a run on 2027-01-12 asks for 7700 m, the seeded 7000 m limit still applying", async () => {
    const copy = structuredClone(JANUARY_AGENDA) as any;
    copy.days.find((d: any) => d.date === "2027-01-12").items.find((i: any) => i.id?.endsWith("easy-run")).max_distance_m = 7700;
    expect((await putAgenda(copy)).status).toBe(400);
  });
});

// Intent: the day's first planned run is served as a Garmin FIT workout file a watch app can hand to native Run.
describe("run workout file (GET /v1/today/run.fit)", () => {
  const DAY_OF_RUN = "2027-01-05";
  const file = JANUARY_AGENDA as { days: { date: string; items: Record<string, any>[] }[] };
  const itemOn = (date: string, kind: string) => file.days.find((d) => d.date === date)!.items.find((i) => i.kind === kind)!;
  const EASY = itemOn(DAY_OF_RUN, "run");
  const HIIT = itemOn("2027-01-09", "cardio");   // the agenda's 4 x 4 min, on a bike: its steps are reused for a run

  const get = (date: string, headers: Record<string, string> = WATCH) => call(`/v1/today/run.fit?date=${date}`, { headers });

  async function decode(res: Response) {
    expect(res.status).toBe(200);
    expect(res.headers.get("content-type")).toBe("application/vnd.ant.fit");
    const decoder = new Decoder(Stream.fromByteArray([...new Uint8Array(await res.arrayBuffer())]));
    expect(decoder.checkIntegrity()).toBe(true);
    const { messages, errors } = decoder.read();
    expect(errors).toEqual([]);
    return messages as { fileIdMesgs: any[]; workoutMesgs: any[]; workoutStepMesgs: any[] };
  }

  async function planned(...items: Record<string, unknown>[]) {
    expect((await putAgenda({ days: [{ date: DAY_OF_RUN, items }] })).status).toBe(200);
    return decode(await get(DAY_OF_RUN));
  }

  it("serves the author's real agenda run, with its heart-rate band, distance cap and note", async () => {
    expect((await putAgenda(file)).status).toBe(200);
    const fit = await decode(await get(DAY_OF_RUN));
    expect(fit.fileIdMesgs[0]).toMatchObject({ type: "workout" });
    expect(fit.workoutMesgs).toHaveLength(1);
    expect(fit.workoutMesgs[0]).toMatchObject({ sport: "running", wktName: EASY.name, numValidSteps: 1 });
    expect(fit.workoutStepMesgs).toHaveLength(1);
    expect(fit.workoutStepMesgs[0]).toMatchObject({
      messageIndex: 0, wktStepName: EASY.name, intensity: "active",
      durationType: "time", durationTime: 35 * 60,
      targetType: "heartRate", customTargetHeartRateLow: 110 + 100, customTargetHeartRateHigh: 150 + 100,
      notes: `Max 7000 m. ${EASY.note}`,
    });
  });

  it("follows the day rule and tokens of GET /v1/today, and answers 404 on a day without a run", async () => {
    expect((await putAgenda(file)).status).toBe(200);
    expect((await get(DAY_OF_RUN, WATCH)).status).toBe(200);
    expect((await get(DAY_OF_RUN, AGENT)).status).toBe(200);
    expect((await get(DAY_OF_RUN, {})).status).toBe(401);
    expect((await call("/v1/today/run.fit", { headers: WATCH })).status).toBe(400);
    expect((await get("2027-02-30")).status).toBe(400);
    expect((await get("2027-01-09")).status).toBe(404);   // cardio only
    expect((await get("2027-03-01")).status).toBe(404);   // nothing planned
  });

  it("takes the first run of the day, past the items before it", async () => {
    const fit = await planned({ kind: "strength", ref: "next" }, EASY, { ...EASY, id: "second", name: "Second run" });
    expect(fit.workoutMesgs[0].wktName).toBe(EASY.name);
  });

  it("writes intervals as one message per step and a repeat step naming the first step and the count", async () => {
    const fit = await planned({ kind: "run", type: "interval", name: HIIT.name, max_distance_m: 7000, steps: HIIT.steps });
    const [warm, work, rec, repeat, cool] = fit.workoutStepMesgs;
    expect(fit.workoutStepMesgs.map((s) => s.messageIndex)).toEqual([0, 1, 2, 3, 4]);
    expect(fit.workoutMesgs[0].numValidSteps).toBe(5);
    expect(warm).toMatchObject({ intensity: "warmup", durationTime: 600, customTargetHeartRateLow: 200, customTargetHeartRateHigh: 240, notes: "Max 7000 m." });
    expect(work).toMatchObject({ intensity: "active", durationTime: 240, customTargetHeartRateLow: 281, customTargetHeartRateHigh: 300 });
    expect(rec).toMatchObject({ intensity: "recovery", durationTime: 180, customTargetHeartRateLow: 200, customTargetHeartRateHigh: 240 });
    expect(repeat).toMatchObject({ durationType: "repeatUntilStepsCmplt", durationStep: 1, repeatSteps: 4 });
    expect(cool).toMatchObject({ intensity: "cooldown", durationTime: 300, customTargetHeartRateLow: 190, customTargetHeartRateHigh: 230 });
  });

  it("repeats a step that has no recovery on its own", async () => {
    const { rec, ...work } = HIIT.steps[1];
    const fit = await planned({ kind: "run", type: "interval", max_distance_m: 7000, steps: [HIIT.steps[0], work] });
    expect(fit.workoutStepMesgs).toHaveLength(3);
    expect(fit.workoutStepMesgs[2]).toMatchObject({ durationType: "repeatUntilStepsCmplt", durationStep: 1, repeatSteps: 4 });
  });

  it("writes a run by distance with a pace band as centimetres and a speed target in mm/s", async () => {
    const fit = await planned({ kind: "run", type: "tempo", name: "5 km allure", distance_m: 5000, target: { pace_s_per_km: [330, 360] } });
    const step = fit.workoutStepMesgs[0];
    // the decoder gives metres and metres per second back from the stored centimetres and mm/s
    expect(step).toMatchObject({ durationType: "distance", durationDistance: 5000, targetType: "speed" });
    expect(step.customTargetSpeedLow).toBe(2.778);
    expect(step.customTargetSpeedHigh).toBe(3.03);
    expect(step.notes).toBeUndefined();
  });

  it("writes a zone-only target as that heart-rate zone, and no target as an open step", async () => {
    const zone = await planned({ kind: "run", type: "z2", duration_min: 30, max_distance_m: 7000, target: { zone: 2 } });
    expect(zone.workoutStepMesgs[0]).toMatchObject({ targetType: "heartRate", targetHrZone: 2 });
    const open = await planned({ kind: "run", type: "free", duration_min: 30, max_distance_m: 7000 });
    expect(open.workoutStepMesgs[0]).toMatchObject({ targetType: "open" });
    expect(open.workoutMesgs[0].wktName).toBe("Course");
  });

  it("cuts the middle of a note longer than a FIT field, keeping the cap and the stop-on-pain sentence", async () => {
    expect((await putAgenda(file)).status).toBe(200);
    const run = itemOn("2027-01-26", "run");
    const [head, tail] = (await decode(await get("2027-01-26"))).workoutStepMesgs[0].notes.split(" ... ");
    expect(`Max ${run.max_distance_m} m. ${run.note}`.startsWith(head)).toBe(true);
    expect(head.startsWith(`Max ${run.max_distance_m} m. `)).toBe(true);
    expect(run.note.endsWith(tail)).toBe(true);
    expect(tail.endsWith("Douleur au pied, mollet ou tendon d'Achille : on coupe.")).toBe(true);
    expect(new TextEncoder().encode(`${head} ... ${tail}`).length).toBeLessThanOrEqual(254);
  });

  it("cuts a long note between two characters", async () => {
    // three bytes each, so that 124 bytes from either end stop inside a character
    const notes = (await planned({ ...EASY, note: "€".repeat(200) })).workoutStepMesgs[0].notes;
    expect(notes).toBe(`Max 7000 m. ${"€".repeat(37)} ... ${"€".repeat(41)}`);
  });
});

// ---- foundation versus bonus, past days, agenda history, limits (VISION.md) -----------------------------------------

// A fixed "now" for the tests that depend on today: Tuesday 2026-12-01, 11:00 in Paris.
const NOW = "2026-12-01T10:00:00Z";
const TODAY = "2026-12-01";
const clockAt = (iso: string) => {
  vi.useFakeTimers({ toFake: ["Date"] });
  vi.setSystemTime(new Date(iso));
};
const ctxOf = async () => (await (await call("/v1/context", { headers: AGENT })).json()) as any;
const agendaOf = async (from: string, to = from) => ((await (await call(`/v1/agenda?from=${from}&to=${to}`, { headers: AGENT })).json()) as any).days as any[];
const historyOf = async (q = "") => (await (await call(`/v1/agenda/history${q}`, { headers: AGENT })).json()) as any;
const afterDays = (d: string, n: number) => new Date(Date.parse(`${d}T00:00:00Z`) + n * DAY * 1000).toISOString().slice(0, 10);

describe("foundation versus bonus", () => {
  beforeEach(() => clockAt(NOW));
  afterEach(() => vi.useRealTimers());
  const EASY = { kind: "run", type: "easy", id: "easy", duration_min: 35, max_distance_m: 7000 };

  it("a run or cardio item is bonus unless the plan says required: true; strength is always foundation", async () => {
    const day = afterDays(TODAY, 1);
    const items = [
      EASY,
      { ...EASY, id: "easy-req", required: true },
      { ...EASY, id: "easy-opt", required: false },
      { kind: "cardio", modality: "bike", id: "ride", duration_min: 60 },
      { kind: "cardio", modality: "bike", id: "ride-req", duration_min: 60, required: true },
      { kind: "strength", ref: "A" },
    ];
    expect((await putAgenda({ days: [{ date: day, items }] })).status).toBe(200);
    const stored = (await agendaOf(day))[0].items;
    expect(stored.map((i: any) => i.required)).toEqual([false, true, false, false, true, undefined]);
    const watch = ((await (await call(`/v1/today?date=${day}`, { headers: WATCH })).json()) as any).items;
    expect(watch.map((i: any) => i.required)).toEqual([false, true, false, false, true, undefined]);
  });

  it("items stored before the default changed stay readable, and an item with no flag counts as bonus", async () => {
    // rows as the old code wrote them: the default (true) was written into the item
    const legacy = { kind: "run", id: "old-run", type: "z2", duration_min: 30, required: true };
    const bare = { kind: "cardio", id: "old-ride", modality: "bike", duration_min: 30 };
    const day = afterDays(TODAY, 2);
    await env.DB.batch([
      env.DB.prepare("INSERT INTO agenda (date, slot, item, updated_at) VALUES (?, 0, ?, ?)").bind(day, JSON.stringify(legacy), "2026-11-30T00:00:00Z"),
      env.DB.prepare("INSERT INTO agenda (date, slot, item, updated_at) VALUES (?, 1, ?, ?)").bind(day, JSON.stringify(bare), "2026-11-30T00:00:00Z"),
    ]);
    expect((await agendaOf(day))[0].items).toEqual([legacy, bare]);
    expect(((await (await call(`/v1/today?date=${day}`, { headers: WATCH })).json()) as any).items).toEqual([legacy, bare]);
    const c = await ctxOf();
    const items = c.agenda.days.find((d: any) => d.date === day).items;
    expect(items.map((i: any) => [i.id, i.required, i.owed])).toEqual([["old-run", true, false], ["old-ride", false, false]]);
  });

  it("context tells a skipped foundation session (to reschedule) from a skipped bonus (never owed)", async () => {
    const [d1, d2] = [afterDays(TODAY, 1), afterDays(TODAY, 2)];
    await call("/v1/plan", { method: "PUT", headers: AGENT, json: PLAN });
    await putAgenda({
      days: [
        { date: d1, items: [{ kind: "strength", ref: "next" }, { ...EASY, required: true }] },
        { date: d2, items: [{ kind: "cardio", modality: "indoor-bike", id: "hiit", duration_min: 45, required: false }, { ...EASY, id: "mini" }] },
      ],
    });
    // those days are over, nothing was done
    clockAt(afterDays(TODAY, 4) + "T10:00:00Z");
    const c = await ctxOf();
    const one = c.agenda.recent.days.find((d: any) => d.date === d1);
    expect(one.items.map((i: any) => [i.kind, i.status, i.required, i.owed])).toEqual([
      ["strength", "skipped", true, true],
      ["run", "skipped", true, true],
    ]);
    expect(one.summary).toEqual({ planned: 2, done: 0, skipped: 2, skipped_foundation: 2, skipped_bonus: 0, extra: 0 });
    const two = c.agenda.recent.days.find((d: any) => d.date === d2);
    expect(two.items.map((i: any) => [i.id, i.status, i.required, i.owed])).toEqual([["hiit", "skipped", false, false], ["mini", "skipped", false, false]]);
    expect(two.summary).toEqual({ planned: 2, done: 0, skipped: 2, skipped_foundation: 0, skipped_bonus: 2, extra: 0 });
  });

  it("a done item is never owed, a pending one is not either", async () => {
    const day = afterDays(TODAY, 1);
    await putAgenda({ days: [{ date: day, items: [{ ...EASY, required: true }] }, { date: afterDays(TODAY, 3), items: [{ ...EASY, required: true }] }] });
    clockAt(afterDays(TODAY, 2) + "T10:00:00Z");
    await call("/v1/runs", { method: "POST", headers: AGENT, json: { kind: "run", date: day, start_time: "18:00", duration_s: 2100, distance_m: 6000, avg_hr: 140 } });
    const c = await ctxOf();
    const done = c.agenda.recent.days.find((d: any) => d.date === day);
    expect(done.items[0]).toMatchObject({ status: "done", required: true, owed: false });
    expect(done.summary).toMatchObject({ done: 1, skipped: 0, skipped_foundation: 0 });
    expect(c.agenda.days.find((d: any) => d.date === afterDays(TODAY, 3)).items[0]).toMatchObject({ status: "pending", required: true, owed: false });
  });
});

describe("past days are not rewritten", () => {
  beforeEach(() => clockAt(NOW));
  afterEach(() => vi.useRealTimers());
  const put = (json: unknown) => call("/v1/agenda", { method: "PUT", headers: AGENT, json });
  const Z2 = { kind: "run", type: "z2", id: "z2", duration_min: 45, required: false };
  const msg = async (res: Response) => ((await res.json()) as any).error as string;

  it("refuses a day before today with 400 and the reason, and writes nothing", async () => {
    await putAgenda({ days: [{ date: "2026-11-25", items: [Z2] }, { date: TODAY, items: [Z2] }] });   // as the coach wrote it back then
    const res = await put({ days: [{ date: "2026-11-25", items: [{ ...Z2, id: "other" }] }] });
    expect(res.status).toBe(400);
    expect(await msg(res)).toMatch(/2026-11-25 is before today \(2026-12-01, Europe\/Paris\)/);
    expect((await agendaOf("2026-11-25"))[0].items[0].id).toBe("z2");
    expect(await historyOf("?from=2026-11-01&to=2026-12-31")).toMatchObject({ versions: [] });
  });

  it("refuses to clear a past day too", async () => {
    await putAgenda({ days: [{ date: "2026-11-30", items: [Z2] }] });
    expect((await put({ days: [{ date: "2026-11-30", items: [] }] })).status).toBe(400);
    expect(await agendaOf("2026-11-30")).toHaveLength(1);
  });

  it("one past day in a request refuses the whole request: the future days are not written either", async () => {
    const tomorrow = afterDays(TODAY, 1);
    const res = await put({ days: [{ date: tomorrow, items: [Z2] }, { date: "2026-11-30", items: [Z2] }] });
    expect(res.status).toBe(400);
    expect(await msg(res)).toMatch(/days\[1\]\.date 2026-11-30 is before today/);
    expect(await agendaOf(tomorrow)).toEqual([]);
  });

  it("today and later days can be written and rewritten", async () => {
    expect((await put({ days: [{ date: TODAY, items: [Z2] }, { date: afterDays(TODAY, 1), items: [Z2] }, { date: "2027-06-01", items: [Z2] }] })).status).toBe(200);
    expect((await put({ days: [{ date: TODAY, items: [{ ...Z2, id: "later" }] }] })).status).toBe(200);
    expect((await agendaOf(TODAY))[0].items[0].id).toBe("later");
  });

  it("today is Europe/Paris today, not UTC today: the day changes at midnight in Paris, summer and winter", async () => {
    clockAt("2026-12-01T22:59:00Z");   // 23:59 on 1 Dec in Paris
    expect((await put({ days: [{ date: "2026-12-01", items: [Z2] }] })).status).toBe(200);
    clockAt("2026-12-01T23:00:00Z");   // 00:00 on 2 Dec in Paris, still 1 Dec in UTC
    expect((await put({ days: [{ date: "2026-12-01", items: [Z2] }] })).status).toBe(400);
    expect((await put({ days: [{ date: "2026-12-02", items: [Z2] }] })).status).toBe(200);
    clockAt("2026-07-14T22:30:00Z");   // 00:30 on 15 Jul in Paris (CEST)
    expect((await put({ days: [{ date: "2026-07-14", items: [Z2] }] })).status).toBe(400);
    expect((await put({ days: [{ date: "2026-07-15", items: [Z2] }] })).status).toBe(200);
  });

  it("the rule is the mirror of the run history's: a future run date is refused beyond tomorrow, a past agenda day before today", async () => {
    const run = (date: string) => call("/v1/runs", { method: "POST", headers: AGENT, json: { kind: "run", date, duration_s: 600 } });
    expect((await run(afterDays(TODAY, 1))).status).toBe(201);
    expect((await run(afterDays(TODAY, 2))).status).toBe(400);
    expect((await put({ days: [{ date: afterDays(TODAY, -1), items: [Z2] }] })).status).toBe(400);
    expect((await put({ days: [{ date: TODAY, items: [Z2] }] })).status).toBe(200);
  });
});

describe("agenda history", () => {
  beforeEach(() => clockAt(NOW));
  afterEach(() => vi.useRealTimers());
  const [D1, D2, D3] = [afterDays(TODAY, 1), afterDays(TODAY, 2), afterDays(TODAY, 3)];
  const A = { kind: "run", type: "easy", id: "a", duration_min: 30, required: true };
  const B = { kind: "cardio", modality: "bike", id: "b", duration_min: 60, required: false };
  const C = { kind: "strength", ref: "A" };
  const put = (json: unknown) => call("/v1/agenda", { method: "PUT", headers: AGENT, json });

  it("keeps the previous version of a replaced day, newest first, items exactly as they were stored", async () => {
    await put({ days: [{ date: D1, items: [A, C] }] });
    expect((await historyOf()).versions).toEqual([]);                      // a first write replaces nothing
    clockAt("2026-12-01T11:00:00Z");
    await put({ days: [{ date: D1, items: [B] }] });
    clockAt("2026-12-01T12:00:00Z");
    await put({ days: [{ date: D1, items: [] }] });
    const h = await historyOf();
    expect(h).toMatchObject({ from: TODAY, to: afterDays(TODAY, 14) });
    expect(h.versions.map((v: any) => [v.date, v.replaced_at, v.items])).toEqual([
      [D1, "2026-12-01T12:00:00.000Z", [{ ...B }]],
      [D1, "2026-12-01T11:00:00.000Z", [{ ...A }, { ...C }]],
    ]);
    expect(typeof h.versions[0].id).toBe("number");
    expect(h.versions[0].id).toBeGreaterThan(h.versions[1].id);
  });

  it("a version can be read back and sent again: the day returns to what it was", async () => {
    await put({ days: [{ date: D1, items: [A, C] }] });
    await put({ days: [{ date: D1, items: [B] }] });
    const before = (await historyOf()).versions[0];
    expect((await put({ days: [{ date: D1, items: before.items }] })).status).toBe(200);
    expect((await agendaOf(D1))[0].items).toEqual([A, C]);
    // and the version it replaced is kept in turn
    expect((await historyOf()).versions.map((v: any) => v.items)).toEqual([[B], [A, C]]);
  });

  it("pushing the same plan again changes nothing and keeps no version", async () => {
    const body = { days: [{ date: D1, items: [A, C] }, { date: D2, items: [B] }] };
    await put(body);
    await put(body);
    await put(body);
    expect((await historyOf()).versions).toEqual([]);
  });

  it("only the days a request really changes get a version", async () => {
    await put({ days: [{ date: D1, items: [A] }, { date: D2, items: [B] }, { date: D3, items: [C] }] });
    await put({ days: [{ date: D1, items: [A] }, { date: D2, items: [{ ...B, duration_min: 90 }] }, { date: D3, items: [C] }] });
    expect((await historyOf()).versions.map((v: any) => [v.date, v.items])).toEqual([[D2, [B]]]);
  });

  it("a rejected request keeps no version and changes nothing", async () => {
    await put({ days: [{ date: D1, items: [A] }] });
    expect((await put({ days: [{ date: D1, items: [B] }, { date: D2, items: [{ kind: "run", type: "nope" }] }] })).status).toBe(400);
    expect((await put({ days: [{ date: D1, items: [B] }, { date: afterDays(TODAY, -1), items: [] }] })).status).toBe(400);
    expect((await agendaOf(D1))[0].items).toEqual([A]);
    expect((await historyOf()).versions).toEqual([]);
  });

  it("is read by range, default today..+14 days, and only by the agent", async () => {
    const far = afterDays(TODAY, 30);
    for (const d of [D1, far]) {
      await put({ days: [{ date: d, items: [A] }] });
      await put({ days: [{ date: d, items: [B] }] });
    }
    expect((await historyOf()).versions.map((v: any) => v.date)).toEqual([D1]);
    expect((await historyOf(`?from=${far}&to=${far}`)).versions.map((v: any) => v.date)).toEqual([far]);
    expect((await historyOf(`?from=${D1}&to=${far}`)).versions.map((v: any) => v.date)).toEqual([D1, far]);
    expect((await call("/v1/agenda/history", { headers: WATCH })).status).toBe(403);
    expect((await call("/v1/agenda/history")).status).toBe(401);
  });

  it("validates its range", async () => {
    for (const q of ["?from=nope", "?from=2026-02-30", `?from=${D2}&to=${D1}`, "?from=2024-01-01&to=2026-12-01"]) {
      expect((await call(`/v1/agenda/history${q}`, { headers: AGENT })).status, q).toBe(400);
    }
  });

  it("a replaced day's runs are still re-matched against the new items", async () => {
    await put({ days: [{ date: TODAY, items: [A] }] });
    await call("/v1/runs", { method: "POST", headers: AGENT, json: { kind: "run", date: TODAY, start_time: "08:00", duration_s: 1800, avg_hr: 140 } });
    await put({ days: [{ date: TODAY, items: [{ ...A, id: "a2" }] }] });
    const runs = ((await (await call("/v1/runs", { headers: AGENT })).json()) as any).runs;
    expect(runs[0]).toMatchObject({ planned: true, agenda_item_id: "a2" });
    expect((await historyOf()).versions).toHaveLength(1);
  });
});

describe("limits", () => {
  beforeEach(() => clockAt(NOW));
  afterEach(() => vi.useRealTimers());
  const put = (json: unknown) => call("/v1/agenda", { method: "PUT", headers: AGENT, json });
  const setLimit = (json: unknown, name = "run_max_distance_m", headers = AGENT) => call(`/v1/limits/${name}`, { method: "PUT", headers, json });
  const limitsOf = async () => (await (await call("/v1/limits", { headers: AGENT })).json()) as any;
  const msg = async (res: Response) => ((await res.json()) as any).error as string;
  const run = (extra: Record<string, unknown> = {}) => ({ kind: "run", type: "easy", id: "easy", duration_min: 35, ...extra });
  const D = afterDays(TODAY, 3);
  const day = (items: unknown[], date = D) => ({ days: [{ date, items }] });

  beforeEach(async () => {
    expect((await setLimit({ value: 7000, until: "2027-01-15", note: "sandals" })).status).toBe(200);
  });

  it("the migration puts the 7 km limit until 2027-01-15 in place, active from the first deploy", async () => {
    await env.DB.prepare("DROP TABLE limits").run();
    const last = env.TEST_MIGRATIONS.find((m) => m.name.includes("limits"))!;
    await env.DB.batch(last.queries.map((q) => env.DB.prepare(q)));
    const l = await limitsOf();
    expect(l.limits).toEqual({
      run_max_distance_m: { value: 7000, until: "2027-01-15", note: expect.stringContaining("7 km"), set_at: expect.any(String), active: true },
    });
    expect(l.history).toHaveLength(1);
    expect((await put(day([run()]))).status).toBe(400);   // a run with no ceiling is refused out of the box
  });

  it("accepts a run whose ceiling or planned distance is within the limit, edges included", async () => {
    expect((await put(day([run({ max_distance_m: 7000 })]))).status).toBe(200);
    expect((await put(day([run({ max_distance_m: 1 })]))).status).toBe(200);
    expect((await put(day([run({ duration_min: undefined, distance_m: 7000 })]))).status).toBe(200);
    expect((await put(day([run({ duration_min: undefined, distance_m: 5000 })]))).status).toBe(200);
    const steps = [{ t: "work", reps: 5, dist_m: 1000, rec: { dist_m: 400 } }];
    expect((await put(day([{ kind: "run", type: "interval", id: "iv", steps: steps.map((s) => ({ ...s, reps: 5 })) }]))).status).toBe(200);   // 5 x 1400 = 7000
  });

  it("refuses a run beyond the limit with 400 and the reason, never clamping it", async () => {
    for (const [what, item] of [
      ["ceiling", run({ max_distance_m: 7001 })],
      ["planned distance", run({ duration_min: undefined, distance_m: 9000 })],
      ["steps by distance", { kind: "run", type: "interval", id: "iv", steps: [{ t: "work", reps: 6, dist_m: 1000, rec: { dist_m: 400 } }] }],
      ["steps with a ceiling that is fine but a total that is not", { kind: "run", type: "interval", id: "iv", max_distance_m: 5000, steps: [{ t: "work", reps: 10, dist_m: 1000 }] }],
    ] as const) {
      const res = await put(day([item]));
      expect(res.status, what).toBe(400);
      expect(await msg(res), what).toMatch(/days\[0\]\.items\[0\]: this run may go to \d+ m, beyond the run limit of 7000 m until 2027-01-15\. Only `wtfo limits set` changes a limit, never an agenda push/);
    }
    expect(await agendaOf(D)).toEqual([]);
  });

  it("refuses a run that nothing bounds (duration or steps only) and says what to add", async () => {
    for (const item of [run(), { kind: "run", type: "interval", id: "iv", steps: [{ t: "work", dur_s: 60 }] }, { kind: "run", type: "tempo", id: "t", duration_min: 20, required: true }]) {
      const res = await put(day([item]));
      expect(res.status).toBe(400);
      expect(await msg(res)).toMatch(/no distance ceiling.*Give max_distance_m \(at most 7000\) or distance_m/);
    }
    expect(await agendaOf(D)).toEqual([]);
  });

  it("applies to runs only: cardio, strength and rest are untouched", async () => {
    const items = [
      { kind: "cardio", modality: "bike", id: "ride", duration_min: 180 },
      { kind: "cardio", modality: "skierg", id: "ski", distance_m: 20000 },
      { kind: "strength", ref: "next" },
    ];
    expect((await put(day(items))).status).toBe(200);
    expect((await put(day([]))).status).toBe(200);
  });

  it("applies up to and including `until`, not after, to the item's own day", async () => {
    expect((await put(day([run()], "2027-01-15"))).status).toBe(400);
    expect((await put(day([run({ max_distance_m: 7001 })], "2027-01-15"))).status).toBe(400);
    expect((await put(day([run({ max_distance_m: 7000 })], "2027-01-15"))).status).toBe(200);
    expect((await put(day([run()], "2027-01-16"))).status).toBe(200);
    expect((await put(day([run({ max_distance_m: 21000 })], "2027-01-16"))).status).toBe(200);
    // one bad day refuses the request: the good days of it are not written
    const res = await put({ days: [{ date: D, items: [run({ max_distance_m: 7000 })] }, { date: afterDays(D, 1), items: [run({ max_distance_m: 8000 })] }] });
    expect(res.status).toBe(400);
    expect(await msg(res)).toMatch(/^days\[1\]\.items\[0\]/);
    expect(await agendaOf(D)).toEqual([]);
  });

  it("an agenda push cannot set, change or smuggle a limit", async () => {
    const before = await limitsOf();
    for (const body of [
      { limits: { run_max_distance_m: { value: 50000, until: "2099-01-01" } }, days: [{ date: D, items: [run({ max_distance_m: 7000 })] }] },
      { days: [{ date: D, items: [run({ max_distance_m: 7000 })], limits: { run_max_distance_m: 50000 } }] },
      { days: [{ date: D, items: [run({ max_distance_m: 7000, limit: 50000, until: "2099-01-01" })] }] },
    ]) {
      expect((await put(body)).status).toBe(400);
    }
    const after = await limitsOf();
    expect(after.limits).toEqual(before.limits);
    expect(after.history).toHaveLength(before.history.length);
    // the 50 km run it tried to enable is still refused
    expect((await put(day([run({ max_distance_m: 50000 })]))).status).toBe(400);
  });

  it("is set only through PUT /v1/limits/:name, by the agent token, and the change is kept in the history", async () => {
    expect((await setLimit({ value: 9000, until: "2027-02-01" }, "run_max_distance_m", WATCH)).status).toBe(403);
    expect((await setLimit({ value: 9000, until: "2027-02-01" }, "run_max_distance_m", {} as any)).status).toBe(401);
    expect((await call("/v1/limits", { headers: WATCH })).status).toBe(403);
    expect((await put(day([run({ max_distance_m: 9000 })]))).status).toBe(400);

    clockAt("2026-12-01T15:00:00Z");
    const res = await setLimit({ value: 9000, until: "2027-02-01", note: "feet fine, +10 % a week" });
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({
      name: "run_max_distance_m", value: 9000, until: "2027-02-01", note: "feet fine, +10 % a week", set_at: "2026-12-01T15:00:00.000Z", active: true,
      previous: { value: 7000, until: "2027-01-15", note: "sandals", set_at: "2026-12-01T10:00:00.000Z", active: true },
    });
    expect((await put(day([run({ max_distance_m: 9000 })]))).status).toBe(200);
    expect((await put(day([run({ max_distance_m: 9001 })]))).status).toBe(400);
    const l = await limitsOf();
    expect(l.limits.run_max_distance_m).toMatchObject({ value: 9000, until: "2027-02-01" });
    expect(l.history.map((h: any) => [h.value, h.until])).toEqual([[9000, "2027-02-01"], [7000, "2027-01-15"]]);
  });

  it("a limit whose date is past stops applying: that is how it is lifted, on the record", async () => {
    await setLimit({ value: 7000, until: "2026-12-01" });   // today: still active
    expect((await limitsOf()).limits.run_max_distance_m.active).toBe(true);
    clockAt("2026-12-02T10:00:00Z");
    expect((await limitsOf()).limits.run_max_distance_m.active).toBe(false);
    expect((await put(day([run()]))).status).toBe(200);
  });

  it("validates what it is given: strict, nothing clamped", async () => {
    const bad = async (json: unknown) => (await setLimit(json)).status;
    expect(await bad({ value: 0, until: "2027-01-15" })).toBe(400);
    expect(await bad({ value: 100001, until: "2027-01-15" })).toBe(400);
    expect(await bad({ value: 7000.5, until: "2027-01-15" })).toBe(400);
    expect(await bad({ value: "7000", until: "2027-01-15" })).toBe(400);
    expect(await bad({ until: "2027-01-15" })).toBe(400);
    expect(await bad({ value: 7000 })).toBe(400);
    expect(await bad({ value: 7000, until: "2027-02-30" })).toBe(400);
    expect(await bad({ value: 7000, until: "soon" })).toBe(400);
    expect(await bad({ value: 7000, until: "2027-01-15", note: "" })).toBe(400);
    expect(await bad({ value: 7000, until: "2027-01-15", note: "x".repeat(201) })).toBe(400);
    expect(await bad({ value: 7000, until: "2027-01-15", unit: "km" })).toBe(400);
    expect((await call("/v1/limits/run_max_distance_m", { method: "PUT", headers: AGENT, body: "{" })).status).toBe(400);
    expect((await setLimit({ value: 7000, until: "2027-01-15" }, "nope")).status).toBe(404);
    expect(await bad({ value: 100000, until: "2027-01-15" })).toBe(200);
    expect((await limitsOf()).limits.run_max_distance_m.value).toBe(100000);
  });

  it("is part of the context, so the coach reads it before it writes", async () => {
    const c = await ctxOf();
    expect(c.limits).toEqual({ run_max_distance_m: { value: 7000, until: "2027-01-15", note: "sandals", set_at: expect.any(String), active: true } });
  });
});

describe("runs", () => {
  // These runs keep fixed dates and several are read back through GET /v1/runs's default range, the 28 days up to
  // today: on the real clock they fail every day once D is 28 days old, so today is fixed here too.
  beforeEach(() => clockAt(NOW));
  afterEach(() => vi.useRealTimers());
  const D = "2026-11-10";
  const post = (json: unknown, headers: Record<string, string> = AGENT) => call("/v1/runs", { method: "POST", headers, json });
  const runs = async (q = "") => ((await (await call(`/v1/runs${q}`, { headers: AGENT })).json()) as any).runs as any[];
  const RUN = { kind: "run", date: D, start_time: "18:30", duration_s: 2700, distance_m: 8000, avg_hr: 140, max_hr: 158, avg_pace_s_per_km: 337 };
  const Z2 = { kind: "run", type: "z2", id: "z2", duration_min: 45, target: { hr_bpm: [132, 146] } };
  const TEMPO = { kind: "run", type: "tempo", id: "tempo", duration_min: 20, target: { hr_bpm: [160, 175] } };
  const SKI = { kind: "cardio", modality: "skierg", id: "ski", duration_min: 30 };
  const BIKE = { kind: "cardio", modality: "bike", id: "bike", duration_min: 30 };

  it("auth matrix: agent and watch post, only the agent reads", async () => {
    expect((await post(RUN, {} as any)).status).toBe(401);
    expect((await post(RUN, { Authorization: "Bearer nope" })).status).toBe(401);
    expect((await call("/v1/runs", { headers: WATCH })).status).toBe(403);
    expect((await call("/v1/runs")).status).toBe(401);
    const w = await post(RUN, WATCH);
    expect(w.status).toBe(201);
    expect(((await w.json()) as any).source).toBe("watch");
    expect((await post({ ...RUN, start_time: "07:00" }, AGENT)).status).toBe(201);
    expect((await runs()).map((r) => r.source).sort()).toEqual(["manual", "watch"]);
    // the watch cannot read back what it wrote
    expect((await call("/v1/runs?from=2026-11-01", { headers: WATCH })).status).toBe(403);
  });

  it("records a swim imported from the Garmin app", async () => {
    const res = await post({ kind: "cardio", modality: "swim", date: "2026-11-14", duration_s: 2400, avg_hr: 122, source: "garmin", garmin_activity_id: "998877" });
    expect(res.status).toBe(201);
    expect((await runs("?from=2026-11-14&to=2026-11-14"))[0]).toMatchObject({ kind: "cardio", modality: "swim", duration_s: 2400, avg_hr: 122, source: "garmin", garmin_activity_id: "998877" });
  });

  describe("run facts", () => {
    const FACTS = {
      training_load: 62, hr_zone_s: [120, 1500, 900, 180, 0], hr_zone_bpm: [120, 140, 155, 170, 190],
      rpe: 6, feel: 2, elevation_gain_m: 85, avg_cadence_spm: 172,
    };

    it("stores them and returns them from /v1/runs and /v1/context as numbers and arrays", async () => {
      expect((await post({ ...RUN, ...FACTS })).status).toBe(201);
      expect((await runs())[0]).toMatchObject(FACTS);
      const ctx = (await (await call("/v1/context", { headers: AGENT })).json()) as any;
      expect(ctx.runs[0]).toMatchObject(FACTS);
    });

    it("are null when the sender gave none", async () => {
      await post(RUN);
      expect((await runs())[0]).toMatchObject({
        training_load: null, hr_zone_s: null, hr_zone_bpm: null, rpe: null, feel: null, elevation_gain_m: null, avg_cadence_spm: null,
      });
    });

    it("rejects wrong types, ranges and array shapes with 400", async () => {
      const bad = async (extra: object) => (await post({ ...RUN, ...extra })).status;
      for (const extra of [
        { rpe: 0 }, { rpe: 11 }, { rpe: 5.5 }, { rpe: "5" }, { feel: 0 }, { feel: 6 }, { training_load: -1 }, { training_load: 2001 },
        { elevation_gain_m: -3 }, { elevation_gain_m: 1.5 }, { avg_cadence_spm: 10 }, { avg_cadence_spm: 400 },
        { hr_zone_s: "1,2,3" }, { hr_zone_s: [100, 200] }, { hr_zone_s: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11] }, { hr_zone_s: [100, -1, 5] },
        { hr_zone_s: [100, 1.5, 5] }, { hr_zone_s: [100, "5", 5] },
        { hr_zone_bpm: [120, 140] }, { hr_zone_bpm: [120, 140, 300] }, { hr_zone_bpm: [120, 110, 150] },
        { hr_zone_s: [100, 100, 100], hr_zone_bpm: [120, 140, 150, 160] },
        { hr_zone_s: [2000, 800, 100] },
      ]) expect([JSON.stringify(extra), await bad(extra)]).toEqual([JSON.stringify(extra), 400]);
      expect(await runs("?from=2026-11-01")).toHaveLength(0);
    });

    it("a repeat fills only the empty facts and never overwrites a stored one", async () => {
      const first = (await (await post({ ...RUN, garmin_activity_id: "g9", rpe: 4, feel: 3 })).json()) as any;
      expect(first).toMatchObject({ rpe: 4, feel: 3, training_load: null });
      const again = await post({ ...RUN, garmin_activity_id: "g9", rpe: 9, feel: 1, training_load: 55, hr_zone_s: [60, 1800, 600, 200, 40], hr_zone_bpm: [120, 140, 155, 170, 190] });
      expect(again.status).toBe(200);
      expect(await again.json()).toMatchObject({
        id: first.id, duplicate: true, rpe: 4, feel: 3, training_load: 55, hr_zone_s: [60, 1800, 600, 200, 40], hr_zone_bpm: [120, 140, 155, 170, 190],
      });
      expect((await runs())[0]).toMatchObject({ rpe: 4, training_load: 55, hr_zone_s: [60, 1800, 600, 200, 40] });
    });

    it("a repeat with no facts leaves the run as it was, and an invalid repeat is still refused", async () => {
      await post({ ...RUN, ...FACTS });
      expect(await (await post(RUN)).json()).toMatchObject({ duplicate: true, ...FACTS });
      expect((await post({ ...RUN, rpe: 99 })).status).toBe(400);
    });
  });

  it("stores a run and a cardio session and reads them back by local date range", async () => {
    const a = await post({ ...RUN, source: "garmin", garmin_activity_id: 22334455667, note: "felt good" });
    expect(a.status).toBe(201);
    await post({ kind: "cardio", modality: "skierg", date: "2026-11-12", duration_s: 1800, avg_hr: 128 });
    await post({ ...RUN, date: "2026-11-20", start_time: "07:00" });
    const all = await runs("?from=2026-11-01&to=2026-11-30");
    expect(all.map((r) => r.date)).toEqual(["2026-11-20", "2026-11-12", D]);
    expect(all[2]).toMatchObject({
      kind: "run", modality: null, start_time: "18:30", duration_s: 2700, distance_m: 8000, avg_hr: 140, max_hr: 158,
      avg_pace_s_per_km: 337, source: "garmin", garmin_activity_id: "22334455667", planned: false, agenda_item_id: null, note: "felt good",
    });
    expect(all[1]).toMatchObject({ kind: "cardio", modality: "skierg", start_time: null, distance_m: null, avg_pace_s_per_km: null });
    expect((await runs("?from=2026-11-11&to=2026-11-19")).map((r) => r.date)).toEqual(["2026-11-12"]);
    expect((await runs("?from=2026-11-12&to=2026-11-12")).length).toBe(1);
  });

  it("is idempotent on garmin_activity_id and on date + start + kind, and keeps the first record", async () => {
    const first = (await (await post({ ...RUN, garmin_activity_id: "g1" })).json()) as any;
    expect(first.duplicate).toBe(false);
    // same Garmin id again, even with other numbers: nothing is overwritten, same id returned
    const again = await post({ ...RUN, garmin_activity_id: "g1", duration_s: 999, start_time: "19:45" }, WATCH);
    expect(again.status).toBe(200);
    expect(await again.json()).toMatchObject({ id: first.id, duplicate: true, duration_s: 2700 });
    // no Garmin id: same date + start + kind is the same activity (watch retry)
    const w1 = await post({ ...RUN, date: "2026-11-11", start_time: "06:00" }, WATCH);
    const w2 = await post({ ...RUN, date: "2026-11-11", start_time: "06:00" }, WATCH);
    expect([w1.status, w2.status]).toEqual([201, 200]);
    // a different kind at the same minute is another activity; a missing start time never dedupes
    expect((await post({ kind: "cardio", modality: "bike", date: "2026-11-11", start_time: "06:00", duration_s: 600 })).status).toBe(201);
    expect((await post({ kind: "cardio", modality: "bike", date: "2026-11-11", duration_s: 600 })).status).toBe(201);
    expect((await post({ kind: "cardio", modality: "bike", date: "2026-11-11", duration_s: 600 })).status).toBe(201);
    expect(await runs("?from=2026-11-01")).toHaveLength(5);
  });

  it("matches a done run to the agenda item of the same kind that day", async () => {
    await putAgenda({ days: [{ date: D, items: [{ kind: "strength", ref: "next" }, Z2] }] });
    const res = (await (await post(RUN)).json()) as any;
    expect(res).toMatchObject({ planned: true, agenda_item_id: "z2" });
    expect((await runs())[0]).toMatchObject({ planned: true, agenda_item_id: "z2" });
  });

  it("no match: unplanned with no agenda, on a day without an item, or when only another kind is planned", async () => {
    expect(await (await post(RUN)).json()).toMatchObject({ planned: false, agenda_item_id: null });
    await putAgenda({ days: [{ date: "2026-11-11", items: [SKI, { kind: "strength", ref: "A" }] }, { date: "2026-11-12", items: [Z2] }] });
    // a run on a day that only plans cardio and strength, a cardio on a day that only plans a run, a run the day before
    expect(await (await post({ ...RUN, date: "2026-11-11" })).json()).toMatchObject({ planned: false, agenda_item_id: null });
    expect(await (await post({ kind: "cardio", modality: "skierg", date: "2026-11-12", duration_s: 1500 })).json()).toMatchObject({ planned: false });
    expect(await (await post({ ...RUN, date: "2026-11-13" })).json()).toMatchObject({ planned: false });
  });

  it("two items on a day: closest type and extent wins, each item is claimed once, order of arrival does not matter", async () => {
    await putAgenda({ days: [{ date: D, items: [Z2, TEMPO] }] });
    const long = { ...RUN, start_time: "07:00", duration_s: 2700, avg_hr: 140 };       // 45 min at z2 heart rate
    const short = { ...RUN, start_time: "18:00", duration_s: 1200, avg_hr: 168, max_hr: 180, distance_m: 4000 }; // 20 min at tempo heart rate
    // tempo arrives first (evening session reported before the morning one)
    const t = (await (await post(short)).json()) as any;
    expect(t.agenda_item_id).toBe("tempo");
    const z = (await (await post(long)).json()) as any;
    expect(z.agenda_item_id).toBe("z2");
    expect((await runs()).map((r) => [r.start_time, r.agenda_item_id])).toEqual([["18:00", "tempo"], ["07:00", "z2"]]);
  });

  it("a third run beyond the planned items is an extra (unplanned); with equal scores the earlier start takes the earlier slot", async () => {
    await putAgenda({ days: [{ date: D, items: [Z2] }] });
    const evening = (await (await post({ ...RUN, start_time: "19:00" })).json()) as any;
    expect(evening.agenda_item_id).toBe("z2");
    // an earlier run arrives later: start order decides, so it takes the item and the evening one becomes the extra
    const morning = (await (await post({ ...RUN, start_time: "07:00" })).json()) as any;
    expect(morning.agenda_item_id).toBe("z2");
    expect((await runs()).map((r) => [r.start_time, r.planned, r.agenda_item_id])).toEqual([["19:00", false, null], ["07:00", true, "z2"]]);
  });

  it("cardio prefers the same modality, then falls back to any cardio item", async () => {
    await putAgenda({ days: [{ date: D, items: [BIKE, SKI] }] });
    const ski = (await (await post({ kind: "cardio", modality: "skierg", date: D, start_time: "08:00", duration_s: 1800 })).json()) as any;
    expect(ski.agenda_item_id).toBe("ski");
    // rower is planned nowhere: it takes the remaining cardio item rather than being dropped
    const rower = (await (await post({ kind: "cardio", modality: "rower", date: D, start_time: "09:00", duration_s: 1800 })).json()) as any;
    expect(rower.agenda_item_id).toBe("bike");
  });

  it("a done bike session matches a stepped interval item and a yoga item by modality, whatever they last", async () => {
    const hiit = {
      kind: "cardio", modality: "indoor-bike", id: "hiit", required: false,
      steps: [{ t: "warm", dur_s: 600 }, { t: "work", reps: 4, dur_s: 240, rec: { dur_s: 180 } }, { t: "cool", dur_s: 300 }],
    };
    const yoga = { kind: "cardio", modality: "yoga", id: "yoga", duration_min: 30, required: false };
    await putAgenda({ days: [{ date: D, items: [yoga, hiit] }] });
    const bike = (await (await post({ kind: "cardio", modality: "indoor-bike", date: D, start_time: "17:00", duration_s: 2580, avg_hr: 160 })).json()) as any;
    expect(bike.agenda_item_id).toBe("hiit");
    const mat = (await (await post({ kind: "cardio", modality: "yoga", date: D, start_time: "20:00", duration_s: 1800 })).json()) as any;
    expect([mat.planned, mat.agenda_item_id]).toEqual([true, "yoga"]);
    // a class nobody planned is an extra session, not an error
    const cls = (await (await post({ kind: "cardio", modality: "class", date: D, start_time: "21:00", duration_s: 3000 })).json()) as any;
    expect(cls).toMatchObject({ planned: false, agenda_item_id: null, modality: "class" });
  });

  it("re-planning a day re-matches the runs already recorded on it, in the same write", async () => {
    await post(RUN);
    expect((await runs())[0].planned).toBe(false);
    await putAgenda({ days: [{ date: D, items: [Z2] }] });
    expect((await runs())[0]).toMatchObject({ planned: true, agenda_item_id: "z2" });
    await putAgenda({ days: [{ date: D, items: [{ kind: "run", type: "easy", id: "easy-1", duration_min: 30 }] }] });
    expect((await runs())[0]).toMatchObject({ planned: true, agenda_item_id: "easy-1" });
    await putAgenda({ days: [{ date: D, items: [] }] });
    expect((await runs())[0]).toMatchObject({ planned: false, agenda_item_id: null });
    // a rejected replacement leaves the match alone
    await putAgenda({ days: [{ date: D, items: [Z2] }] });
    expect((await putAgenda({ days: [{ date: D, items: [{ kind: "run", type: "nope" }] }] })).status).toBe(400);
    expect((await runs())[0]).toMatchObject({ agenda_item_id: "z2" });
  });

  describe("local date, default zone Europe/Paris", () => {
    it("derives the local date and time from started_at, across the midnight boundary", async () => {
      // 23:50 Paris on 28 Nov (CET, UTC+1) is 22:50Z; 00:10 Paris on 29 Nov is 23:10Z the 28th
      const late = (await (await post({ kind: "run", started_at: Date.parse("2026-11-28T22:50:00Z") / 1000, duration_s: 1800 })).json()) as any;
      const after = (await (await post({ kind: "run", started_at: Date.parse("2026-11-28T23:10:00Z") / 1000, duration_s: 1800 })).json()) as any;
      expect([late.date, late.start_time]).toEqual(["2026-11-28", "23:50"]);
      expect([after.date, after.start_time]).toEqual(["2026-11-29", "00:10"]);
      // summer time (CEST, UTC+2): 22:30Z on 14 Jul is 00:30 on 15 Jul
      const summer = (await (await post({ kind: "run", started_at: Date.parse("2026-07-14T22:30:00Z") / 1000, duration_s: 1800 })).json()) as any;
      expect([summer.date, summer.start_time]).toEqual(["2026-07-15", "00:30"]);
      const spring = (await (await post({ kind: "run", started_at: Date.parse("2026-07-14T21:30:00Z") / 1000, duration_s: 1800 })).json()) as any;
      expect([spring.date, spring.start_time]).toEqual(["2026-07-14", "23:30"]);
    });

    it("a run that starts before midnight and ends after belongs to the day it started", async () => {
      await putAgenda({ days: [{ date: "2026-11-28", items: [Z2] }, { date: "2026-11-29", items: [TEMPO] }] });
      const res = (await (await post({ kind: "run", date: "2026-11-28", start_time: "23:50", duration_s: 2700, avg_hr: 140 }, WATCH)).json()) as any;
      expect(res).toMatchObject({ date: "2026-11-28", agenda_item_id: "z2" });
    });

    it("the watch's own local date wins, and an inconsistent date and epoch pair is rejected", async () => {
      const at = Date.parse("2026-11-28T23:10:00Z") / 1000; // 00:10 on the 29th in Paris
      expect((await post({ kind: "run", started_at: at, date: "2026-11-29", start_time: "00:10", duration_s: 600 }, WATCH)).status).toBe(201);
      const wrong = await post({ kind: "run", started_at: at, date: "2026-11-28", duration_s: 600 }, WATCH);
      expect(wrong.status).toBe(400);
      expect(((await wrong.json()) as any).error).toMatch(/date does not match started_at/);
      expect((await post({ kind: "run", started_at: at, start_time: "23:10", duration_s: 600 }, WATCH)).status).toBe(400);
    });

    it("a run just after midnight matches the new day's item, not the previous one", async () => {
      await putAgenda({ days: [{ date: "2026-11-28", items: [Z2] }, { date: "2026-11-29", items: [TEMPO] }] });
      const res = (await (await post({ kind: "run", started_at: Date.parse("2026-11-28T23:10:00Z") / 1000, duration_s: 1200, avg_hr: 165 })).json()) as any;
      expect(res).toMatchObject({ date: "2026-11-29", agenda_item_id: "tempo" });
    });
  });

  describe("TIMEZONE setting", () => {
    // 22:50Z on 28 Nov is 23:50 in Paris (the default) but already 07:50 on the 29th in Tokyo.
    const at = Date.parse("2026-11-28T22:50:00Z") / 1000;
    const withZone = (TIMEZONE: string | undefined) =>
      app.fetch(
        new Request("https://wtfo.test/v1/runs", {
          method: "POST",
          headers: { ...AGENT, "content-type": "application/json" },
          body: JSON.stringify({ kind: "run", started_at: at, duration_s: 1800 }),
        }),
        { ...env, TIMEZONE },
      );

    it("derives the local date in the configured zone, and falls back to Europe/Paris when unset", async () => {
      const tokyo = (await (await withZone("Asia/Tokyo")).json()) as any;
      expect([tokyo.date, tokyo.start_time]).toEqual(["2026-11-29", "07:50"]);
      await env.DB.prepare("DELETE FROM runs").run();
      const unset = (await (await withZone(undefined)).json()) as any;
      expect([unset.date, unset.start_time]).toEqual(["2026-11-28", "23:50"]);
    });

    it("refuses a zone name that does not exist", async () => {
      expect((await withZone("Mars/Olympus")).status).toBe(500);
    });
  });

  describe("validation: strict, never clamped", () => {
    it.each([
      ["no kind", { ...RUN, kind: undefined }],
      ["unknown kind", { ...RUN, kind: "swim" }],
      ["strength is not a run", { ...RUN, kind: "strength" }],
      ["unknown field", { ...RUN, calories: 400 }],
      ["no date", { ...RUN, date: undefined }],
      ["bad date", { ...RUN, date: "10/11/2026" }],
      ["not a real date", { ...RUN, date: "2026-02-30" }],
      ["future date", { ...RUN, date: "2099-01-01" }],
      ["bad start time", { ...RUN, start_time: "25:00" }],
      ["start time with seconds", { ...RUN, start_time: "18:30:10" }],
      ["no duration", { ...RUN, duration_s: undefined }],
      ["zero duration", { ...RUN, duration_s: 0 }],
      ["fractional duration", { ...RUN, duration_s: 10.5 }],
      ["duration over 24 h", { ...RUN, duration_s: 86401 }],
      ["negative distance", { ...RUN, distance_m: -1 }],
      ["distance over 200 km", { ...RUN, distance_m: 200001 }],
      ["distance as text", { ...RUN, distance_m: "8000" }],
      ["avg hr too low", { ...RUN, avg_hr: 29 }],
      ["max hr too high", { ...RUN, max_hr: 251 }],
      ["max below avg", { ...RUN, avg_hr: 150, max_hr: 140 }],
      ["fractional hr", { ...RUN, avg_hr: 140.5 }],
      ["pace too fast", { ...RUN, avg_pace_s_per_km: 59 }],
      ["pace too slow", { ...RUN, avg_pace_s_per_km: 3601 }],
      ["modality on a run", { ...RUN, modality: "bike" }],
      ["cardio without modality", { kind: "cardio", date: D, duration_s: 600 }],
      ["cardio with unknown modality", { kind: "cardio", modality: "diving", date: D, duration_s: 600 }],
      ["pace on cardio", { kind: "cardio", modality: "bike", date: D, duration_s: 600, avg_pace_s_per_km: 300 }],
      ["unknown source", { ...RUN, source: "strava" }],
      ["garmin id with spaces", { ...RUN, garmin_activity_id: "a b" }],
      ["garmin id too long", { ...RUN, garmin_activity_id: "1".repeat(33) }],
      ["garmin id unsafe integer", { ...RUN, garmin_activity_id: 2 ** 60 }],
      ["empty note", { ...RUN, note: "" }],
      ["note too long", { ...RUN, note: "x".repeat(501) }],
      ["started_at as text", { kind: "run", started_at: "1795000000", duration_s: 600 }],
    ])("rejects %s", async (_name, json) => {
      const res = await post(json);
      expect(res.status).toBe(400);
      expect(((await res.json()) as any).error).toBeTruthy();
      expect(await runs("?from=2026-01-01&to=2026-12-31")).toHaveLength(0);
    });

    it("rejects a body that is not a JSON object", async () => {
      expect((await call("/v1/runs", { method: "POST", headers: AGENT, body: "nope" })).status).toBe(400);
      expect((await post([RUN])).status).toBe(400);
    });

    it("accepts the edges of the ranges", async () => {
      const edge = { kind: "run", date: D, duration_s: 86400, distance_m: 0, avg_hr: 30, max_hr: 30, avg_pace_s_per_km: 3600 };
      expect((await post(edge)).status).toBe(201);
    });

    it("range queries are validated", async () => {
      expect((await call("/v1/runs?from=nope", { headers: AGENT })).status).toBe(400);
      expect((await call("/v1/runs?from=2026-02-30", { headers: AGENT })).status).toBe(400);
      expect((await call("/v1/runs?from=2026-11-10&to=2026-11-01", { headers: AGENT })).status).toBe(400);
      expect((await call("/v1/runs?from=2024-01-01&to=2026-11-01", { headers: AGENT })).status).toBe(400);
    });
  });

  describe("climb, replacement and deletion", () => {
    const D1 = "2026-11-30"; // the day before NOW
    const FULL = `${D1}-strength-1`;
    const CLIMB = { kind: "cardio", modality: "climb", date: D1, duration_s: 5400 };
    const del = (id: number, headers: Record<string, string> = AGENT) => call(`/v1/runs/${id}`, { method: "DELETE", headers });
    const day = async () => (await ctxOf()).agenda.recent.days.find((d: any) => d.date === D1);
    const snapshot = async () => {
      const c = await ctxOf();
      return { next: c.next_session, days: c.agenda.recent.days };
    };
    const plan = async (items: unknown[]) => {
      await call("/v1/plan", { method: "PUT", headers: AGENT, json: PLAN });
      expect((await putAgenda({ days: [{ date: D1, items }] })).status).toBe(200);
    };
    const lift = (session: string) =>
      call("/v1/workouts", { method: "POST", headers: WATCH, json: workout(session, Date.parse(`${D1}T17:00:00Z`) / 1000, []) });

    it("a replacing climb closes a skipped full body, and deleting it restores the day", async () => {
      await plan([{ kind: "strength", ref: "next" }]);
      const before = await snapshot();
      expect(before.days[0].items[0]).toMatchObject({ id: FULL, status: "skipped", owed: true });

      const res = await post({ ...CLIMB, replaces: FULL });
      expect(res.status).toBe(201);
      const climb = (await res.json()) as any;
      expect(climb).toMatchObject({ modality: "climb", replaces: FULL, planned: false, agenda_item_id: null });
      const after = await snapshot();
      expect(after.next).toBe(before.next);
      expect(after.days[0].items[0]).toMatchObject({ status: "replaced", owed: false });
      expect(after.days[0].summary).toEqual({ planned: 1, done: 0, skipped: 0, skipped_foundation: 0, skipped_bonus: 0, extra: 0 });

      expect((await del(climb.id)).status).toBe(200);
      expect(await snapshot()).toEqual(before);
      expect((await del(climb.id)).status).toBe(404);
    });

    it("refuses replaces on an unknown or done item, and answers a repeat as a duplicate", async () => {
      await plan([{ kind: "strength", ref: "A" }, Z2]);
      await lift("A");
      for (const replaces of [FULL, "nope", `${TODAY}-strength-1`, ""]) {
        expect((await post({ ...CLIMB, replaces })).status, replaces).toBe(400);
      }
      expect(await runs()).toHaveLength(0);
      const first = await post({ ...CLIMB, start_time: "10:00", replaces: "z2" });
      expect(first.status).toBe(201);
      const again = await post({ ...CLIMB, start_time: "10:00", replaces: "z2" });
      expect(await again.json()).toMatchObject({ duplicate: true, replaces: "z2" });
      // a second record cannot stand for the same item
      expect((await post({ ...CLIMB, replaces: "z2" })).status).toBe(400);
    });

    it("a replacing record matches no item, and later sessions claim what was not replaced first", async () => {
      await plan([{ kind: "strength", ref: "A" }, { kind: "strength", ref: "B" }, { kind: "cardio", modality: "climb", id: "wall", duration_min: 90 }]);
      await post({ ...CLIMB, replaces: FULL });
      expect((await day()).items.map((i: any) => i.status)).toEqual(["replaced", "skipped", "skipped"]);
      await lift("A");
      expect((await day()).items.map((i: any) => i.status)).toEqual(["replaced", "done", "skipped"]);
    });

    it("counts a replacing record as extra once the item it names is lifted after all or gone", async () => {
      await plan([{ kind: "strength", ref: "A" }]);
      await post({ ...CLIMB, replaces: FULL });
      await lift("A");
      expect((await day()).summary).toMatchObject({ done: 1, extra: 1 });
      await env.DB.prepare("DELETE FROM workouts").run();
      await env.DB.prepare("DELETE FROM agenda").run();
      expect((await day()).summary).toMatchObject({ planned: 0, extra: 1 });
    });

    it("matches the day again after a deletion", async () => {
      await plan([{ kind: "cardio", modality: "climb", id: "wall", duration_min: 90 }]);
      const first = (await (await post({ ...CLIMB, start_time: "10:00" })).json()) as any;
      const second = (await (await post({ ...CLIMB, start_time: "18:00" })).json()) as any;
      expect([first.agenda_item_id, second.agenda_item_id]).toEqual(["wall", null]);
      expect((await del(first.id)).status).toBe(200);
      expect(await runs()).toMatchObject([{ id: second.id, planned: true, agenda_item_id: "wall" }]);
    });

    it("a done run claims an item that was not replaced first, then the replaced one", async () => {
      await plan([Z2, TEMPO]);
      await post({ ...CLIMB, replaces: "z2" });
      await post({ ...RUN, date: D1, start_time: "07:00" }); // closest to z2
      expect((await day()).items.map((i: any) => i.status)).toEqual(["replaced", "done"]);
      await post({ ...RUN, date: D1, start_time: "19:00" });
      expect((await day()).items.map((i: any) => i.status)).toEqual(["done", "done"]);
    });

    it("deletes only a record entered by hand, and only for the agent", async () => {
      for (const [source, start_time] of [["garmin", "08:00"], ["watch", "09:00"]]) {
        const r = (await (await post({ ...CLIMB, source, start_time })).json()) as any;
        expect((await del(r.id)).status, source).toBe(400);
      }
      const unsourced = (await (await post({ ...CLIMB, start_time: "11:00", garmin_activity_id: "424242" })).json()) as any;
      expect((await del(unsourced.id)).status, "Garmin id, no source").toBe(400);
      const manual = (await (await post({ ...CLIMB, start_time: "10:00" })).json()) as any;
      expect((await del(manual.id, WATCH)).status).toBe(403);
      expect(await runs()).toHaveLength(4);
    });
  });

  describe("context", () => {
    const todayLocal = async () => ((await (await call("/v1/agenda", { headers: AGENT })).json()) as any).from as string;
    const ago = (d: string, n: number) => new Date(Date.parse(`${d}T00:00:00Z`) - n * DAY * 1000).toISOString().slice(0, 10);
    const ctx = async () => (await (await call("/v1/context", { headers: AGENT })).json()) as any;
    const recentDay = (c: any, date: string) => c.agenda.recent.days.find((d: any) => d.date === date);

    it("lists recent runs and keeps every old field", async () => {
      const t = await todayLocal();
      await post({ ...RUN, date: ago(t, 3) });
      await post({ ...RUN, date: ago(t, 60) });
      const c = await ctx();
      expect(c.runs).toHaveLength(1);
      expect(c.runs[0]).toMatchObject({ date: ago(t, 3), kind: "run", planned: false });
      for (const k of ["generated_at", "window_days", "plan", "next_session", "workouts", "exercises", "health"]) expect(c).toHaveProperty(k);
      expect((await (await call("/v1/context?days=90", { headers: AGENT })).json()) as any).toHaveProperty("runs.1");
    });

    it("shows done, skipped and extra sessions per recent day, strength included", async () => {
      const t = await todayLocal();
      const [d1, d2, d3, d4] = [ago(t, 4), ago(t, 3), ago(t, 2), ago(t, 1)];
      await call("/v1/plan", { method: "PUT", headers: AGENT, json: PLAN });
      await putAgenda({
        days: [
          { date: d1, items: [Z2, { kind: "strength", ref: "A" }] },      // both done
          { date: d2, items: [Z2] },                                       // nothing done: skipped
          { date: d3, items: [SKI] },                                      // treadmill run instead of the planned SkiErg
          // d4: no agenda, a strength session anyway
          { date: t, items: [TEMPO] },                                     // today, nothing yet: pending
        ],
      });
      await post({ ...RUN, date: d1, start_time: "07:30" });
      const at = (date: string, hh: number) => Math.floor(Date.parse(`${date}T${String(hh).padStart(2, "0")}:00:00Z`) / 1000);
      await call("/v1/workouts", { method: "POST", headers: WATCH, json: workout("A", at(d1, 17), []) });
      await post({ ...RUN, date: d3, start_time: "12:15" });
      await call("/v1/workouts", { method: "POST", headers: WATCH, json: workout("B", at(d4, 17), []) });

      const c = await ctx();
      const one = recentDay(c, d1);
      expect(one.items.map((i: any) => [i.id, i.status])).toEqual([["z2", "done"], [`${d1}-strength-1`, "done"]]);
      expect(one.done.map((x: any) => [x.kind, x.planned])).toEqual([["run", true], ["strength", true]]);
      expect(one.done[1]).toMatchObject({ session: "A", agenda_item_id: `${d1}-strength-1` });
      expect(one.summary).toEqual({ planned: 2, done: 2, skipped: 0, skipped_foundation: 0, skipped_bonus: 0, extra: 0 });

      expect(recentDay(c, d2).summary).toEqual({ planned: 1, done: 0, skipped: 1, skipped_foundation: 0, skipped_bonus: 1, extra: 0 });
      expect(recentDay(c, d2).items[0].status).toBe("skipped");
      expect(recentDay(c, d2).done).toEqual([]);

      const three = recentDay(c, d3);
      expect(three.items[0]).toMatchObject({ id: "ski", status: "skipped" });
      expect(three.done).toMatchObject([{ kind: "run", planned: false, agenda_item_id: null }]);
      expect(three.summary).toEqual({ planned: 1, done: 0, skipped: 1, skipped_foundation: 0, skipped_bonus: 1, extra: 1 });

      const four = recentDay(c, d4);
      expect(four.items).toEqual([]);
      expect(four.done).toMatchObject([{ kind: "strength", session: "B", planned: false, agenda_item_id: null }]);
      expect(four.summary).toEqual({ planned: 0, done: 0, skipped: 0, skipped_foundation: 0, skipped_bonus: 0, extra: 1 });

      // today is pending, never skipped, and shows up in the upcoming days with the same summary
      const today = c.agenda.days.find((d: any) => d.date === t);
      expect(today.items[0]).toMatchObject({ id: "tempo", status: "pending" });
      expect(today.summary).toEqual({ planned: 1, done: 0, skipped: 0, skipped_foundation: 0, skipped_bonus: 0, extra: 0 });
      // days with nothing planned and nothing done are not listed
      expect(c.agenda.recent.days.map((d: any) => d.date)).toEqual([d1, d2, d3, d4, t]);
    });

    it("places a late-evening strength workout on its Paris date, not the UTC one", async () => {
      const t = await todayLocal();
      const day = ago(t, 2);
      // 00:20 Paris on `nextLocal` is the previous UTC day (23:20Z in winter, 22:20Z in summer)
      const nextLocal = ago(t, 1);
      const candidates = ["23:20", "22:20"].map((hm) => Date.parse(`${day}T${hm}:00Z`) / 1000);
      const local = (e: number) => new Intl.DateTimeFormat("en-CA", { timeZone: "Europe/Paris", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hourCycle: "h23" }).format(new Date(e * 1000));
      const epoch = candidates.find((e) => local(e).endsWith("00:20"))!;
      await call("/v1/workouts", { method: "POST", headers: WATCH, json: workout("C", epoch, []) });
      const c = await ctx();
      expect(recentDay(c, nextLocal)?.done).toMatchObject([{ kind: "strength", session: "C", start_time: "00:20" }]);
      expect(recentDay(c, day)).toBeUndefined();
    });
  });
});
