import { axisDeviation, boundsOf, centroid, dist, leftNormal, norm, pointInPoly, rotateAround, shoelace, sub } from "./geometry.js";
import { parseRoomPlan, type ParsedScan, type ParsedSection, type ParsedSurface } from "./parse.js";
import { beleefAu, getPreset, type LabelPreset } from "./presets.js";
import type { Corner, Fixture, Flag, Floorplan, Opening, PlanMeta, Room, Wall } from "./types.js";
import { northClockwiseFromPageUp } from "./geometry.js";

const SNAP = (10 * Math.PI) / 180;
const FIXED = new Set(["toilet", "sink", "bathtub", "stove", "refrigerator", "washerDryer", "dishwasher", "oven", "stairs"]);

type Seg = {
  id: string;
  x1: number;
  y1: number;
  x2: number;
  y2: number;
  length: number;
  height: number;
  confidence: number;
  sources: { id: string; length: number }[];
};

type HLine = { id: string; y: number; y0: number };
type VLine = { id: string; x: number; x0: number };

let seq = 1;
function nid(prefix: string) {
  seq += 1;
  return `${prefix}-${seq.toString(36)}`;
}

function wallAngle(w: { x1: number; y1: number; x2: number; y2: number }) {
  return Math.atan2(w.y2 - w.y1, w.x2 - w.x1);
}

function dominantAlignment(walls: Seg[]): number {
  let best = 0;
  let bestScore = -Infinity;
  for (let step = 0; step < 360; step++) {
    const rad = (step * 0.25 * Math.PI) / 180;
    let score = 0;
    for (const w of walls) {
      const dev = axisDeviation(wallAngle(w) - rad);
      score += w.length * Math.max(0, 1 - dev / ((15 * Math.PI) / 180));
    }
    if (score > bestScore) {
      bestScore = score;
      best = rad;
    }
  }
  return best;
}

function snapToAxis(w: Seg): Seg {
  const mx = (w.x1 + w.x2) / 2;
  const my = (w.y1 + w.y2) / 2;
  const ang = wallAngle(w);
  let a = ang % Math.PI;
  if (a < 0) a += Math.PI;
  const toH = Math.min(a, Math.PI - a);
  const toV = Math.abs(a - Math.PI / 2);
  if (Math.min(toH, toV) > SNAP) return w;
  const horizontal = toH <= toV;
  const half = w.length / 2;
  if (horizontal) {
    const sign = Math.cos(ang) >= 0 ? 1 : -1;
    return { ...w, x1: mx - sign * half, y1: my, x2: mx + sign * half, y2: my };
  }
  const sign = Math.sin(ang) >= 0 ? 1 : -1;
  return { ...w, x1: mx, y1: my - sign * half, x2: mx, y2: my + sign * half };
}

function isHorizontal(w: Seg) {
  return Math.abs(w.y2 - w.y1) <= Math.abs(w.x2 - w.x1);
}

function overlapRatio(a0: number, a1: number, b0: number, b1: number) {
  const lo = Math.max(Math.min(a0, a1), Math.min(b0, b1));
  const hi = Math.min(Math.max(a0, a1), Math.max(b0, b1));
  const overlap = hi - lo;
  const minLen = Math.min(Math.abs(a1 - a0), Math.abs(b1 - b0));
  if (minLen < 1e-6) return 0;
  return overlap / minLen;
}

