import type { ConfidenceLabel, PlanMeta } from "./types.js";
import { PlanError } from "./types.js";

export type ParsedVec = { x: number; y: number; z: number };

export type ParsedSurface = {
  id: string;
  kind: "wall" | "door" | "window" | "opening" | "floor" | "unknown";
  confidence: ConfidenceLabel;
  confidenceScore: number;
  dimensions: ParsedVec;
  /** Column 0, the width axis. */
  right: ParsedVec;
  /** Column 2. */
  normal: ParsedVec;
  position: ParsedVec;
  parentId: string | null;
  isOpen: boolean;
  x1: number;
  y1: number;
  x2: number;
  y2: number;
  length: number;
};

export type ParsedObject = {
  id: string;
  category: string;
  confidence: ConfidenceLabel;
  confidenceScore: number;
  dimensions: ParsedVec;
  position: ParsedVec;
  /** Plan yaw of local +X, radians. */
  rotation: number;
  x: number;
  y: number;
};

export type ParsedSection = {
  label: string;
  x: number;
  y: number;
  story: number;
};

export type ParsedScan = {
  walls: ParsedSurface[];
  doors: ParsedSurface[];
  windows: ParsedSurface[];
  openings: ParsedSurface[];
  objects: ParsedObject[];
  sections: ParsedSection[];
  meta: PlanMeta;
};

const CONFIDENCE_SCORE: Record<ConfidenceLabel, number> = {
  high: 0.98,
  medium: 0.74,
  low: 0.42,
};

export function enumKey(value: unknown): string {
  if (typeof value === "string") return value;
  if (value && typeof value === "object") {
    const keys = Object.keys(value as object);
    if (keys.length) return keys[0];
  }
  return "unknown";
}

function asConfidence(value: unknown): ConfidenceLabel {
  const key = enumKey(value).toLowerCase();
  if (key === "high" || key === "medium" || key === "low") return key;
  return "medium";
}

function asVec3(value: unknown): ParsedVec {
  if (Array.isArray(value) && value.length >= 3) {
    return { x: Number(value[0]) || 0, y: Number(value[1]) || 0, z: Number(value[2]) || 0 };
  }
  if (value && typeof value === "object") {
    const v = value as Record<string, unknown>;
    return { x: Number(v.x) || 0, y: Number(v.y) || 0, z: Number(v.z) || 0 };
  }
  return { x: 0, y: 0, z: 0 };
}

function doorIsOpen(category: unknown): boolean {
  if (!category || typeof category !== "object") return false;
  const door = (category as Record<string, unknown>).door;
  if (!door || typeof door !== "object") return false;
  const d = door as Record<string, unknown>;
  return Boolean(d.isOpen ?? d._0);
}

function num(value: unknown, fallback = 0): number {
  const n = typeof value === "number" ? value : Number(value);
  return Number.isFinite(n) ? n : fallback;
}

export function surfaceFromJson(raw: unknown, fallbackKind: ParsedSurface["kind"]): ParsedSurface | null {
  if (!raw || typeof raw !== "object") return null;
  const s = raw as Record<string, unknown>;
  const transform = s.transform;
  if (!Array.isArray(transform) || transform.length < 16) return null;
  const t = transform.map((n) => num(n));
  const right = { x: t[0], y: t[1], z: t[2] };
  const normal = { x: t[8], y: t[9], z: t[10] };
  const position = { x: t[12], y: t[13], z: t[14] };
  const dimensions = asVec3(s.dimensions);
  const kindKey = enumKey(s.category);
  let kind = fallbackKind;
  if (kindKey === "wall" || kindKey === "door" || kindKey === "window" || kindKey === "opening" || kindKey === "floor") {
    kind = kindKey;
  }
  const rl = Math.hypot(right.x, right.z) || 1;
  const rx = right.x / rl;
  const rz = right.z / rl;
  const half = Math.abs(dimensions.x) / 2;
  const x1 = position.x - rx * half;
  const y1 = position.z - rz * half;
  const x2 = position.x + rx * half;
  const y2 = position.z + rz * half;
  const confidence = asConfidence(s.confidence);
  const id = String(s.identifier ?? s.id ?? "");
  if (!id) return null;
  return {
    id,
    kind,
    confidence,
    confidenceScore: CONFIDENCE_SCORE[confidence],
    dimensions,
    right,
    normal,
    position,
    parentId: s.parentIdentifier ? String(s.parentIdentifier) : null,
    isOpen: doorIsOpen(s.category),
    x1,
    y1,
    x2,
    y2,
    length: Math.hypot(x2 - x1, y2 - y1),
  };
}

function objectFromJson(raw: unknown): ParsedObject | null {
  if (!raw || typeof raw !== "object") return null;
  const s = raw as Record<string, unknown>;
  const transform = s.transform;
  if (!Array.isArray(transform) || transform.length < 16) return null;
  const t = transform.map((n) => num(n));
  const right = { x: t[0], z: t[2] };
  const position = { x: t[12], y: t[13], z: t[14] };
  const confidence = asConfidence(s.confidence);
  const id = String(s.identifier ?? s.id ?? "");
  if (!id) return null;
  return {
    id,
    category: enumKey(s.category),
    confidence,
    confidenceScore: CONFIDENCE_SCORE[confidence],
    dimensions: asVec3(s.dimensions),
    position,
    rotation: Math.atan2(right.z, right.x),
    x: position.x,
    y: position.z,
  };
}

function sectionFromJson(raw: unknown): ParsedSection | null {
  if (!raw || typeof raw !== "object") return null;
  const s = raw as Record<string, unknown>;
  const c = asVec3(s.center);
  const label = typeof s.label === "string" ? s.label : enumKey(s.label);
  if (!label || label === "unknown") return null;
  return { label, x: c.x, y: c.z, story: num(s.story) };
}

