// Title and description of one planned run. No network and no database: the route reads the run and its agenda item
// and hands them over. The text gets published and a session's name and note are private, so neither is an input
// here, nor is anything about heart rate.
import type { RunItem } from "./fit";

export type Lap = { duration_s: number; distance_m: number };

export type RunRecapInput = {
  type: string;
  duration_min?: number;
  distance_m?: number;
  // The run's own target pace, [fast, slow] in seconds per km. Steps carry their own.
  pace_s_per_km?: [number, number];
  steps?: RunItem["steps"];
  // What the owner wants the target pace called.
  words?: string;
  done: { duration_s: number; distance_m: number | null; laps: Lap[] | null };
};

export type RunRecap = { title: string; description: string } | { reason: string };

export const RUN_CREDIT = "Séance prévue avec WTFO : github.com/simlf/work-the-fuck-out";

const TITLES: Record<string, string> = {
  z2: "Endurance fondamentale",
  easy: "Course facile",
  tempo: "Tempo",
  interval: "Fractionné",
  long: "Sortie longue",
  recovery: "Récupération",
  free: "Course libre",
};
const GENTLE = ["z2", "easy", "long", "recovery", "free"];

type Step = NonNullable<RunItem["steps"]>[number];
type Extent = { dur_s?: number; dist_m?: number };

