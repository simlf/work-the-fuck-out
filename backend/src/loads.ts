// The watch's working loads: the shape of a copy, the copy derived from received sessions while the watch has
// not sent one, and the pages a watch can read (a big answer does not fit its memory).

export type Exercise = { w?: number; l?: number[]; lw?: number; h?: string; p?: boolean };
// rot = the watch's rotation pointer: index of the next session in the rotation.
export type Loads = { rot?: number; x: Record<string, Exercise> };

export class BadLoads extends Error {}

const KEY_RE = /^[A-Za-z0-9._~-]{1,128}$/;
const MAX_EXERCISES = 500;
const PAGE_BYTES = 6000;

function isObject(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

const isLoad = (v: unknown): v is number => typeof v === "number" && Number.isFinite(v) && v >= 0;
const isCount = (v: unknown): v is number => typeof v === "number" && Number.isInteger(v) && v >= 0;

const FIELDS: Record<keyof Exercise, (v: unknown) => boolean> = {
  w: isLoad,
  l: (v) => Array.isArray(v) && v.length > 0 && v.length <= 32 && v.every(isCount),
  lw: isLoad,
  h: (v) => typeof v === "string" && v.length <= 80,
  p: (v) => typeof v === "boolean",
};

export function parseLoads(b: Record<string, unknown>): Loads {
  for (const k of Object.keys(b)) if (k !== "rot" && k !== "x") throw new BadLoads(`unknown field ${k}`);
  if (b.rot !== undefined && !isCount(b.rot)) throw new BadLoads("rot must be an integer >= 0");
  const x = b.x ?? {};
  if (!isObject(x)) throw new BadLoads("x must map exercise key -> values");
  const keys = Object.keys(x);
  if (keys.length > MAX_EXERCISES) throw new BadLoads(`x holds at most ${MAX_EXERCISES} exercises`);
  for (const k of keys) {
    const e = x[k];
    if (!KEY_RE.test(k) || !isObject(e) || Object.keys(e).length === 0) throw new BadLoads(`x.${k} must be an exercise with values`);
    for (const [f, v] of Object.entries(e)) {
      if (!Object.hasOwn(FIELDS, f) || !FIELDS[f as keyof Exercise](v)) throw new BadLoads(`x.${k}.${f} is not valid`);
    }
  }
  // An empty app has nothing to say: storing it would hide the copy it is about to read back.
  if (keys.length === 0 && b.rot === undefined) throw new BadLoads("an empty copy is never stored");
  return { rot: b.rot as number | undefined, x: x as Loads["x"] };
}

// The same values give the same text, whatever order the keys came in: the watch's dictionaries have none of their own.
export function sameLoads(a: Loads, b: Loads): boolean {
  const text = (v: unknown) =>
    JSON.stringify(v, (_, o) => (isObject(o) ? Object.fromEntries(Object.entries(o).sort(([p], [q]) => (p < q ? -1 : 1))) : o));
  return text(a) === text(b);
}

// What the progression rule needs to know of an exercise, from the compiled sessions of a plan.
export type Entry = { sets?: number; lo?: number; hi?: number; hold?: number; inc?: number };

export type DoneSet = { k: string; r: number; w: number | null };
export type DoneSession = { session: string; entries: Record<string, Entry>; sets: DoneSet[] };

const originOf = (k: string) => k.split("~")[0];

// Same text as the watch's Fmt.kg.
const kg = (v: number) => (Math.round(v * 10) % 10 === 0 ? String(Math.round(v)) : v.toFixed(1));

// A try of the next load, as the watch offers one: the first set one step above the working weight and every
// other set back at it. The session record has no field that says so.
function tryOf(working: number | undefined, inc: number, weights: number[]): { from: number } | null {
  const same = (a: number, b: number) => Math.abs(a - b) < 0.01;
  if (working === undefined || inc <= 0 || weights.length === 0 || !same(weights[0], working + inc)) return null;
  return weights.slice(1).every((w) => same(w, working)) ? { from: working } : null;
}

// Replays the sessions, oldest first, through the watch's double progression (Workout.applyProgression).
export function deriveLoads(sessions: DoneSession[], rotation: string[]): Loads {
  const x: Record<string, Exercise> = {};
  let rot: number | undefined;
  for (const s of sessions) {
    const reps = new Map<string, number[]>();
    const weights = new Map<string, number[]>();
    const lastW = new Map<string, number>();
    for (const set of s.sets) {
      reps.set(set.k, [...(reps.get(set.k) ?? []), set.r]);
      if (set.w !== null) {
        weights.set(set.k, [...(weights.get(set.k) ?? []), set.w]);
        lastW.set(set.k, set.w);
      }
    }
    const replaced = new Set([...reps.keys()].filter((k) => originOf(k) !== k).map(originOf));
    for (const [k, done] of reps) {
      const own = s.entries[k];
      const tried = tryOf(x[k]?.w, own?.inc ?? 0, weights.get(k) ?? []);
      // The weight on a set is the working weight in force, even for an exercise swapped out mid-block; after a
      // try, it is the weight the try was made from.
      const w = tried ? tried.from : lastW.get(k);
      if (w !== undefined) x[k] = { ...x[k], w };
      if (replaced.has(k)) continue;
      const origin = s.entries[originOf(k)];
      // An alternative lists only what differs from the exercise it replaces: a range or a hold of its own
      // keeps it from inheriting either.
      const range = own?.lo === undefined && own?.hold === undefined ? origin : own;
      const hi = range?.hi;
      const held = tried !== null && done[0] >= (range?.lo ?? Infinity);
      const before = x[k]?.l;
      const e: Exercise = (x[k] = { ...x[k] });
      // A failed try keeps what the first set did at the working weight; alone, it changes nothing.
      if (tried === null || held || done.length > 1) {
        e.l = tried !== null && !held && before ? [before[0], ...done.slice(1)] : done;
        const last = lastW.get(k);
        if (last !== undefined) e.lw = last;
      }
      if (hi === undefined) continue;
      // After a try the other sets were not at the load it raises to, so only holding it raises.
      const top = tried === null && done.length >= (origin?.sets ?? Infinity) && done.every((r) => r >= hi);
      const inc = own?.inc ?? 0;
      delete e.h;
      e.p = false;
      if ((top || held) && inc > 0 && w !== undefined) {
        e.w = w + inc;
        e.h = `+${kg(inc)} kg, repars a ${range!.lo} reps`;
        e.p = true;
      } else if (top) {
        e.h = "Top atteint : rends-le plus dur";
      }
    }
    const at = rotation.indexOf(s.session);
    if (at >= 0) rot = (at + 1) % rotation.length;
  }
  return { rot, x };
}

// One page of a copy from the `offset`-th exercise in key order; `next` is the following offset, or null.
export function page(loads: Loads, offset: number): Loads & { next: number | null } {
  const keys = Object.keys(loads.x).sort();
  const x: Loads["x"] = {};
  let size = 0;
  let i = offset;
  while (i < keys.length) {
    size += JSON.stringify(keys[i]).length + JSON.stringify(loads.x[keys[i]]).length + 2;
    if (size > PAGE_BYTES && i > offset) break;
    x[keys[i]] = loads.x[keys[i]];
    i++;
  }
  return { rot: loads.rot, x, next: i < keys.length ? i : null };
}