function mergeDuplicates(walls: Seg[]): Seg[] {
  const used = new Set<number>();
  const out: Seg[] = [];
  for (let i = 0; i < walls.length; i++) {
    if (used.has(i)) continue;
    const group = [walls[i]];
    used.add(i);
    const hi = isHorizontal(walls[i]);
    for (let j = i + 1; j < walls.length; j++) {
      if (used.has(j)) continue;
      const other = walls[j];
      if (isHorizontal(other) !== hi) continue;
      const lineA = hi ? (walls[i].y1 + walls[i].y2) / 2 : (walls[i].x1 + walls[i].x2) / 2;
      const lineB = hi ? (other.y1 + other.y2) / 2 : (other.x1 + other.x2) / 2;
      if (Math.abs(lineA - lineB) > 0.18) continue;
      const ratio = hi
        ? overlapRatio(walls[i].x1, walls[i].x2, other.x1, other.x2)
        : overlapRatio(walls[i].y1, walls[i].y2, other.y1, other.y2);
      const lenRatio = Math.abs(walls[i].length - other.length) / Math.max(walls[i].length, other.length);
      if (ratio < 0.68 || lenRatio > 0.22) continue;
      group.push(other);
      used.add(j);
    }
    if (group.length === 1) {
      out.push(group[0]);
      continue;
    }
    const weight = group.reduce((s, g) => s + g.length, 0);
    const avg = (pick: (g: Seg) => number) => group.reduce((s, g) => s + pick(g) * g.length, 0) / weight;
    const length = avg((g) => g.length);
    const horizontal = hi;
    if (horizontal) {
      const y = avg((g) => (g.y1 + g.y2) / 2);
      const mid = avg((g) => (g.x1 + g.x2) / 2);
      const dir = group[0].x2 >= group[0].x1 ? 1 : -1;
      out.push({
        ...group[0],
        y1: y,
        y2: y,
        x1: mid - (dir * length) / 2,
        x2: mid + (dir * length) / 2,
        length,
        height: avg((g) => g.height),
        confidence: Math.min(...group.map((g) => g.confidence)),
        sources: group.flatMap((g) => g.sources),
      });
    } else {
      const x = avg((g) => (g.x1 + g.x2) / 2);
      const mid = avg((g) => (g.y1 + g.y2) / 2);
      const dir = group[0].y2 >= group[0].y1 ? 1 : -1;
      out.push({
        ...group[0],
        x1: x,
        x2: x,
        y1: mid - (dir * length) / 2,
        y2: mid + (dir * length) / 2,
        length,
        height: avg((g) => g.height),
        confidence: Math.min(...group.map((g) => g.confidence)),
        sources: group.flatMap((g) => g.sources),
      });
    }
  }
  return out;
}

function cluster1D(values: { id: string; v: number; weight: number }[], threshold: number) {
  const sorted = [...values].sort((a, b) => a.v - b.v);
  const groups: { v: number; ids: string[]; weight: number }[] = [];
  for (const item of sorted) {
    const last = groups[groups.length - 1];
    if (!last || Math.abs(item.v - last.v) > threshold) {
      groups.push({ v: item.v, ids: [item.id], weight: item.weight });
    } else {
      const w = last.weight + item.weight;
      last.v = (last.v * last.weight + item.v * item.weight) / w;
      last.weight = w;
      last.ids.push(item.id);
    }
  }
  return groups;
}

function solveLines(hWalls: { left: number; right: number; target: number }[], vCount: number, x0: number[], wL = 48, wA = 1) {
  const x = x0.slice();
  for (let iter = 0; iter < 80; iter++) {
    for (let i = 0; i < vCount; i++) {
      let num = wA * x0[i];
      let den = wA;
      for (const w of hWalls) {
        if (w.right === i) {
          num += wL * (x[w.left] + w.target);
          den += wL;
        } else if (w.left === i) {
          num += wL * (x[w.right] - w.target);
          den += wL;
        }
      }
      x[i] = num / den;
    }
  }
  return x;
}

type Face = { cornerIds: string[]; area: number };

