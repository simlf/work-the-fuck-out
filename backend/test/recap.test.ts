// Intent: the approved plan "Plan the weights and tonnage recap on Strava" - an agent reads, for a recorded session,
// the title, description and tonnage to publish. Its example session B and its counting rules are the expected values.
// The last line names the project's page, wtfo.simonlefourn.fr: the ask to link it there instead of the repository.
import { exports } from "cloudflare:workers";
import { env } from "cloudflare:test";
import { beforeEach, describe, expect, it } from "vitest";
// Real compiled sessions of the author's profile (mise run fixtures writes them).
import sA from "./fixtures/sessions/sA.json";
import sB from "./fixtures/sessions/sB.json";

const AGENT = { Authorization: "Bearer agent-token" };
const WATCH = { Authorization: "Bearer watch-token" };
const START = Math.floor(Date.parse("2026-12-30T17:00:00Z") / 1000);

const get = (path: string, headers: Record<string, string> = AGENT) =>
  exports.default.fetch(new Request(`https://wtfo.test${path}`, { headers }));
const send = (method: string, path: string, headers: Record<string, string>, json: unknown) =>
  exports.default.fetch(new Request(`https://wtfo.test${path}`, { method, headers, body: JSON.stringify(json) }));

async function pushPlan(sessions: Record<string, unknown>): Promise<number> {
  const res = await send("PUT", "/v1/plan", AGENT, { source: {}, loads: {}, rotation: Object.keys(sessions), sessions });
  return ((await res.json()) as { version: number }).version;
}

// What the watch posts after a session.
async function upload(session: string, sets: unknown[], planVersion?: number): Promise<number> {
  const record = { id: session, start: START, dur: 2900, sets, ...(planVersion ? { plan_version: planVersion } : {}) };
  return ((await (await send("POST", "/v1/workouts", WATCH, record)).json()) as { id: number }).id;
}

const recapOf = async (id: number) =>
  (await (await get(`/v1/workouts/${id}/recap`)).json()) as { title: string; description: string; tonnage_kg: number | null };

const sets = (k: string, n: number, r: number, w?: number) =>
  Array.from({ length: n }, (_, i) => ({ k, r, rd: i + 1, ...(w === undefined ? {} : { w }) }));

// The plan's example: 25 working sets.
const EXAMPLE_B = [
  ...sets("B.romanian-deadlift", 3, 8, 70),
  ...sets("B.dips-lestes", 3, 6, 12.5),
  ...sets("B.squat-bulgare", 3, 8, 16),
  ...sets("B.lat-pulldown", 3, 10, 50),
  ...sets("B.curl-biceps-halteres", 3, 12, 12),
  ...sets("B.extension-triceps-nuque-poulie", 3, 12, 15),
  ...sets("B.mollets", 3, 15, 10),
  ...sets("B.face-pull", 2, 15, 15),
  ...sets("B.hollow-hold", 2, 30),
];

beforeEach(async () => {
  for (const t of ["sets", "workouts", "plan_sessions", "plans"]) await env.DB.prepare(`DELETE FROM ${t}`).run();
});

