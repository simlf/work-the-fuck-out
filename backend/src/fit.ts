// A planned run as a Garmin FIT workout file: header, one file_id, one workout, its workout_step messages, CRC.
// Numbers below are FIT profile ids (messages, fields, enum values).

type Bands = { hr_bpm?: [number, number]; pace_s_per_km?: [number, number] };
type Step = Bands & { dur_s?: number; dist_m?: number };
export type RunItem = {
  name?: string;
  duration_min?: number;
  distance_m?: number;
  max_distance_m?: number;
  target?: Bands & { zone?: number };
  steps?: (Step & { t: "warm" | "work" | "steady" | "cool"; reps?: number; rec?: Step })[];
  note?: string;
};

const ENUM = 0x00, UINT16 = 0x84, UINT32 = 0x86, STRING = 0x07, UINT32Z = 0x8c;
const SIZE: Record<number, number> = { [ENUM]: 1, [UINT16]: 2, [UINT32]: 4, [UINT32Z]: 4 };
const FILE_ID = 0, WORKOUT = 26, WORKOUT_STEP = 27;
const TIME = 0, DISTANCE = 1, REPEAT_UNTIL_STEPS = 6;
const SPEED = 0, HEART_RATE = 1, OPEN = 2;
const ACTIVE = 0, WARMUP = 2, COOLDOWN = 3, RECOVERY = 4;
const RUNNING = 1;
const FIT_EPOCH_S = 631065600;   // 1989-12-31T00:00:00Z

const STEP_KINDS = {
  warm: { name: "Echauffement", intensity: WARMUP },
  work: { name: "Effort", intensity: ACTIVE },
  steady: { name: "Allure stable", intensity: ACTIVE },
  cool: { name: "Retour au calme", intensity: COOLDOWN },
};

type Field = [num: number, type: number, value: number | string];

const le = (v: number, size: number) => Array.from({ length: size }, (_, i) => (v >>> (8 * i)) & 0xff);

const TEXT_BYTES = 254;   // a field is at most 255 bytes long, the last one being the null that ends a string
const byteLength = (s: string) => new TextEncoder().encode(s).length;

// Null-terminated UTF-8, longer text cut between two characters.
function cString(s: string): number[] {
  const encoder = new TextEncoder();
  const out: number[] = [];
  for (const char of s) {
    const bytes = encoder.encode(char);
    if (out.length + bytes.length > TEXT_BYTES) break;
    out.push(...bytes);
  }
  return [...out, 0];
}

// Strings are written at their exact length, so every message carries its own definition (all on local type 0).
function message(global: number, fields: Field[]): number[] {
  const encoded = fields.map(([num, type, value]) => ({ num, type, bytes: typeof value === "string" ? cString(value) : le(value, SIZE[type]) }));
  return [
    0x40, 0, 0, ...le(global, 2), encoded.length, ...encoded.flatMap((f) => [f.num, f.bytes.length, f.type]),
    0x00, ...encoded.flatMap((f) => f.bytes),
  ];
}

function crc16(bytes: number[]): number {
  const table = [0x0000, 0xcc01, 0xd801, 0x1400, 0xf001, 0x3c00, 0x2800, 0xe401, 0xa001, 0x6c00, 0x7800, 0xb401, 0x5000, 0x9c01, 0x8801, 0x4400];
  let crc = 0;
  for (const b of bytes) {
    for (const nibble of [b & 0xf, b >> 4]) crc = ((crc >> 4) & 0x0fff) ^ table[crc & 0xf] ^ table[nibble];
  }
  return crc;
}

type Target = { type: number; value: number; low: number; high: number };

// One target per step; heart rate wins over pace, being the main guide of the plan.
function target(t: (Bands & { zone?: number }) | undefined): Target {
  // A custom heart-rate value is beats + 100; lower numbers mean a percentage of the maximum.
  if (t?.hr_bpm) return { type: HEART_RATE, value: 0, low: t.hr_bpm[0] + 100, high: t.hr_bpm[1] + 100 };
  if (t?.pace_s_per_km) {
    const [fast, slow] = t.pace_s_per_km;
    return { type: SPEED, value: 0, low: Math.round(1e6 / slow), high: Math.round(1e6 / fast) };   // mm/s
  }
  if (t?.zone) return { type: HEART_RATE, value: t.zone, low: 0, high: 0 };
  return { type: OPEN, value: 0, low: 0, high: 0 };
}