function extractFaces(corners: Corner[], walls: { a: string; b: string }[]): Face[] {
  const byId = new Map(corners.map((c) => [c.id, c]));
  const adj = new Map<string, { to: string; ang: number }[]>();
  for (const c of corners) adj.set(c.id, []);
  for (const w of walls) {
    const A = byId.get(w.a);
    const B = byId.get(w.b);
    if (!A || !B) continue;
    if (dist(A, B) < 0.05) continue;
    adj.get(w.a)!.push({ to: w.b, ang: Math.atan2(B.y - A.y, B.x - A.x) });
    adj.get(w.b)!.push({ to: w.a, ang: Math.atan2(A.y - B.y, A.x - B.x) });
  }
  for (const list of adj.values()) list.sort((p, q) => p.ang - q.ang);

  const nextOf = (from: string, to: string) => {
    const outs = adj.get(to) ?? [];
    if (outs.length < 2) return null;
    const idx = outs.findIndex((o) => o.to === from);
    if (idx < 0) return null;
    const prev = outs[(idx - 1 + outs.length) % outs.length];
    if (prev.to === from) return null;
    return { from: to, to: prev.to };
  };

  const used = new Set<string>();
  const faces: Face[] = [];
  for (const w of walls) {
    for (const [from, to] of [
      [w.a, w.b],
      [w.b, w.a],
    ] as const) {
      const startKey = `${from}>${to}`;
      if (used.has(startKey)) continue;
      const poly: string[] = [];
      let cf: string = from;
      let ct: string = to;
      let guard = 0;
      let closed = false;
      while (guard++ < 500) {
        const key = `${cf}>${ct}`;
        if (used.has(key)) break;
        used.add(key);
        poly.push(cf);
        const n = nextOf(cf, ct);
        if (!n) break;
        cf = n.from;
        ct = n.to;
        if (cf === from && ct === to) {
          closed = true;
          break;
        }
      }
      if (!closed || poly.length < 3) continue;
      const pts = poly.map((id) => byId.get(id)!).filter(Boolean);
      const area = shoelace(pts);
      if (area > 0.4) faces.push({ cornerIds: poly, area });
    }
  }
  return faces;
}

function relabel(plan: Floorplan, preset: LabelPreset) {
  const cornerBy = new Map(plan.corners.map((c) => [c.id, c]));
  const ptsOf = (room: Room) => room.cornerIds.map((id) => cornerBy.get(id)!).filter(Boolean);
  const bedrooms = plan.rooms.filter((r) => r.categories.includes("bedroom") && !r.labelLocked);
  const allBedrooms = plan.rooms.filter((r) => r.categories.includes("bedroom"));
  allBedrooms.sort((a, b) => b.area - a.area);
  const bedNumber = new Map(allBedrooms.map((r, i) => [r.id, i + 1]));

  const roomTouching = (opening: Opening, sign: 1 | -1) => {
    const wall = plan.walls.find((w) => w.id === opening.wallId);
    if (!wall) return undefined;
    const a = cornerBy.get(wall.a);
    const b = cornerBy.get(wall.b);
    if (!a || !b) return undefined;
    const L = dist(a, b) || 1;
    const d = { x: (b.x - a.x) / L, y: (b.y - a.y) / L };
    const n = leftNormal(d);
    const t = opening.offset + opening.width / 2;
    const p = { x: a.x + d.x * t + n.x * 0.28 * sign, y: a.y + d.y * t + n.y * 0.28 * sign };
    return plan.rooms.find((r) => pointInPoly(p, ptsOf(r)));
  };

  for (const room of plan.rooms) {
    if (room.labelLocked) continue;
    const labels: string[] = [];
    const cats = room.categories.filter((c) => c && c !== "unidentified");
    const has = (c: string) => room.categories.includes(c);
    let inferred = false;

    if (has("bedroom")) {
      const n = bedNumber.get(room.id) ?? 1;
      labels.push(preset.numberBedrooms && allBedrooms.length > 1 ? `${preset.names.bedroom} ${n}` : preset.names.bedroom);
    }
    if (has("livingRoom")) labels.push(preset.names.livingRoom);
    if (has("diningRoom")) labels.push(preset.names.diningRoom);
    if (has("kitchen")) labels.push(preset.names.kitchen);
    if (has("bathroom")) {
      let name = preset.names.bathroom;
      if (preset.heuristics.ensuite && plan.rooms.filter((r) => r.categories.includes("bathroom")).length > 1) {
        const doors = plan.openings.filter((o) => o.kind === "door" && (roomTouching(o, 1)?.id === room.id || roomTouching(o, -1)?.id === room.id));
        const neighbors = doors
          .map((o) => {
            const a = roomTouching(o, 1);
            const b = roomTouching(o, -1);
            return a?.id === room.id ? b : b?.id === room.id ? a : undefined;
          })
          .filter((r): r is Room => Boolean(r));
        const onlyBedrooms = neighbors.length > 0 && neighbors.every((r) => r.categories.includes("bedroom") || (r.categories.includes("unidentified") && r.area < 8));
        if (onlyBedrooms) {
          name = preset.names.ensuite;
          inferred = true;
        }
      }
      labels.push(name);
    }

    if (!cats.length) {
      inferred = true;
      const washer = plan.fixtures.some((f) => f.category === "washerDryer" && pointInPoly(f, ptsOf(room)));
      const aspect = Math.max(room.width, room.depth) / Math.max(0.2, Math.min(room.width, room.depth));
      const narrow = Math.min(room.width, room.depth);
      if (preset.heuristics.laundryFromWasher && washer) labels.push(preset.names.laundry);
      else if (preset.heuristics.hall && narrow <= 1.65 && aspect >= 2.6) labels.push(preset.names.hall);
      else if (preset.heuristics.walkInRobe && room.area < 8 && room.area > 1.2) {
        const touchesBed = plan.rooms.some((other) => other.categories.includes("bedroom") && sharesEdge(room, other));
        labels.push(touchesBed ? preset.names.robe : preset.names.unidentified);
      } else labels.push(preset.names.unidentified);
    }

    room.labels = labels.length ? labels : [preset.names.unidentified];
    room.inferred = inferred;
    void bedrooms;
  }

  function sharesEdge(a: Room, b: Room) {
    const as = new Set(a.cornerIds);
    let shared = 0;
    for (const id of b.cornerIds) if (as.has(id)) shared++;
    return shared >= 2;
  }
}