describe("session recap", () => {
  it("gives the title, the description and the tonnage of the example session", async () => {
    const id = await upload("B", EXAMPLE_B, await pushPlan({ B: sB }));
    expect(await recapOf(id)).toEqual({
      id,
      session: "B",
      date: "2026-12-30T17:00:00.000Z",
      duration_min: 48,
      title: "Muscu B · 7,7 t",
      description: [
        "7,7 t soulevées en 25 séries",
        "",
        "- Romanian deadlift : 3 × 8 à 70 kg",
        "- Dips lestes : 3 × 6 à +12,5 kg",
        "- Squat bulgare : 3 × 8 par côté à 16 kg par main",
        "- Lat pulldown : 3 × 10 à 50 kg",
        "- Curl biceps halteres : 3 × 12 à 12 kg par main",
        "- Extension triceps nuque poulie : 3 × 12 à 15 kg",
        "- Mollets : 3 × 15 à 10 kg par main",
        "- Face pull : 2 × 15 à 15 kg",
        "- Hollow hold : 2 × 30 s",
        "",
        "Enregistré avec WTFO : wtfo.simonlefourn.fr",
      ].join("\n"),
      tonnage_kg: 7695,
    });
    // The list an agent finds sessions in gives the id the recap is read by.
    const list = (await (await get("/v1/workouts?since=2026-12-01")).json()) as { workouts: { id: number }[] };
    expect(list.workouts.map((w) => w.id)).toEqual([id]);
  });

  it("counts the one-arm row's single dumbbell twice and two-dumbbell unilateral work four times", async () => {
    const version = await pushPlan({ A: sA, B: sB });
    const row = await upload("A", sets("A.rowing-buste-supporte~rowing-haltere-un-bras", 1, 10, 30), version);
    expect(await recapOf(row)).toMatchObject({ tonnage_kg: 600, description: expect.stringContaining("1 × 10 par côté à 30 kg\n") });
    const lunges = await upload("B", sets("B.squat-bulgare~fentes-marchees-halteres", 1, 10, 30), version);
    expect((await recapOf(lunges)).tonnage_kg).toBe(1200);
  });

  it("keeps the order of the reps and splits a change of weight", async () => {
    const lifted = [...sets("B.lat-pulldown", 1, 10, 50), ...sets("B.lat-pulldown", 1, 8, 50), ...sets("B.lat-pulldown", 1, 6, 55), ...sets("B.lat-pulldown", 1, 0, 55)];
    const out = await recapOf(await upload("B", lifted, await pushPlan({ B: sB })));
    expect(out.description).toContain("- Lat pulldown : 10/8 à 50 kg, 1 × 6 à 55 kg\n");
    expect(out.description).toContain("1,2 t soulevées en 3 séries");
  });

  it("gives no total when the plan cannot say how a loaded set counts", async () => {
    const noTotal = { title: "Muscu B", tonnage_kg: null };
    const current = await pushPlan({ B: sB });
    const stranger = await recapOf(await upload("B", [...EXAMPLE_B, ...sets("B.inconnu", 1, 5, 20)], current));
    expect(stranger).toMatchObject(noTotal);
    expect(stranger.description).toMatch(/^26 séries\n\n- Romanian deadlift/);

    await env.DB.prepare("DELETE FROM workouts").run();
    const noPlan = await recapOf(await upload("B", EXAMPLE_B));
    expect(noPlan).toMatchObject(noTotal);
    expect(noPlan.description).toContain("- Romanian deadlift : 3 × 8 à 70 kg");

    // A plan compiled before the attributes existed: two dumbbells or one is not known.
    await env.DB.prepare("DELETE FROM workouts").run();
    const { tv: _, ...old } = sB;
    expect(await recapOf(await upload("B", EXAMPLE_B, await pushPlan({ B: old })))).toMatchObject(noTotal);
  });

  it("gives no total for a weight never set, and keeps it for added load at 0", async () => {
    // The watch sends 0 for both: an unset weight on a plain lift, and dips done without a belt.
    const version = await pushPlan({ B: sB });
    const unset = await recapOf(await upload("B", [...EXAMPLE_B, ...sets("B.lat-pulldown", 1, 10, 0)], version));
    expect(unset).toMatchObject({ title: "Muscu B", tonnage_kg: null });
    expect(unset.description).toContain("- Lat pulldown : 3 × 10 à 50 kg, 1 × 10\n");

    await env.DB.prepare("DELETE FROM workouts").run();
    const noBelt = await recapOf(await upload("B", sets("B.dips-lestes", 3, 6, 0).concat(sets("B.lat-pulldown", 3, 10, 50)), version));
    expect(noBelt).toMatchObject({ title: "Muscu B · 1,5 t", tonnage_kg: 1500 });
    expect(noBelt.description).toContain("- Dips lestes : 3 × 6\n");
  });

  it("is read by the agent token only", async () => {
    const id = await upload("B", EXAMPLE_B, await pushPlan({ B: sB }));
    expect((await get(`/v1/workouts/${id}/recap`, {})).status).toBe(401);
    expect((await get(`/v1/workouts/${id}/recap`, WATCH)).status).toBe(403);
    expect((await get(`/v1/workouts/${id + 1}/recap`)).status).toBe(404);
    expect((await get("/v1/workouts/abc/recap")).status).toBe(404);
  });
});