const clock = (s: number) => `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
const metres = (m: number) => (m < 1000 ? `${m} m` : `${String(m / 1000).replace(".", ",")} km`);

function extent({ dur_s, dist_m }: Extent): string {
  if (dist_m !== undefined) return metres(dist_m);
  const s = dur_s!;
  if (s < 60) return `${s} s`;
  return s % 60 ? `${Math.floor(s / 60)} min ${String(s % 60).padStart(2, "0")}` : `${s / 60} min`;
}

function target([fast, slow]: [number, number], words: string | undefined): string {
  return words ? ` à ${words} (${clock(fast)} à ${clock(slow)}/km)` : ` entre ${clock(fast)} et ${clock(slow)}/km`;
}

// The blocks worth telling: warm-up and cool-down are left out, unless there is nothing else.
function mainBlocks(steps: Step[]): Step[] {
  const main = steps.filter((s) => s.t === "work" || s.t === "steady");
  return main.length > 0 ? main : steps;
}

// The session as the watch runs it, one entry per step it laps: repeats unrolled, each followed by its recovery.
function segments(steps: Step[]): (Extent & { block?: Step })[] {
  const main = mainBlocks(steps);
  return steps.flatMap((s) =>
    Array.from({ length: s.reps ?? 1 }).flatMap(() => [
      { dur_s: s.dur_s, dist_m: s.dist_m, block: main.includes(s) ? s : undefined },
      ...(s.rec ? [{ dur_s: s.rec.dur_s, dist_m: s.rec.dist_m }] : []),
    ]),
  );
}

type Tally = { count: number; duration_s: number; distance_m: number };

// The laps taken together, `count` saying how many went in.
const tally = (laps: Lap[]): Tally =>
  laps.reduce<Tally>((t, l) => ({ count: t.count + 1, duration_s: t.duration_s + l.duration_s, distance_m: t.distance_m + l.distance_m }), {
    count: 0,
    duration_s: 0,
    distance_m: 0,
  });
// Speeds compared as cross products, so that a lap without distance or duration needs no case of its own.
const faster = (a: Lap, b: Lap, by: number) => a.distance_m * b.duration_s > b.distance_m * a.duration_s * by;
const size = (step: Extent, lap: Lap) => (step.dist_m === undefined ? lap.duration_s : lap.distance_m);

// Whether what was run has the planned length of a step: from 90 %, and past 110 % it is something else, such as the
// cool-down reached early.
function fills(step: Extent, lap: Lap): boolean {
  const want = (step.dist_m ?? step.dur_s)!;
  return size(step, lap) * 10 >= want * 9 && size(step, lap) * 10 <= want * 11;
}

// One reading of the laps, the lap `next` taken as the first effort. A step may span several laps (auto-lap), so laps
// are added while they bring the total closer to the planned length and are run at about the same pace: a step cut
// short must not take in the next one.
function read(plan: ReturnType<typeof segments>, laps: Lap[], next: number) {
  const byBlock = new Map<Step, Lap[]>();
  const left = laps.slice(0, next);
  for (const seg of plan) {
    if (next >= laps.length) break;
    const want = (seg.dist_m ?? seg.dur_s)!;
    let step = laps[next++];
    const own = [step];
    while (next < laps.length) {
      const lap = laps[next];
      const more = size(seg, step) + size(seg, lap);
      if (more * 10 > want * 11 || Math.abs(more - want) >= Math.abs(size(seg, step) - want)) break;
      if (faster(step, lap, 1.2) || faster(lap, step, 1.2)) break;
      step = tally([step, lap]);
      own.push(laps[next++]);
    }
    if (seg.block && fills(seg, step)) byBlock.set(seg.block, [...(byBlock.get(seg.block) ?? []), step]);
    else left.push(...own);
  }
  return { byBlock, all: tally([...byBlock.values()].flat()), left: [...left, ...laps.slice(next)] };
}

// The efforts found in the laps. Where they start is not told by the plan (a warm-up may be cut short), so each lap is
// tried as the first effort: the reading with the most efforts wins, then the fastest. It is believed only when no lap
// it leaves out looks like an effort itself, with the length of a block and not clearly slower than that block's
// efforts: otherwise the laps were read out of place, or are not the planned session (auto-laps of a steady run).
function efforts(steps: Step[], laps: Lap[]): Map<Step, Tally> {
  const all = segments(steps);
  const plan = all.slice(all.findIndex((s) => s.block));
  const best = laps
    .map((_, start) => read(plan, laps, start))
    .reduce((a, b) => (b.all.count > a.all.count || (b.all.count === a.all.count && faster(b.all, a.all, 1)) ? b : a));
  const found = new Map([...best.byBlock].map(([block, own]) => [block, tally(own)]));
  const missed = [...found].some(([block, t]) => best.left.some((lap) => fills(block, lap) && !faster(t, lap, 1.1)));
  return missed ? new Map() : found;
}

const repeated = (s: Step, count: number) => ((s.reps ?? 1) > 1 ? `${count} × ${extent(s)}` : extent(s));

const near = (done: number | null, planned: number) => done !== null && Math.abs(done - planned) * 4 <= planned;

// Whether the run stayed within a quarter of what was planned.
function asPlanned({ duration_min, distance_m, steps, done }: RunRecapInput): boolean {
  if (duration_min !== undefined) return near(done.duration_s, duration_min * 60);
  if (distance_m !== undefined) return near(done.distance_m, distance_m);
  const all = segments(steps!);
  const time = all.reduce((sum, s) => sum + (s.dist_m === undefined ? s.dur_s! : 0), 0);
  const length = all.reduce((sum, s) => sum + (s.dist_m ?? 0), 0);
  if (length === 0) return near(done.duration_s, time);
  if (time === 0) return near(done.distance_m, length);
  // Steps by time and by distance give no total, only a floor on each.
  return done.duration_s * 4 >= time * 3 && done.distance_m !== null && done.distance_m * 4 >= length * 3;
}

export function runRecap(input: RunRecapInput): RunRecap {
  const { type, steps, words, done } = input;
  const label = TITLES[type] ?? "Course";
  const blocks = steps ? mainBlocks(steps) : [];
  const run = steps && done.laps ? efforts(steps, done.laps) : new Map<Step, Tally>();
  const ran = blocks.flatMap((b) => {
    const t = run.get(b);
    return t && t.distance_m > 0 ? [`${repeated(b, t.count)} à ${clock(Math.round((t.duration_s * 1000) / t.distance_m))}/km`] : [];
  });
  if (ran.length === 0 && !asPlanned(input)) return { reason: "the run is more than a quarter off the plan" };

  let objective: string;
  if (steps) {
    // The words name one pace: with blocks at different paces nothing says which.
    const paces = new Set(blocks.flatMap((b) => (b.pace_s_per_km ? [String(b.pace_s_per_km)] : [])));
    const named = paces.size === 1 ? words : undefined;
    objective = blocks
      .map((b) => {
        const pace = b.pace_s_per_km ? target(b.pace_s_per_km, named) : "";
        return `${repeated(b, b.reps ?? 1)}${pace}${b.rec ? `, récup ${extent(b.rec)}` : ""}`;
      })
      .join(" puis ");
  } else {
    const whole = input.duration_min !== undefined ? `${input.duration_min} min` : metres(input.distance_m!);
    const pace = input.pace_s_per_km;
    objective = whole + (pace ? target(pace, words) : GENTLE.includes(type) ? " sans forcer" : "");
  }

  // A single block names the session, with the repeats really run when there were fewer.
  const only = blocks.length === 1 ? blocks[0] : undefined;
  const title = only ? `${label} · ${repeated(only, run.get(only)?.count ?? only.reps ?? 1)}` : label;
  const lines = [`Objectif : ${objective}`, ran.length > 0 ? `Couru : ${ran.join(" puis ")} en moyenne` : ""];
  return { title, description: `${lines.filter(Boolean).join("\n")}\n\n${RUN_CREDIT}` };
}