function summarise(plan: Floorplan) {
  const beds = plan.rooms.filter((r) => r.categories.includes("bedroom")).length;
  const baths = plan.rooms.filter((r) => r.categories.includes("bathroom")).length;
  const internalArea = plan.rooms.reduce((s, r) => s + r.area, 0);
  let maxErr = 0;
  let sumErr = 0;
  let n = 0;
  for (const wall of plan.walls) {
    for (const src of wall.sources) {
      if (src.length < 0.2) continue;
      const err = Math.abs(wall.length - src.length) / src.length;
      if (err > maxErr) maxErr = err;
      sumErr += err;
      n++;
    }
  }
  const meanErr = n ? sumErr / n : 0;
  const confidence =
    plan.walls.reduce((s, w) => s + w.confidence * w.length, 0) / Math.max(0.01, plan.walls.reduce((s, w) => s + w.length, 0));
  const openingMean = plan.openings.length ? plan.openings.reduce((s, o) => s + o.confidence, 0) / plan.openings.length : confidence;
  const blended = 0.82 * confidence + 0.18 * openingMean;
  plan.summary = {
    beds,
    baths,
    internalArea,
    confidence: blended,
    maxWallLengthError: maxErr,
    meanWallLengthError: meanErr,
    dimensionCheck: maxErr <= 0.02 ? "pass" : "review",
  };
}

export function recomputeGeometry(plan: Floorplan) {
  const cornerBy = new Map(plan.corners.map((c) => [c.id, c]));
  for (const wall of plan.walls) {
    const a = cornerBy.get(wall.a);
    const b = cornerBy.get(wall.b);
    if (!a || !b) continue;
    wall.length = dist(a, b);
  }
  for (const room of plan.rooms) {
    const pts = room.cornerIds.map((id) => cornerBy.get(id)!).filter(Boolean);
    const area = Math.abs(shoelace(pts));
    const b = boundsOf(pts);
    room.area = area;
    room.width = b.maxX - b.minX;
    room.depth = b.maxY - b.minY;
  }
  const all = plan.corners.map((c) => ({ x: c.x, y: c.y }));
  plan.bounds = boundsOf(all);
  for (const opening of plan.openings) {
    const wall = plan.walls.find((w) => w.id === opening.wallId);
    if (!wall) continue;
    const max = Math.max(0.05, wall.length - opening.width - 0.05);
    if (opening.offset > max) opening.offset = max;
    if (opening.offset < 0.02) opening.offset = Math.min(0.02, max);
  }
  summarise(plan);
  plan.flags = collectFlags(plan);
}