function dedupeById<T extends { id: string }>(items: T[]): T[] {
  const seen = new Set<string>();
  const out: T[] = [];
  for (const item of items) {
    if (seen.has(item.id)) continue;
    seen.add(item.id);
    out.push(item);
  }
  return out;
}

function readSurfaces(list: unknown, kind: ParsedSurface["kind"]): ParsedSurface[] {
  if (!Array.isArray(list)) return [];
  return list.map((item) => surfaceFromJson(item, kind)).filter((s): s is ParsedSurface => Boolean(s));
}

function readObjects(list: unknown): ParsedObject[] {
  if (!Array.isArray(list)) return [];
  return list.map(objectFromJson).filter((s): s is ParsedObject => Boolean(s));
}

function readSections(list: unknown): ParsedSection[] {
  if (!Array.isArray(list)) return [];
  return list.map(sectionFromJson).filter((s): s is ParsedSection => Boolean(s));
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

function metaFrom(value: unknown): PlanMeta {
  const m = isRecord(value) ? value : {};
  return {
    addressLine1: String(m.addressLine1 ?? m.address ?? "Untitled scan"),
    addressLine2: String(m.addressLine2 ?? ""),
    agencyName: String(m.agencyName ?? "Beleef"),
    logoText: String(m.logoText ?? m.agencyName ?? "Beleef"),
    capturedAt: m.capturedAt ? String(m.capturedAt) : undefined,
    captureMethod: m.captureMethod ? String(m.captureMethod) : undefined,
    deviceModel: m.deviceModel ? String(m.deviceModel) : undefined,
    level: m.level ? String(m.level) : "Ground",
    trueNorthClockwiseFromPlanUpDeg:
      m.trueNorthClockwiseFromPlanUpDeg == null ? undefined : num(m.trueNorthClockwiseFromPlanUpDeg),
    cameraFacingHeadingDeg: m.cameraFacingHeadingDeg == null ? undefined : num(m.cameraFacingHeadingDeg),
    disclaimer: m.disclaimer ? String(m.disclaimer) : undefined,
  };
}

function parseRoomLike(room: Record<string, unknown>, into: ParsedScan, includeSections: boolean) {
  into.walls.push(...readSurfaces(room.walls, "wall"));
  into.doors.push(...readSurfaces(room.doors, "door"));
  into.windows.push(...readSurfaces(room.windows, "window"));
  into.openings.push(...readSurfaces(room.openings, "opening"));
  into.objects.push(...readObjects(room.objects));
  if (includeSections) into.sections.push(...readSections(room.sections));
}

/**
 * Accepts a CapturedRoom, a CapturedStructure, or a wrapper
 * `{ structure | room, beleef }` produced by the Beleef capture app.
 */
export function parseRoomPlan(input: unknown, metaOverride?: Partial<PlanMeta>): ParsedScan {
  if (!isRecord(input)) throw new PlanError("That file isn't a RoomPlan capture.");

  let beleef: unknown = input.beleef;
  let body: Record<string, unknown> = input;
  if (isRecord(input.structure)) {
    body = input.structure;
    beleef = input.beleef ?? input.meta;
  } else if (isRecord(input.room) && !Array.isArray(input.walls) && !Array.isArray(input.rooms)) {
    body = input.room;
    beleef = input.beleef ?? input.meta;
  }

  const scan: ParsedScan = {
    walls: [],
    doors: [],
    windows: [],
    openings: [],
    objects: [],
    sections: [],
    meta: { ...metaFrom(beleef), ...cleanOverride(metaOverride) },
  };

  const rooms = Array.isArray(body.rooms) ? body.rooms.filter(isRecord) : null;
  const topWalls = readSurfaces(body.walls, "wall");

  if (rooms && topWalls.length) {
    scan.walls = topWalls;
    scan.doors = readSurfaces(body.doors, "door");
    scan.windows = readSurfaces(body.windows, "window");
    scan.openings = readSurfaces(body.openings, "opening");
    scan.objects = readObjects(body.objects);
    const topSections = readSections(body.sections);
    scan.sections = topSections.length ? topSections : rooms.flatMap((r) => readSections(r.sections));
  } else if (rooms) {
    for (const room of rooms) parseRoomLike(room, scan, true);
    scan.sections.push(...readSections(body.sections));
  } else if (Array.isArray(body.walls) || Array.isArray(body.doors) || Array.isArray(body.sections)) {
    parseRoomLike(body, scan, true);
  } else {
    throw new PlanError("That file isn't a RoomPlan capture. Export CapturedRoom or CapturedStructure JSON.");
  }

  scan.walls = dedupeById(scan.walls).filter((w) => w.kind === "wall" && w.length > 0.05);
  scan.doors = dedupeById(scan.doors);
  scan.windows = dedupeById(scan.windows);
  scan.openings = dedupeById(scan.openings);
  scan.objects = dedupeById(scan.objects);

  const seen = new Set<string>();
  scan.sections = scan.sections.filter((s) => {
    const key = `${s.label}:${s.x.toFixed(2)}:${s.y.toFixed(2)}`;
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });

  if (!scan.walls.length) {
    throw new PlanError("This capture has no walls. Scan the room again with LiDAR.");
  }
  return scan;
}

function cleanOverride(meta?: Partial<PlanMeta>): Partial<PlanMeta> {
  if (!meta) return {};
  const out: Partial<PlanMeta> = {};
  (Object.keys(meta) as (keyof PlanMeta)[]).forEach((key) => {
    if (meta[key] !== undefined) (out as Record<string, unknown>)[key] = meta[key];
  });
  return out;
}
