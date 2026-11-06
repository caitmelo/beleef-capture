import type { PlanMeta } from "./types.js";

/** Ground-truth room, metres, y south, x east. Open-plan living includes dining. */
export type TruthRoom = {
  id: string;
  category: string;
  x0: number;
  y0: number;
  x1: number;
  y1: number;
  width: number;
  depth: number;
  area: number;
};

export type SampleBundle = {
  structure: Record<string, unknown>;
  meta: PlanMeta;
  truth: {
    rooms: TruthRoom[];
    totalArea: number;
    width: number;
    depth: number;
    fragmentId: string;
  };
};

type Edge = { x1: number; y1: number; x2: number; y2: number; rooms: string[]; tag?: string };

const HEIGHT = 2.7;

const ROOM_DEFS: { id: string; category: string; x0: number; y0: number; x1: number; y1: number; tag?: string }[] = [
  { id: "living", category: "livingRoom", x0: 0, y0: 0, x1: 7.5, y1: 4.8 },
  { id: "kitchen", category: "kitchen", x0: 7.5, y0: 0, x1: 10.8, y1: 4.8 },
  { id: "laundry", category: "unidentified", x0: 10.8, y0: 0, x1: 13.8, y1: 2.2 },
  { id: "bath", category: "bathroom", x0: 10.8, y0: 2.2, x1: 13.8, y1: 4.8 },
  { id: "hall", category: "unidentified", x0: 0, y0: 4.8, x1: 13.8, y1: 6.0 },
  { id: "bed1", category: "bedroom", x0: 0, y0: 6.0, x1: 4.8, y1: 10.5 },
  { id: "ensuite", category: "bathroom", x0: 4.8, y0: 6.0, x1: 7.5, y1: 8.2 },
  { id: "wir", category: "unidentified", x0: 4.8, y0: 8.2, x1: 7.5, y1: 10.5 },
  { id: "bed2", category: "bedroom", x0: 7.5, y0: 6.0, x1: 10.8, y1: 10.5 },
  { id: "bed3", category: "bedroom", x0: 10.8, y0: 6.0, x1: 13.8, y1: 10.5, tag: "bed3-east" },
];

export const sampleMeta: PlanMeta = {
  addressLine1: "42 Willoughby Road",
  addressLine2: "Cremorne NSW 2090",
  agencyName: "Beleef",
  logoText: "Beleef",
  capturedAt: "2026-10-12T23:40:00.000Z",
  captureMethod: "roomplan-lidar",
  deviceModel: "iPhone 16 Pro",
  level: "Ground",
  trueNorthClockwiseFromPlanUpDeg: 14,
  disclaimer: "Indicative only. Dimensions to scanned wall surfaces. Not for construction.",
};