function collectFlags(plan: Floorplan): Flag[] {
  const flags: Flag[] = [];
  for (const wall of plan.walls) {
    if (wall.confidence < 0.85) {
      flags.push({
        id: `flag-${wall.id}`,
        kind: "wall",
        targetId: wall.id,
        message: "Wall scan confidence is only medium. Nudge it if the line looks a few centimetres off.",
      });
    }
  }
  for (const opening of plan.openings) {
    if (opening.confidence < 0.85) {
      flags.push({
        id: `flag-${opening.id}`,
        kind: "opening",
        targetId: opening.id,
        message:
          opening.kind === "window"
            ? "Window was a low-confidence detect. Flip or slide it if it sits on the wrong part of the wall."
            : "Opening was a low-confidence detect.",
      });
    }
  }
  for (const fixture of plan.fixtures) {
    if (fixture.stray || fixture.confidence < 0.85) {
      flags.push({
        id: `flag-${fixture.id}`,
        kind: "fixture",
        targetId: fixture.id,
        message: "Stray object from the scan. Remove it if it isn't part of the home.",
      });
    }
  }
  return flags;
}

export function applyPreset(plan: Floorplan, presetId: string) {
  plan.presetId = getPreset(presetId).id;
  relabel(plan, getPreset(presetId));
  recomputeGeometry(plan);
}

export function processScan(input: unknown, meta?: Partial<PlanMeta>, presetId = beleefAu.id): Floorplan {
  seq = 1;
  const scan = parseRoomPlan(input, meta);
  return processParsed(scan, presetId);
}