type FitStep = { name?: string; durationType: number; durationValue: number; target: Target; intensity: number };

const extent = (s: Step) =>
  s.dist_m !== undefined
    ? { durationType: DISTANCE, durationValue: s.dist_m * 100 }   // centimetres
    : { durationType: TIME, durationValue: s.dur_s! * 1000 };     // milliseconds

function fitSteps(item: RunItem): FitStep[] {
  if (!item.steps) {
    const whole = { dur_s: item.duration_min === undefined ? undefined : item.duration_min * 60, dist_m: item.distance_m };
    return [{ name: item.name, ...extent(whole), target: target(item.target), intensity: ACTIVE }];
  }
  const out: FitStep[] = [];
  for (const s of item.steps) {
    const first = out.length;
    const { name, intensity } = STEP_KINDS[s.t];
    out.push({ name, ...extent(s), target: target(s), intensity });
    if (s.reps === undefined) continue;
    if (s.rec) out.push({ name: "Recup", ...extent(s.rec), target: target(s.rec), intensity: RECOVERY });
    // Repeats from the step `first` until done `reps` times in all.
    out.push({ durationType: REPEAT_UNTIL_STEPS, durationValue: first, target: { type: OPEN, value: s.reps, low: 0, high: 0 }, intensity: ACTIVE });
  }
  return out;
}

// A step has one duration, so a distance cap on a timed run can only be told in the first step's note.
// A note too long for a field loses its middle: the cap opens it, and the plan's notes close on when to stop for pain.
function firstNote(item: RunItem): string {
  const text = [item.max_distance_m === undefined ? "" : `Max ${item.max_distance_m} m.`, item.note ?? ""].filter(Boolean).join(" ");
  if (byteLength(text) <= TEXT_BYTES) return text;
  const mark = " ... ";
  const side = Math.floor((TEXT_BYTES - mark.length) / 2);
  const chars = [...text];
  let head = "", tail = "";
  for (let i = 0; byteLength(head + chars[i]) <= side; i++) head += chars[i];
  for (let i = chars.length - 1; byteLength(chars[i] + tail) <= side; i--) tail = chars[i] + tail;
  return head + mark + tail;
}

export function workoutFile(item: RunItem, createdAt: Date): Uint8Array<ArrayBuffer> {
  const steps = fitSteps(item);
  const note = firstNote(item);
  const data = [
    ...message(FILE_ID, [
      [0, ENUM, 5],          // type: workout
      [1, UINT16, 255],      // manufacturer: development
      [2, UINT16, 0],        // product
      [3, UINT32Z, 1],       // serial number
      [4, UINT32, Math.floor(createdAt.getTime() / 1000) - FIT_EPOCH_S],
    ]),
    ...message(WORKOUT, [
      [4, ENUM, RUNNING],
      [5, UINT32Z, 0x20],    // capabilities: tcx
      [6, UINT16, steps.length],
      [8, STRING, item.name ?? "Course"],
    ]),
    ...steps.flatMap((s, i) => {
      const fields: Field[] = [
        [254, UINT16, i],
        [1, ENUM, s.durationType],
        [2, UINT32, s.durationValue],
        [3, ENUM, s.target.type],
        [4, UINT32, s.target.value],
        [5, UINT32, s.target.low],
        [6, UINT32, s.target.high],
        [7, ENUM, s.intensity],
      ];
      if (s.name !== undefined) fields.push([0, STRING, s.name]);
      if (i === 0 && note) fields.push([8, STRING, note]);
      return message(WORKOUT_STEP, fields);
    }),
  ];
  const header = [14, 0x10, ...le(2132, 2), ...le(data.length, 4), ...new TextEncoder().encode(".FIT")];
  const file = [...header, ...le(crc16(header), 2), ...data];
  return new Uint8Array([...file, ...le(crc16(file), 2)]);
}
