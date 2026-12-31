// Intent: the approved plan "Plan the run recap on Strava, with the session's objective" and its two answers (name the
// target pace with the owner's words; say the objective and what was run). Its wording rules, its table of special
// cases and "never the session's name or note, no heart rate" give the expected values. All figures are invented.
// The last line names the project's page, wtfo.simonlefourn.fr: the ask to link it there instead of the repository.
import { exports } from "cloudflare:workers";
import { env } from "cloudflare:test";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const AGENT = { Authorization: "Bearer agent-token" };
const WATCH = { Authorization: "Bearer watch-token" };
const DAY = "2026-11-10";
const CREDIT = "Séance prévue avec WTFO : wtfo.simonlefourn.fr";

const call = (method: string, path: string, json?: unknown, headers: Record<string, string> = AGENT) =>
  exports.default.fetch(new Request(`https://wtfo.test${path}`, { method, headers, body: json === undefined ? undefined : JSON.stringify(json) }));

// Name and note as a private agenda words them: none of it may be published.
const PRIVATE = { name: "Repere objectif", note: "Repere 1h99, FC sous 143, mollet" };

const INTERVALS = {
  kind: "run",
  type: "interval",
  ...PRIVATE,
  duration_min: 44,
  max_distance_m: 7000,
  target: { hr_bpm: [110, 150] },
  steps: [
    { t: "warm", dur_s: 720, hr_bpm: [110, 140] },
    { t: "work", dur_s: 180, reps: 6, pace_s_per_km: [280, 290], rec: { dur_s: 120 } },
    { t: "cool", dur_s: 360 },
  ],
};
const EASY = { kind: "run", type: "easy", ...PRIVATE, duration_min: 40, max_distance_m: 7000, target: { hr_bpm: [110, 150] } };

const lap = (duration_s: number, distance_m: number) => ({ duration_s, distance_m });
const WARM = lap(720, 1790);
const EFFORT = lap(180, 632);   // 4:45/km
const REST = lap(120, 250);
const COOL = lap(360, 900);
const reps = (n: number) => Array.from({ length: n }, () => [EFFORT, REST]).flat();

async function plan(items: unknown[]) {
  expect((await call("PUT", "/v1/agenda", { days: [{ date: DAY, items }] })).status).toBe(200);
}

async function record(extra: Record<string, unknown> = {}) {
  const run = { kind: "run", date: DAY, start_time: "18:00", duration_s: 2880, distance_m: 7100, avg_hr: 151, ...extra };
  return (await (await call("POST", "/v1/runs", run)).json()) as { id: number };
}

const recapOf = async (id: number) =>
  (await (await call("GET", `/v1/runs/${id}/recap`)).json()) as { title?: string; description?: string; reason?: string };

const text = (...lines: string[]) => `${lines.join("\n")}\n\n${CREDIT}`;

beforeEach(async () => {
  // The agenda refuses past days: it is written on the day it plans.
  vi.useFakeTimers({ toFake: ["Date"] });
  vi.setSystemTime(new Date(`${DAY}T10:00:00Z`));
  for (const t of ["agenda", "agenda_history", "runs", "limits"]) await env.DB.prepare(`DELETE FROM ${t}`).run();
});
afterEach(() => vi.useRealTimers());