export function processParsed(scan: ParsedScan, presetId = beleefAu.id): Floorplan {
  seq = 1;
  const notes: string[] = [];
  const dropped: string[] = [];

  let walls: Seg[] = scan.walls.map((w) => ({
    id: w.id,
    x1: w.x1,
    y1: w.y1,
    x2: w.x2,
    y2: w.y2,
    length: w.length,
    height: w.dimensions.y || 2.7,
    confidence: w.confidenceScore,
    sources: [{ id: w.id, length: w.dimensions.x || w.length }],
  }));

  const kept: Seg[] = [];
  for (const w of walls) {
    if (w.length < 0.4 && w.confidence < 0.5) {
      dropped.push(w.id);
      notes.push(`Dropped a ${w.length.toFixed(2)} m low-confidence fragment.`);
    } else kept.push(w);
  }
  walls = kept;

  const centroidPt = {
    x: walls.reduce((s, w) => s + (w.x1 + w.x2) / 2, 0) / Math.max(1, walls.length),
    y: walls.reduce((s, w) => s + (w.y1 + w.y2) / 2, 0) / Math.max(1, walls.length),
  };
  const alignment = dominantAlignment(walls);
  const rot = -alignment;
  const spin = <T extends { x: number; y: number }>(p: T) => rotateAround(p, centroidPt, rot);
  for (const w of walls) {
    const a = spin({ x: w.x1, y: w.y1 });
    const b = spin({ x: w.x2, y: w.y2 });
    w.x1 = a.x;
    w.y1 = a.y;
    w.x2 = b.x;
    w.y2 = b.y;
  }
  const spunSections: ParsedSection[] = scan.sections.map((s) => {
    const p = spin({ x: s.x, y: s.y });
    return { ...s, x: p.x, y: p.y };
  });
  const spunOpenings = [...scan.doors, ...scan.windows, ...scan.openings].map((s) => {
    const p = spin({ x: s.position.x, y: s.position.z });
    return { ...s, px: p.x, py: p.y };
  });
  const spunObjects = scan.objects.map((o) => {
    const p = spin({ x: o.x, y: o.y });
    return { ...o, x: p.x, y: p.y, rotation: o.rotation + rot };
  });

  walls = walls.map(snapToAxis);
  walls = mergeDuplicates(walls);

  const hWalls = walls.filter(isHorizontal);
  const vWalls = walls.filter((w) => !isHorizontal(w));

  const hGroups = cluster1D(
    hWalls.map((w) => ({ id: w.id, v: (w.y1 + w.y2) / 2, weight: w.length })),
    0.12,
  );
  const vGroups = cluster1D(
    vWalls.map((w) => ({ id: w.id, v: (w.x1 + w.x2) / 2, weight: w.length })),
    0.12,
  );
  const hLines: HLine[] = hGroups.map((g, i) => ({ id: `h${i}`, y: g.v, y0: g.v }));
  const vLines: VLine[] = vGroups.map((g, i) => ({ id: `v${i}`, x: g.v, x0: g.v }));
  const hOfWall = new Map<string, number>();
  const vOfWall = new Map<string, number>();
  hGroups.forEach((g, i) => g.ids.forEach((id) => hOfWall.set(id, i)));
  vGroups.forEach((g, i) => g.ids.forEach((id) => vOfWall.set(id, i)));

  const nearestV = (x: number) => {
    let best = 0;
    let bestD = Infinity;
    vLines.forEach((line, i) => {
      const d = Math.abs(line.x - x);
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    });
    if (bestD > 0.4 || !vLines.length) {
      vLines.push({ id: `v${vLines.length}`, x, x0: x });
      return vLines.length - 1;
    }
    return best;
  };
  const nearestH = (y: number) => {
    let best = 0;
    let bestD = Infinity;
    hLines.forEach((line, i) => {
      const d = Math.abs(line.y - y);
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    });
    if (bestD > 0.4 || !hLines.length) {
      hLines.push({ id: `h${hLines.length}`, y, y0: y });
      return hLines.length - 1;
    }
    return best;
  };

  type Link = { left: number; right: number; target: number; wall: Seg; horizontal: boolean; line: number };
  const links: Link[] = [];
  for (const w of walls) {
    if (isHorizontal(w)) {
      const yLine = hOfWall.get(w.id) ?? nearestH((w.y1 + w.y2) / 2);
      let left = nearestV(Math.min(w.x1, w.x2));
      let right = nearestV(Math.max(w.x1, w.x2));
      if (left === right) continue;
      if (vLines[left].x > vLines[right].x) [left, right] = [right, left];
      links.push({ left, right, target: w.length, wall: w, horizontal: true, line: yLine });
    } else {
      const xLine = vOfWall.get(w.id) ?? nearestV((w.x1 + w.x2) / 2);
      let left = nearestH(Math.min(w.y1, w.y2));
      let right = nearestH(Math.max(w.y1, w.y2));
      if (left === right) continue;
      if (hLines[left].y > hLines[right].y) [left, right] = [right, left];
      links.push({ left, right, target: w.length, wall: w, horizontal: false, line: xLine });
    }
  }

  const xs = solveLines(
    links.filter((l) => l.horizontal).map((l) => ({ left: l.left, right: l.right, target: l.target })),
    vLines.length,
    vLines.map((l) => l.x),
  );
  const ys = solveLines(
    links.filter((l) => !l.horizontal).map((l) => ({ left: l.left, right: l.right, target: l.target })),
    hLines.length,
    hLines.map((l) => l.y),
  );
  xs.forEach((x, i) => {
    if (vLines[i]) vLines[i].x = x;
  });
  ys.forEach((y, i) => {
    if (hLines[i]) hLines[i].y = y;
  });

  const cornerKey = new Map<string, Corner>();
  const cornerAt = (vi: number, hi: number) => {
    const key = `${vi}:${hi}`;
    let c = cornerKey.get(key);
    if (!c) {
      c = {
        id: nid("c"),
        x: vLines[vi].x,
        y: hLines[hi].y,
        baseX: vLines[vi].x,
        baseY: hLines[hi].y,
      };
      cornerKey.set(key, c);
    }
    return c;
  };

  const outWalls: Wall[] = [];
  for (const link of links) {
    const a = link.horizontal ? cornerAt(link.left, link.line) : cornerAt(link.line, link.left);
    const b = link.horizontal ? cornerAt(link.right, link.line) : cornerAt(link.line, link.right);
    const length = dist(a, b);
    if (length < 0.08) continue;
    outWalls.push({
      id: nid("w"),
      a: a.id,
      b: b.id,
      thickness: 0.11,
      exterior: false,
      height: link.wall.height,
      confidence: link.wall.confidence,
      flags: [],
      sources: link.wall.sources,
      length,
      nudgedM: 0,
    });
  }

  const corners = [...cornerKey.values()];
  const faces = extractFaces(
    corners,
    outWalls.map((w) => ({ a: w.a, b: w.b })),
  );

  const cornerBy = new Map(corners.map((c) => [c.id, c]));
  const rooms: Room[] = faces.map((face) => {
    const pts = face.cornerIds.map((id) => cornerBy.get(id)!);
    const b = boundsOf(pts);
    const inside = spunSections.filter((s) => pointInPoly({ x: s.x, y: s.y }, pts));
    const categories = [...new Set(inside.map((s) => s.label))];
    return {
      id: nid("r"),
      cornerIds: face.cornerIds,
      categories,
      labels: [],
      labelLocked: false,
      inferred: false,
      area: Math.abs(face.area),
      width: b.maxX - b.minX,
      depth: b.maxY - b.minY,
      confidence: 0.98,
      flags: [],
    };
  });

  const sourceToWall = new Map<string, Wall>();
  for (const w of outWalls) for (const src of w.sources) sourceToWall.set(src.id, w);

  const openings: Opening[] = [];
  for (const src of spunOpenings) {
    let wall = src.parentId ? sourceToWall.get(src.parentId) : undefined;
    const target = { x: src.px, y: src.py };
    if (!wall) {
      let best: Wall | undefined;
      let bestD = 0.6;
      for (const candidate of outWalls) {
        const a = cornerBy.get(candidate.a)!;
        const b = cornerBy.get(candidate.b)!;
        const ab = sub(b, a);
        const L = candidate.length || 1;
        const t = Math.max(0, Math.min(1, ((target.x - a.x) * ab.x + (target.y - a.y) * ab.y) / (L * L)));
        const px = a.x + ab.x * t;
        const py = a.y + ab.y * t;
        const d = Math.hypot(target.x - px, target.y - py);
        if (d < bestD) {
          bestD = d;
          best = candidate;
        }
      }
      wall = best;
    }
    if (!wall) continue;
    const a = cornerBy.get(wall.a)!;
    const b = cornerBy.get(wall.b)!;
    const ab = sub(b, a);
    const L = wall.length || 1;
    const rawT = ((target.x - a.x) * ab.x + (target.y - a.y) * ab.y) / L;
    const width = src.dimensions.x || 0.8;
    const offset = Math.max(0.05, Math.min(Math.max(0.05, L - width - 0.05), rawT - width / 2));
    const kind = src.kind === "door" || src.kind === "window" || src.kind === "opening" ? src.kind : "opening";
    openings.push({
      id: nid("o"),
      wallId: wall.id,
      kind,
      offset,
      width,
      height: src.dimensions.y || (kind === "window" ? 1.2 : 2.04),
      sill: kind === "window" ? Math.max(0, src.position.y - (src.dimensions.y || 1.2) / 2) : 0,
      side: 1,
      hinge: 0,
      confidence: src.confidenceScore,
      flags: [],
      sourceId: src.id,
    });
  }

  const fixtures: Fixture[] = spunObjects.map((o) => ({
    id: nid("f"),
    category: o.category,
    x: o.x,
    y: o.y,
    width: o.dimensions.x || 0.5,
    depth: o.dimensions.z || 0.5,
    rotation: o.rotation,
    height: o.dimensions.y || 0.8,
    confidence: o.confidenceScore,
    stray: o.confidenceScore < 0.5,
    fixed: FIXED.has(o.category),
    flags: [],
    sourceId: o.id,
  }));

  const plan: Floorplan = {
    id: nid("plan"),
    corners,
    walls: outWalls,
    openings,
    rooms,
    fixtures,
    northClockwiseDeg: 0,
    bounds: boundsOf(corners),
    presetId,
    summary: {
      beds: 0,
      baths: 0,
      internalArea: 0,
      confidence: 0,
      maxWallLengthError: 0,
      meanWallLengthError: 0,
      dimensionCheck: "pass",
    },
    flags: [],
    meta: {
      ...scan.meta,
      disclaimer: scan.meta.disclaimer ?? "Indicative only. Dimensions to scanned wall surfaces. Not for construction.",
    },
    processing: {
      droppedWallIds: dropped,
      alignmentCcwDeg: (rot * 180) / Math.PI,
      notes,
    },
  };

  // Exterior walls and door swing, now that rooms exist.
  for (const wall of plan.walls) {
    const a = cornerBy.get(wall.a)!;
    const b = cornerBy.get(wall.b)!;
    const d = norm(sub(b, a));
    const n = leftNormal(d);
    const mid = { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 };
    const sideRoom = (sign: number) =>
      rooms.find((r) => pointInPoly({ x: mid.x + n.x * 0.25 * sign, y: mid.y + n.y * 0.25 * sign }, r.cornerIds.map((id) => cornerBy.get(id)!)));
    const plus = sideRoom(1);
    const minus = sideRoom(-1);
    wall.exterior = Boolean(plus) !== Boolean(minus) || (!plus && !minus);
    wall.thickness = wall.exterior ? 0.2 : 0.11;
  }
  for (const opening of openings) {
    if (opening.kind !== "door") continue;
    const wall = plan.walls.find((w) => w.id === opening.wallId);
    if (!wall) continue;
    const a = cornerBy.get(wall.a)!;
    const b = cornerBy.get(wall.b)!;
    const d = norm(sub(b, a));
    const n = leftNormal(d);
    const t = opening.offset + opening.width / 2;
    const p = { x: a.x + d.x * t, y: a.y + d.y * t };
    const at = (sign: 1 | -1) =>
      rooms.find((r) => pointInPoly({ x: p.x + n.x * 0.3 * sign, y: p.y + n.y * 0.3 * sign }, r.cornerIds.map((id) => cornerBy.get(id)!)));
    const plus = at(1);
    const minus = at(-1);
    if (plus && !minus) opening.side = 1;
    else if (minus && !plus) opening.side = -1;
    else if (plus && minus) {
      const plusBed = plus.categories.includes("bedroom");
      const minusBed = minus.categories.includes("bedroom");
      if (plusBed && !minusBed) opening.side = 1;
      else if (minusBed && !plusBed) opening.side = -1;
      else opening.side = plus.area <= minus.area ? 1 : -1;
    }
  }

  const alignmentDeg = (alignment * 180) / Math.PI;
  if (scan.meta.trueNorthClockwiseFromPlanUpDeg != null) {
    plan.northClockwiseDeg = scan.meta.trueNorthClockwiseFromPlanUpDeg;
  } else if (scan.meta.cameraFacingHeadingDeg != null) {
    plan.northClockwiseDeg = northClockwiseFromPageUp(scan.meta.cameraFacingHeadingDeg, alignmentDeg);
    notes.push("North arrow from the compass heading at the start of the scan.");
  }

  applyPreset(plan, presetId);
  for (const room of plan.rooms) {
    const pts = room.cornerIds.map((id) => cornerBy.get(id)!);
    const related = plan.walls.filter((w) => {
      const a = cornerBy.get(w.a)!;
      const b = cornerBy.get(w.b)!;
      const mid = { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 };
      return pointInPoly(mid, pts) || room.cornerIds.includes(w.a) || room.cornerIds.includes(w.b);
    });
    if (related.length) {
      room.confidence = related.reduce((s, w) => s + w.confidence, 0) / related.length;
    }
  }
  // Centre used only to keep the import live for tree-shaking-sensitive bundlers.
  void centroid;
  return plan;
}

export function roomPoints(plan: Floorplan, room: Room) {
  const by = new Map(plan.corners.map((c) => [c.id, c]));
  return room.cornerIds.map((id) => by.get(id)!).filter(Boolean);
}
