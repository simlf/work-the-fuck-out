// Title, description and tonnage of one recorded strength session. No network and no database: the route reads
// the session and hands it over, and the text is what gets published, so it carries nothing else.

// One entry of a compiled session's `ex` map (tools/build_program.py). An alternative omits what it shares with the
// exercise it replaces.
export type Exercise = {
  n: string;
  lo?: number;
  hold?: number;
  ps?: 1; // per side
  ph?: 1; // the weight is ONE dumbbell
  db?: 1; // a per-hand exercise done with a single dumbbell
  add?: 1; // the weight is added to bodyweight
  bw?: 1; // a pull-up or a dip: the body is lifted
};

export type CompiledSession = {
  // Set by a compiler that writes db and bw. Without it, their absence says nothing.
  tv?: number;
  ex: Record<string, Exercise>;
};

export type LoggedSet = { exercise: string; reps: number; weight: number | null };

export type RecapInput = {
  session: string;
  sets: LoggedSet[];
  // The session as the plan the watch ran compiled it; null when that plan is not known.
  plan: CompiledSession | null;
  // Names to show for keys `plan` does not have. They name a line and never count towards the total.
  names?: Record<string, string>;
  // Set: pull-ups and dips count it on top of the added load. Unset: only loads count.
  bodyweightKg?: number;
};

export type Recap = { title: string; description: string; tonnage_kg: number | null };

export const CREDIT = "Enregistré avec WTFO : github.com/simlf/work-the-fuck-out";

const fr = (n: number) => String(Math.round(n * 100) / 100).replace(".", ",");

// The exercise with what it inherits from the one it replaces, or null when the plan does not have it.
function exerciseOf(plan: CompiledSession | null, key: string): (Exercise & { timed: boolean }) | null {
  const own = plan?.ex[key];
  if (!own) return null;
  const origin = plan!.ex[key.split("~")[0]];
  const hold = own.hold ?? (own.lo === undefined ? origin?.hold : undefined);
  return { ...own, timed: hold !== undefined };
}

// Kilograms one set moved, or null when the plan does not say enough to know.
function setTonnage(set: LoggedSet, ex: ReturnType<typeof exerciseOf>, tv: boolean, bodyweightKg?: number): number | null {
  const load = set.weight ?? 0;
  if (load === 0 && bodyweightKg === undefined) return 0;
  if (!ex) return null;
  if (ex.timed) return 0;
  if (bodyweightKg !== undefined && !tv) return null;
  // Two sides and per hand: two dumbbells (lunges) or one (one-arm row), which only db tells apart.
  if (ex.ph && ex.ps && !tv) return null;
  const body = bodyweightKg !== undefined && ex.bw ? bodyweightKg : 0;
  const dumbbells = ex.ph && !ex.db ? 2 : 1;
  const sides = ex.ps ? 2 : 1;
  return (load * dumbbells + body) * set.reps * sides;
}

function exerciseLine(sets: LoggedSet[], name: string, ex: ReturnType<typeof exerciseOf>): string {
  // Consecutive sets at the same weight read as one group.
  const groups: { weight: number | null; reps: number[] }[] = [];
  for (const s of sets) {
    const last = groups[groups.length - 1];
    if (last && last.weight === s.weight) last.reps.push(s.reps);
    else groups.push({ weight: s.weight, reps: [s.reps] });
  }
  const parts = groups.map(({ weight, reps }) => {
    const unit = ex?.timed ? " s" : "";
    let text = reps.every((r) => r === reps[0]) ? `${reps.length} × ${reps[0]}${unit}` : `${reps.join("/")}${unit}`;
    if (ex?.ps) text += " par côté";
    // 0 is "no added load" or "never set": neither is a weight to show.
    if (weight) text += ` à ${ex?.add ? "+" : ""}${fr(weight)} kg${ex?.ph && !ex.db ? " par main" : ""}`;
    return text;
  });
  return `- ${name} : ${parts.join(", ")}`;
}

export function recap({ session, sets, plan, names, bodyweightKg }: RecapInput): Recap {
  // A set logged with no rep was not performed.
  const done = sets.filter((s) => s.reps > 0);
  const tv = plan?.tv !== undefined;
  let total: number | null = 0;
  const byExercise = new Map<string, LoggedSet[]>();
  for (const s of done) {
    const kg = setTonnage(s, exerciseOf(plan, s.exercise), tv, bodyweightKg);
    total = total === null || kg === null ? null : total + kg;
    byExercise.set(s.exercise, [...(byExercise.get(s.exercise) ?? []), s]);
  }

  const lines = [...byExercise].map(([key, own]) => {
    const ex = exerciseOf(plan, key);
    return exerciseLine(own, ex?.n ?? names?.[key] ?? key.slice(key.indexOf(".") + 1), ex);
  });

  // Under 50 kg the one-decimal figure would read "0,0 t".
  const tonnes = total !== null && total >= 50 ? `${(total / 1000).toFixed(1).replace(".", ",")} t` : null;
  const count = `${done.length} série${done.length > 1 ? "s" : ""}`;
  return {
    title: tonnes ? `Muscu ${session} · ${tonnes}` : `Muscu ${session}`,
    description: [tonnes ? `${tonnes} soulevées en ${count}` : count, lines.join("\n"), CREDIT].filter(Boolean).join("\n\n"),
    tonnage_kg: total === null ? null : Math.round(total * 100) / 100,
  };
}