describe("run recap", () => {
  it("tells the objective and the efforts run, under the owner's words for the pace", async () => {
    await plan([{ ...INTERVALS, recap: "allure semi" }]);
    const { id } = await record({ laps: [WARM, ...reps(6), COOL] });
    expect(await recapOf(id)).toEqual({
      id,
      date: DAY,
      title: "Fractionné · 6 × 3 min",
      description: text("Objectif : 6 × 3 min à allure semi (4:40 à 4:50/km), récup 2 min", "Couru : 6 × 3 min à 4:45/km en moyenne"),
    });
  });

  it("counts fewer efforts when the session was cut short, and never the cool-down as one", async () => {
    await plan([INTERVALS]);
    // Four repeats, then straight home: the watch's next lap is far longer than an effort.
    const { id } = await record({ duration_s: 2160, laps: [WARM, ...reps(4), lap(240, 560)] });
    expect(await recapOf(id)).toMatchObject({
      title: "Fractionné · 4 × 3 min",
      description: text("Objectif : 6 × 3 min entre 4:40 et 4:50/km, récup 2 min", "Couru : 4 × 3 min à 4:45/km en moyenne"),
    });
  });

  it("adds up the laps of one step, and counts an effort from 90 % of its length", async () => {
    await plan([INTERVALS]);
    // Auto-lap splits the warm-up and the first effort. The second effort stops 1 s short of 90 %.
    const laps = [lap(400, 1000), lap(320, 790), lap(100, 351), lap(62, 218), REST, lap(161, 565), REST, ...reps(4), COOL];
    const { id } = await record({ laps });
    expect(await recapOf(id)).toMatchObject({ description: expect.stringContaining("\nCouru : 5 × 3 min à 4:45/km en moyenne\n") });
  });

  it.each([600, 480])("finds the efforts after a warm-up cut to %i s, recoveries being as long as efforts", async (warm) => {
    const [first, work, last] = INTERVALS.steps;
    await plan([{ ...INTERVALS, steps: [first, { ...work, dur_s: 120, rec: { dur_s: 120 } }, last] }]);
    const laps = [lap(warm, 1500), ...Array.from({ length: 6 }, () => [lap(120, 421), lap(120, 250)]).flat(), COOL];
    const { id } = await record({ laps });
    expect(await recapOf(id)).toMatchObject({
      title: "Fractionné · 6 × 2 min",
      description: expect.stringContaining("\nCouru : 6 × 2 min à 4:45/km en moyenne\n"),
    });
  });

  it("does not let a recovery cut short take in the next effort", async () => {
    const [first, work, last] = INTERVALS.steps;
    await plan([{ ...INTERVALS, steps: [first, { ...work, dur_s: 120, rec: { dur_s: 180 } }, last] }]);
    const effort = lap(120, 421);
    const { id } = await record({ laps: [WARM, effort, lap(60, 125), ...Array.from({ length: 5 }, () => [effort, lap(180, 375)]).flat(), COOL] });
    expect(await recapOf(id)).toMatchObject({ description: expect.stringContaining("\nCouru : 6 × 2 min à 4:45/km en moyenne\n") });
  });

  it("gives the objective alone when a scrap of a lap puts the reading out of place", async () => {
    const work = { t: "work", dur_s: 300, reps: 5, pace_s_per_km: [295, 305], rec: { dur_s: 150 } };
    await plan([{ kind: "run", type: "interval", duration_min: 55, max_distance_m: 7000, steps: [INTERVALS.steps[0], work, INTERVALS.steps[2]] }]);
    const effort = lap(300, 995);
    const rest = lap(150, 310);
    // Auto-lap fires 1 s before the end of the third effort.
    const laps = [lap(720, 1700), effort, rest, effort, rest, lap(299, 1000), lap(1, 5), rest, effort, rest, effort, rest, COOL];
    const { id } = await record({ duration_s: 3330, distance_m: 9100, laps });
    expect(await recapOf(id)).toEqual({
      id,
      date: DAY,
      title: "Fractionné · 5 × 5 min",
      description: text("Objectif : 5 × 5 min entre 4:55 et 5:05/km, récup 2 min 30"),
    });
  });

  it.each([400, 1000])("reads no efforts in the auto-laps of a steady run, with %i m recoveries planned", async (rec) => {
    const work = { t: "work", dist_m: 1000, reps: 5, pace_s_per_km: [280, 290], rec: { dist_m: rec } };
    await plan([{ kind: "run", type: "interval", duration_min: 44, max_distance_m: 7000, steps: [work] }]);
    // Run without the workout: one lap per kilometre, all at about the same pace.
    const { id } = await record({ duration_s: 2700, laps: [388, 392, 385, 390, 383, 391, 387].map((s) => lap(s, 1000)) });
    const got = await recapOf(id);
    expect(got.title).toBe("Fractionné · 5 × 1 km");
    expect(got.description).not.toContain("Couru");
  });

  it("tells no efforts from a steady run when each spans several auto-laps", async () => {
    const work = { t: "work", dist_m: 2000, reps: 2, pace_s_per_km: [280, 290], rec: { dur_s: 180 } };
    const steps = [{ t: "warm", dur_s: 600 }, work, { t: "cool", dur_s: 600 }];
    await plan([{ kind: "run", type: "interval", duration_min: 48, max_distance_m: 7000, steps }]);
    const { id } = await record({ distance_m: 8000, laps: Array.from({ length: 8 }, () => lap(360, 1000)) });
    expect(await recapOf(id)).toEqual({
      id,
      date: DAY,
      title: "Fractionné · 2 × 2 km",
      description: text("Objectif : 2 × 2 km entre 4:40 et 4:50/km, récup 3 min"),
    });
  });

  it("tells each block of a session by distance, leaving out words that fit only one pace", async () => {
    await plan([
      {
        kind: "run",
        type: "interval",
        ...PRIVATE,
        max_distance_m: 7000,
        recap: "allure semi",
        steps: [
          { t: "warm", dur_s: 600 },
          { t: "work", dist_m: 1000, reps: 2, pace_s_per_km: [300, 310], rec: { dur_s: 90 } },
          { t: "work", dist_m: 400, reps: 2, pace_s_per_km: [240, 250], rec: { dist_m: 200 } },
        ],
      },
    ]);
    const km = [lap(305, 1000), lap(90, 180)];
    const fast = [lap(98, 400), lap(75, 200)];
    const { id } = await record({ laps: [lap(600, 1500), ...km, ...km, ...fast, ...fast] });
    expect(await recapOf(id)).toMatchObject({
      title: "Fractionné",
      description: text(
        "Objectif : 2 × 1 km entre 5:00 et 5:10/km, récup 1 min 30 puis 2 × 400 m entre 4:00 et 4:10/km, récup 200 m",
        "Couru : 2 × 1 km à 5:05/km puis 2 × 400 m à 4:05/km en moyenne",
      ),
    });
  });

  it("gives an easy run its planned length, with nothing from its name, note or heart rate", async () => {
    await plan([EASY]);
    const { id } = await record({ duration_s: 2400 });
    expect(await recapOf(id)).toEqual({ id, date: DAY, title: "Course facile", description: text("Objectif : 40 min sans forcer") });
  });

  it("writes the objective alone without a recognised effort, up to a quarter off the plan", async () => {
    await plan([INTERVALS]);
    // 44 min planned: 33 min is exactly a quarter short.
    const { id } = await record({ duration_s: 1980 });
    expect(await recapOf(id)).toMatchObject({
      title: "Fractionné · 6 × 3 min",
      description: text("Objectif : 6 × 3 min entre 4:40 et 4:50/km, récup 2 min"),
    });
    await env.DB.prepare("DELETE FROM runs").run();
    const short = await record({ duration_s: 1979, laps: [lap(1979, 5000)] });
    expect(await recapOf(short.id)).toEqual({ id: short.id, date: DAY, reason: "the run is more than a quarter off the plan" });
  });

  it("writes nothing for an unplanned run, cardio, or a session turned off", async () => {
    await plan([EASY]);
    const planned = await record({ duration_s: 2400 });
    const second = await record({ start_time: "20:00", duration_s: 2400 });
    const cardio = await record({ kind: "cardio", modality: "bike", start_time: "07:00", distance_m: 12000 });
    expect((await recapOf(second.id)).reason).toBe("no planned session for this run");
    expect((await recapOf(cardio.id)).reason).toBe("only runs have a recap");
    await plan([{ ...EASY, recap: false }]);
    expect(await recapOf(planned.id)).toEqual({ id: planned.id, date: DAY, reason: "the recap is turned off for this session" });
  });

  it("keeps the first laps a run was sent with, also those sent after the run", async () => {
    await plan([INTERVALS]);
    const sent = { garmin_activity_id: "900001" };
    const { id } = await record(sent);
    await record({ ...sent, laps: [WARM, ...reps(6), COOL] });
    await record({ ...sent, laps: [WARM, ...reps(2), COOL] });
    expect((await recapOf(id)).title).toBe("Fractionné · 6 × 3 min");
    expect((await recapOf(id)).description).toContain("Couru : 6 × 3 min");
  });

  it("is read by the agent token only, and refuses a recap field or laps it cannot use", async () => {
    await plan([EASY]);
    const { id } = await record();
    expect((await call("GET", `/v1/runs/${id}/recap`, undefined, {})).status).toBe(401);
    expect((await call("GET", `/v1/runs/${id}/recap`, undefined, WATCH)).status).toBe(403);
    expect((await call("GET", `/v1/runs/${id + 1}/recap`)).status).toBe(404);
    for (const recap of [true, "", "a".repeat(41)]) {
      expect((await call("PUT", "/v1/agenda", { days: [{ date: DAY, items: [{ ...EASY, recap }] }] })).status).toBe(400);
    }
    const run = { kind: "run", date: DAY, start_time: "21:00", duration_s: 600 };
    for (const laps of [[], [{ duration_s: 600 }], [{ ...lap(600, 1000), name: "x" }]]) {
      expect((await call("POST", "/v1/runs", { ...run, laps })).status).toBe(400);
    }
    expect((await call("POST", "/v1/runs", { ...run, kind: "cardio", modality: "bike", laps: [lap(600, 1000)] })).status).toBe(400);
  });
});