function mulberry32(seed: number) {
  let a = seed >>> 0;
  return () => {
    a |= 0;
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function uid(n: number): string {
  return `b1eef000-0000-4000-8000-${n.toString(16).padStart(12, "0")}`;
}

function keyOf(x1: number, y1: number, x2: number, y2: number): string {
  const a = `${x1.toFixed(3)},${y1.toFixed(3)}`;
  const b = `${x2.toFixed(3)},${y2.toFixed(3)}`;
  return a < b ? `${a}|${b}` : `${b}|${a}`;
}

function splitEdges(edges: Edge[]): Edge[] {
  const pts: { x: number; y: number }[] = [];
  for (const e of edges) {
    pts.push({ x: e.x1, y: e.y1 }, { x: e.x2, y: e.y2 });
  }
  const out: Edge[] = [];
  for (const e of edges) {
    const dx = e.x2 - e.x1;
    const dy = e.y2 - e.y1;
    const len = Math.hypot(dx, dy) || 1;
    const hits = [0, len];
    for (const p of pts) {
      const t = ((p.x - e.x1) * dx + (p.y - e.y1) * dy) / len;
      const px = e.x1 + (dx / len) * t;
      const py = e.y1 + (dy / len) * t;
      if (Math.hypot(px - p.x, py - p.y) < 0.03 && t > 0.08 && t < len - 0.08) hits.push(t);
    }
    hits.sort((a, b) => a - b);
    const ts: number[] = [];
    for (const t of hits) {
      if (!ts.length || t - ts[ts.length - 1] > 0.05) ts.push(t);
    }
    for (let i = 0; i < ts.length - 1; i++) {
      const t0 = ts[i];
      const t1 = ts[i + 1];
      out.push({
        x1: e.x1 + (dx / len) * t0,
        y1: e.y1 + (dy / len) * t0,
        x2: e.x1 + (dx / len) * t1,
        y2: e.y1 + (dy / len) * t1,
        rooms: e.rooms,
        tag: e.tag,
      });
    }
  }
  return out;
}

function wallTransform(x1: number, y1: number, x2: number, y2: number, yCenter: number) {
  const dx = x2 - x1;
  const dy = y2 - y1;
  const L = Math.hypot(dx, dy) || 1;
  const rx = dx / L;
  const rz = dy / L;
  const nx = -rz;
  const nz = rx;
  return {
    transform: [rx, 0, rz, 0, 0, 1, 0, 0, nx, 0, nz, 0, (x1 + x2) / 2, yCenter, (y1 + y2) / 2, 1],
    dimensions: [L, HEIGHT, 0],
    length: L,
  };
}

function objectTransform(x: number, z: number, yaw: number, height: number) {
  const c = Math.cos(yaw);
  const s = Math.sin(yaw);
  return [c, 0, s, 0, 0, 1, 0, 0, -s, 0, c, 0, x, height / 2, z, 1];
}

type SurfaceJson = Record<string, unknown>;

function surfaceJson(opts: {
  id: string;
  category: unknown;
  confidence: string;
  transform: number[];
  dimensions: number[];
  parent?: string | null;
}): SurfaceJson {
  return {
    identifier: opts.id,
    parentIdentifier: opts.parent ?? null,
    category: opts.category,
    confidence: opts.confidence,
    completedEdges: [],
    curve: null,
    dimensions: opts.dimensions,
    transform: opts.transform.map((n) => Math.round(n * 1e6) / 1e6),
    story: 0,
    polygonCorners: [],
  };
}

export function buildSample(seed = 42): SampleBundle {
  const rand = mulberry32(seed);
  const rawEdges: Edge[] = [];
  for (const r of ROOM_DEFS) {
    const sides: Edge[] = [
      { x1: r.x0, y1: r.y0, x2: r.x1, y2: r.y0, rooms: [r.id] },
      { x1: r.x1, y1: r.y0, x2: r.x1, y2: r.y1, rooms: [r.id], tag: r.tag && r.x1 === 13.8 ? "bed3-east" : undefined },
      { x1: r.x1, y1: r.y1, x2: r.x0, y2: r.y1, rooms: [r.id] },
      { x1: r.x0, y1: r.y1, x2: r.x0, y2: r.y0, rooms: [r.id] },
    ];
    rawEdges.push(...sides);
  }
  const split = splitEdges(rawEdges);
  const groups = new Map<string, Edge>();
  for (const e of split) {
    const k = keyOf(e.x1, e.y1, e.x2, e.y2);
    const existing = groups.get(k);
    if (!existing) groups.set(k, { ...e, rooms: [...e.rooms] });
    else existing.rooms.push(...e.rooms.filter((id) => !existing.rooms.includes(id)));
  }

  type WallRec = {
    id: string;
    roomId: string;
    x1: number;
    y1: number;
    x2: number;
    y2: number;
    confidence: string;
    cleanLength: number;
  };
  const walls: WallRec[] = [];
  let n = 1;

  const noiseCopy = (e: Edge) => {
    const dx = e.x2 - e.x1;
    const dy = e.y2 - e.y1;
    const L = Math.hypot(dx, dy) || 1;
    const ux = dx / L;
    const uy = dy / L;
    const nx = -uy;
    const ny = ux;
    const lat = (rand() - 0.5) * 0.024;
    const along = (rand() - 0.5) * 0.012;
    const stretch = (rand() - 0.5) * 0.014;
    let x1 = e.x1 + nx * lat + ux * (along - stretch / 2);
    let y1 = e.y1 + ny * lat + uy * (along - stretch / 2);
    let x2 = e.x2 + nx * lat + ux * (along + stretch / 2);
    let y2 = e.y2 + ny * lat + uy * (along + stretch / 2);
    const jitter = (rand() - 0.5) * 4.2 * (Math.PI / 180);
    const mx = (x1 + x2) / 2;
    const my = (y1 + y2) / 2;
    const co = Math.cos(jitter);
    const si = Math.sin(jitter);
    const rot = (x: number, y: number) => {
      const ddx = x - mx;
      const ddy = y - my;
      return [mx + co * ddx - si * ddy, my + si * ddx + co * ddy] as const;
    };
    [x1, y1] = rot(x1, y1);
    [x2, y2] = rot(x2, y2);
    return { x1, y1, x2, y2 };
  };

  for (const e of groups.values()) {
    const rooms = e.rooms.length ? e.rooms : ["living"];
    for (const roomId of rooms) {
      const noisy = noiseCopy(e);
      const confidence = e.tag === "bed3-east" ? "medium" : "high";
      walls.push({
        id: uid(n++),
        roomId,
        ...noisy,
        confidence,
        cleanLength: Math.hypot(e.x2 - e.x1, e.y2 - e.y1),
      });
    }
  }

  const cx = walls.reduce((s, w) => s + (w.x1 + w.x2) / 2, 0) / walls.length;
  const cy = walls.reduce((s, w) => s + (w.y1 + w.y2) / 2, 0) / walls.length;
  const global = 6.5 * (Math.PI / 180);
  const gco = Math.cos(global);
  const gsi = Math.sin(global);
  const spin = (x: number, y: number) => {
    const dx = x - cx;
    const dy = y - cy;
    return { x: cx + gco * dx - gsi * dy, y: cy + gsi * dx + gco * dy };
  };
  for (const w of walls) {
    const a = spin(w.x1, w.y1);
    const b = spin(w.x2, w.y2);
    w.x1 = a.x;
    w.y1 = a.y;
    w.x2 = b.x;
    w.y2 = b.y;
  }

  const fragmentId = uid(n++);
  const fragA = spin(15.4, -0.8);
  const fragB = spin(15.62, -0.72);
  walls.push({
    id: fragmentId,
    roomId: "living",
    x1: fragA.x,
    y1: fragA.y,
    x2: fragB.x,
    y2: fragB.y,
    confidence: "low",
    cleanLength: Math.hypot(fragB.x - fragA.x, fragB.y - fragA.y),
  });

  type OpeningSpec = {
    kind: "door" | "window" | "opening";
    x: number;
    y: number;
    width: number;
    height: number;
    sill: number;
    confidence: string;
    along: "x" | "y";
  };
  const openingSpecs: OpeningSpec[] = [
    { kind: "door", x: 1.7, y: 0, width: 0.92, height: 2.04, sill: 0, confidence: "high", along: "x" },
    { kind: "window", x: 4.7, y: 0, width: 2.1, height: 1.4, sill: 0.9, confidence: "high", along: "x" },
    { kind: "window", x: 0, y: 2.5, width: 1.8, height: 1.35, sill: 0.9, confidence: "high", along: "y" },
    { kind: "window", x: 9.15, y: 0, width: 1.6, height: 1.2, sill: 1.0, confidence: "high", along: "x" },
    { kind: "window", x: 12.3, y: 0, width: 0.9, height: 0.8, sill: 1.45, confidence: "low", along: "x" },
    { kind: "window", x: 13.8, y: 3.5, width: 0.7, height: 0.6, sill: 1.55, confidence: "high", along: "y" },
    { kind: "opening", x: 7.5, y: 2.4, width: 1.6, height: 2.1, sill: 0, confidence: "high", along: "y" },
    { kind: "door", x: 10.8, y: 1.1, width: 0.82, height: 2.04, sill: 0, confidence: "high", along: "y" },
    { kind: "opening", x: 2.4, y: 4.8, width: 1.4, height: 2.1, sill: 0, confidence: "high", along: "x" },
    { kind: "door", x: 9.1, y: 4.8, width: 0.82, height: 2.04, sill: 0, confidence: "high", along: "x" },
    { kind: "door", x: 12.3, y: 4.8, width: 0.76, height: 2.04, sill: 0, confidence: "high", along: "x" },
    { kind: "door", x: 1.15, y: 6.0, width: 0.82, height: 2.04, sill: 0, confidence: "high", along: "x" },
    { kind: "door", x: 9.15, y: 6.0, width: 0.82, height: 2.04, sill: 0, confidence: "high", along: "x" },
    { kind: "door", x: 12.25, y: 6.0, width: 0.82, height: 2.04, sill: 0, confidence: "high", along: "x" },
    { kind: "door", x: 4.8, y: 7.05, width: 0.76, height: 2.04, sill: 0, confidence: "high", along: "y" },
    { kind: "door", x: 4.8, y: 9.25, width: 0.76, height: 2.04, sill: 0, confidence: "high", along: "y" },
    { kind: "window", x: 2.4, y: 10.5, width: 1.8, height: 1.4, sill: 0.85, confidence: "high", along: "x" },
    { kind: "window", x: 0, y: 8.3, width: 1.2, height: 1.4, sill: 0.85, confidence: "high", along: "y" },
    { kind: "window", x: 9.15, y: 10.5, width: 1.5, height: 1.35, sill: 0.9, confidence: "high", along: "x" },
    { kind: "window", x: 12.3, y: 10.5, width: 1.4, height: 1.35, sill: 0.9, confidence: "high", along: "x" },
    { kind: "window", x: 13.8, y: 8.4, width: 1.2, height: 1.35, sill: 0.9, confidence: "high", along: "y" },
  ];

  function nearestWall(x: number, y: number, along: "x" | "y") {
    let best: WallRec | null = null;
    let bestD = Infinity;
    for (const w of walls) {
      if (w.id === fragmentId) continue;
      const dx = w.x2 - w.x1;
      const dy = w.y2 - w.y1;
      const horizontal = Math.abs(dy) < Math.abs(dx);
      if (along === "x" && !horizontal) continue;
      if (along === "y" && horizontal) continue;
      const L = Math.hypot(dx, dy) || 1;
      const t = ((x - w.x1) * dx + (y - w.y1) * dy) / (L * L);
      if (t < -0.05 || t > 1.05) continue;
      const px = w.x1 + dx * Math.max(0, Math.min(1, t));
      const py = w.y1 + dy * Math.max(0, Math.min(1, t));
      const d = Math.hypot(px - x, py - y);
      if (d < bestD) {
        bestD = d;
        best = w;
      }
    }
    return best;
  }

  const openingJson: { door: SurfaceJson[]; window: SurfaceJson[]; opening: SurfaceJson[] } = {
    door: [],
    window: [],
    opening: [],
  };
  const openingByRoom = new Map<string, typeof openingJson>();

  for (const spec of openingSpecs) {
    const spun = spin(spec.x, spec.y);
    const host = nearestWall(spun.x, spun.y, spec.along);
    if (!host) continue;
    const dx = host.x2 - host.x1;
    const dy = host.y2 - host.y1;
    const L = Math.hypot(dx, dy) || 1;
    const t = Math.max(0.08, Math.min(0.92, ((spun.x - host.x1) * dx + (spun.y - host.y1) * dy) / (L * L)));
    const px = host.x1 + dx * t;
    const py = host.y1 + dy * t;
    const rx = dx / L;
    const rz = dy / L;
    const nx = -rz;
    const nz = rx;
    const id = uid(n++);
    const category =
      spec.kind === "door"
        ? { door: { isOpen: false } }
        : spec.kind === "window"
          ? { window: {} }
          : { opening: {} };
    const json = surfaceJson({
      id,
      category,
      confidence: spec.confidence,
      transform: [rx, 0, rz, 0, 0, 1, 0, 0, nx, 0, nz, 0, px, spec.sill + spec.height / 2, py, 1],
      dimensions: [spec.width, spec.height, 0],
      parent: host.id,
    });
    openingJson[spec.kind].push(json);
    const bucket = openingByRoom.get(host.roomId) ?? { door: [], window: [], opening: [] };
    bucket[spec.kind].push(json);
    openingByRoom.set(host.roomId, bucket);
  }

  type Obj = { category: string; x: number; y: number; w: number; d: number; h: number; yaw: number; confidence: string; room: string };
  const objects: Obj[] = [
    { category: "sofa", x: 2.3, y: 3.55, w: 2.1, d: 0.9, h: 0.85, yaw: 0, confidence: "high", room: "living" },
    { category: "table", x: 5.7, y: 2.35, w: 1.6, d: 0.9, h: 0.75, yaw: 0, confidence: "high", room: "living" },
    { category: "chair", x: 5.7, y: 1.5, w: 0.45, d: 0.45, h: 0.8, yaw: 0.2, confidence: "medium", room: "living" },
    { category: "sink", x: 9.3, y: 0.45, w: 0.7, d: 0.5, h: 0.9, yaw: 0, confidence: "high", room: "kitchen" },
    { category: "stove", x: 8.15, y: 0.45, w: 0.6, d: 0.6, h: 0.9, yaw: 0, confidence: "high", room: "kitchen" },
    { category: "refrigerator", x: 7.95, y: 4.25, w: 0.7, d: 0.7, h: 1.8, yaw: Math.PI, confidence: "high", room: "kitchen" },
    { category: "washerDryer", x: 12.15, y: 0.5, w: 0.65, d: 0.65, h: 0.9, yaw: 0, confidence: "high", room: "laundry" },
    { category: "toilet", x: 12.15, y: 4.35, w: 0.4, d: 0.65, h: 0.45, yaw: Math.PI, confidence: "high", room: "bath" },
    { category: "bathtub", x: 12.7, y: 2.7, w: 1.6, d: 0.75, h: 0.55, yaw: Math.PI / 2, confidence: "high", room: "bath" },
    { category: "sink", x: 11.15, y: 2.45, w: 0.55, d: 0.45, h: 0.85, yaw: Math.PI, confidence: "high", room: "bath" },
    { category: "toilet", x: 5.15, y: 6.45, w: 0.4, d: 0.65, h: 0.45, yaw: 0, confidence: "high", room: "ensuite" },
    { category: "sink", x: 6.9, y: 6.45, w: 0.5, d: 0.42, h: 0.85, yaw: 0, confidence: "high", room: "ensuite" },
    { category: "bed", x: 2.35, y: 8.5, w: 2.1, d: 1.7, h: 0.6, yaw: Math.PI / 2, confidence: "high", room: "bed1" },
    { category: "bed", x: 9.15, y: 8.55, w: 1.5, d: 2.05, h: 0.55, yaw: 0, confidence: "high", room: "bed2" },
    { category: "bed", x: 12.3, y: 8.5, w: 1.4, d: 2.05, h: 0.55, yaw: 0, confidence: "high", room: "bed3" },
    { category: "chair", x: 6.4, y: 5.4, w: 0.48, d: 0.48, h: 0.8, yaw: 0.4, confidence: "low", room: "hall" },
  ];

  const objectJson: SurfaceJson[] = [];
  const objectsByRoom = new Map<string, SurfaceJson[]>();
  for (const o of objects) {
    const p = spin(o.x, o.y);
    const json = {
      identifier: uid(n++),
      parentIdentifier: null,
      category: o.category,
      confidence: o.confidence,
      dimensions: [o.w, o.h, o.d],
      transform: objectTransform(p.x, p.y, o.yaw + global, o.h).map((v) => Math.round(v * 1e6) / 1e6),
      story: 0,
      attributes: [],
    };
    objectJson.push(json);
    const list = objectsByRoom.get(o.room) ?? [];
    list.push(json);
    objectsByRoom.set(o.room, list);
  }

  const sectionSpecs = [
    { room: "living", label: "livingRoom", x: 2.3, y: 2.4 },
    { room: "living", label: "diningRoom", x: 5.7, y: 2.4 },
    { room: "kitchen", label: "kitchen", x: 9.15, y: 2.4 },
    { room: "laundry", label: "unidentified", x: 12.3, y: 1.05 },
    { room: "bath", label: "bathroom", x: 12.3, y: 3.5 },
    { room: "hall", label: "unidentified", x: 6.9, y: 5.4 },
    { room: "bed1", label: "bedroom", x: 2.4, y: 8.25 },
    { room: "ensuite", label: "bathroom", x: 6.15, y: 7.1 },
    { room: "wir", label: "unidentified", x: 6.15, y: 9.3 },
    { room: "bed2", label: "bedroom", x: 9.15, y: 8.25 },
    { room: "bed3", label: "bedroom", x: 12.3, y: 8.25 },
  ];
  const sections = sectionSpecs.map((s) => {
    const p = spin(s.x, s.y);
    return { label: s.label, center: [Math.round(p.x * 1e4) / 1e4, 0, Math.round(p.y * 1e4) / 1e4], story: 0, room: s.room };
  });

  const wallJsonByRoom = new Map<string, SurfaceJson[]>();
  const allWallJson: SurfaceJson[] = [];
  for (const w of walls) {
    const built = wallTransform(w.x1, w.y1, w.x2, w.y2, HEIGHT / 2);
    const json = surfaceJson({
      id: w.id,
      category: { wall: {} },
      confidence: w.confidence,
      transform: built.transform,
      dimensions: [built.length, HEIGHT, 0],
    });
    allWallJson.push(json);
    if (w.id === fragmentId) continue;
    const list = wallJsonByRoom.get(w.roomId) ?? [];
    list.push(json);
    wallJsonByRoom.set(w.roomId, list);
  }

  const floors: SurfaceJson[] = [];
  const roomJson = ROOM_DEFS.map((r, index) => {
    const secs = sections.filter((s) => s.room === r.id).map(({ label, center, story }) => ({ label, center, story }));
    const width = r.x1 - r.x0;
    const depth = r.y1 - r.y0;
    const mid = spin((r.x0 + r.x1) / 2, (r.y0 + r.y1) / 2);
    const floor = surfaceJson({
      id: uid(n++),
      category: { floor: {} },
      confidence: "high",
      transform: [1, 0, 0, 0, 0, 0, 1, 0, 0, 1, 0, 0, mid.x, 0, mid.y, 1],
      dimensions: [width, depth, 0],
    });
    floors.push(floor);
    const openings = openingByRoom.get(r.id) ?? { door: [], window: [], opening: [] };
    return {
      identifier: uid(900 + index),
      story: 0,
      version: 2,
      walls: wallJsonByRoom.get(r.id) ?? [],
      doors: openings.door,
      windows: openings.window,
      openings: openings.opening,
      floors: [floor],
      objects: objectsByRoom.get(r.id) ?? [],
      sections: secs,
    };
  });

  const structure = {
    identifier: uid(1),
    version: 2,
    story: 0,
    rooms: roomJson,
    walls: allWallJson,
    doors: openingJson.door,
    windows: openingJson.window,
    openings: openingJson.opening,
    floors,
    objects: objectJson,
    sections: sections.map(({ label, center, story }) => ({ label, center, story })),
  };

  const truthRooms: TruthRoom[] = ROOM_DEFS.map((r) => ({
    id: r.id,
    category: r.category,
    x0: r.x0,
    y0: r.y0,
    x1: r.x1,
    y1: r.y1,
    width: Math.round((r.x1 - r.x0) * 1000) / 1000,
    depth: Math.round((r.y1 - r.y0) * 1000) / 1000,
    area: Math.round((r.x1 - r.x0) * (r.y1 - r.y0) * 1000) / 1000,
  }));
  const totalArea = truthRooms.reduce((s, r) => s + r.area, 0);

  return {
    structure,
    meta: sampleMeta,
    truth: {
      rooms: truthRooms,
      totalArea: Math.round(totalArea * 1000) / 1000,
      width: 13.8,
      depth: 10.5,
      fragmentId,
    },
  };
}
