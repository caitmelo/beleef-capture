import type { Bounds, Pt } from "./types.js";

export function add(a: Pt, b: Pt): Pt {
  return { x: a.x + b.x, y: a.y + b.y };
}
export function sub(a: Pt, b: Pt): Pt {
  return { x: a.x - b.x, y: a.y - b.y };
}
export function mul(a: Pt, s: number): Pt {
  return { x: a.x * s, y: a.y * s };
}
export function dot(a: Pt, b: Pt): number {
  return a.x * b.x + a.y * b.y;
}
export function cross(a: Pt, b: Pt): number {
  return a.x * b.y - a.y * b.x;
}
export function len(a: Pt): number {
  return Math.hypot(a.x, a.y);
}
export function norm(a: Pt): Pt {
  const l = len(a) || 1;
  return { x: a.x / l, y: a.y / l };
}
export function leftNormal(dir: Pt): Pt {
  const d = norm(dir);
  return { x: -d.y, y: d.x };
}
export function dist(a: Pt, b: Pt): number {
  return Math.hypot(a.x - b.x, a.y - b.y);
}
export function clamp(n: number, a: number, b: number): number {
  return Math.max(a, Math.min(b, n));
}
export function lerp(a: number, b: number, t: number): number {
  return a + (b - a) * t;
}

export function shoelace(pts: Pt[]): number {
  let a = 0;
  for (let i = 0; i < pts.length; i++) {
    const j = (i + 1) % pts.length;
    a += pts[i].x * pts[j].y - pts[j].x * pts[i].y;
  }
  return a / 2;
}

export function pointInPoly(p: Pt, pts: Pt[]): boolean {
  let inside = false;
  for (let i = 0, j = pts.length - 1; i < pts.length; j = i++) {
    const yi = pts[i].y;
    const yj = pts[j].y;
    const intersect =
      yi > p.y !== yj > p.y &&
      p.x < ((pts[j].x - pts[i].x) * (p.y - yi)) / (yj - yi + 0.0) + pts[i].x;
    if (intersect) inside = !inside;
  }
  return inside;
}

export function centroid(pts: Pt[]): Pt {
  const a = shoelace(pts);
  if (Math.abs(a) < 1e-8) {
    const s = pts.reduce((acc, p) => add(acc, p), { x: 0, y: 0 });
    return mul(s, 1 / Math.max(1, pts.length));
  }
  let cx = 0;
  let cy = 0;
  for (let i = 0; i < pts.length; i++) {
    const j = (i + 1) % pts.length;
    const c = pts[i].x * pts[j].y - pts[j].x * pts[i].y;
    cx += (pts[i].x + pts[j].x) * c;
    cy += (pts[i].y + pts[j].y) * c;
  }
  return { x: cx / (6 * a), y: cy / (6 * a) };
}

export function boundsOf(pts: Pt[]): Bounds {
  let minX = Infinity;
  let minY = Infinity;
  let maxX = -Infinity;
  let maxY = -Infinity;
  for (const p of pts) {
    if (p.x < minX) minX = p.x;
    if (p.y < minY) minY = p.y;
    if (p.x > maxX) maxX = p.x;
    if (p.y > maxY) maxY = p.y;
  }
  if (!pts.length) return { minX: 0, minY: 0, maxX: 0, maxY: 0 };
  return { minX, minY, maxX, maxY };
}

export function rotateAround(p: Pt, c: Pt, rad: number): Pt {
  const dx = p.x - c.x;
  const dy = p.y - c.y;
  const co = Math.cos(rad);
  const si = Math.sin(rad);
  return { x: c.x + co * dx - si * dy, y: c.y + si * dx + co * dy };
}

export function pointAlong(a: Pt, b: Pt, distance: number): Pt {
  const d = norm(sub(b, a));
  return add(a, mul(d, distance));
}

export function projectOntoSegment(p: Pt, a: Pt, b: Pt): { t: number; point: Pt; distance: number } {
  const ab = sub(b, a);
  const L = len(ab) || 1;
  const t = clamp(dot(sub(p, a), ab) / (L * L), 0, 1);
  const point = add(a, mul(ab, t));
  return { t: t * L, point, distance: dist(p, point) };
}

/** Shortest absolute difference between two undirected angles, in radians. */
export function axisDeviation(angle: number): number {
  let a = angle % Math.PI;
  if (a < 0) a += Math.PI;
  const toH = Math.min(a, Math.PI - a);
  const toV = Math.abs(a - Math.PI / 2);
  return Math.min(toH, toV);
}

export function wrap180(deg: number): number {
  let d = ((deg + 180) % 360 + 360) % 360 - 180;
  if (d === -180) d = 180;
  return d;
}

export function convexHull(points: Pt[]): Pt[] {
  const pts = [...points]
    .filter((p) => Number.isFinite(p.x) && Number.isFinite(p.y))
    .sort((a, b) => (a.x === b.x ? a.y - b.y : a.x - b.x));
  if (pts.length <= 2) return pts;
  const crossz = (o: Pt, a: Pt, b: Pt) => (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);
  const lower: Pt[] = [];
  for (const p of pts) {
    while (lower.length >= 2 && crossz(lower[lower.length - 2], lower[lower.length - 1], p) <= 0) lower.pop();
    lower.push(p);
  }
  const upper: Pt[] = [];
  for (let i = pts.length - 1; i >= 0; i--) {
    const p = pts[i];
    while (upper.length >= 2 && crossz(upper[upper.length - 2], upper[upper.length - 1], p) <= 0) upper.pop();
    upper.push(p);
  }
  lower.pop();
  upper.pop();
  return lower.concat(upper);
}

export type MinRect = { cx: number; cy: number; w: number; h: number; angle: number; area: number };

export function minAreaRect(points: Pt[]): MinRect {
  const hull = convexHull(points);
  if (hull.length === 0) return { cx: 0, cy: 0, w: 0, h: 0, angle: 0, area: 0 };
  if (hull.length < 3) {
    const b = boundsOf(hull);
    return {
      cx: (b.minX + b.maxX) / 2,
      cy: (b.minY + b.maxY) / 2,
      w: b.maxX - b.minX,
      h: b.maxY - b.minY,
      angle: 0,
      area: (b.maxX - b.minX) * (b.maxY - b.minY),
    };
  }
  let best: MinRect = { cx: 0, cy: 0, w: 0, h: 0, angle: 0, area: Infinity };
  for (let i = 0; i < hull.length; i++) {
    const j = (i + 1) % hull.length;
    const angle = Math.atan2(hull[j].y - hull[i].y, hull[j].x - hull[i].x);
    const c = Math.cos(-angle);
    const s = Math.sin(-angle);
    let minX = Infinity;
    let minY = Infinity;
    let maxX = -Infinity;
    let maxY = -Infinity;
    for (const p of hull) {
      const x = p.x * c - p.y * s;
      const y = p.x * s + p.y * c;
      if (x < minX) minX = x;
      if (y < minY) minY = y;
      if (x > maxX) maxX = x;
      if (y > maxY) maxY = y;
    }
    const w = maxX - minX;
    const h = maxY - minY;
    const area = w * h;
    if (area < best.area) {
      const rcx = (minX + maxX) / 2;
      const rcy = (minY + maxY) / 2;
      const c2 = Math.cos(angle);
      const s2 = Math.sin(angle);
      best = { area, angle, w, h, cx: rcx * c2 - rcy * s2, cy: rcx * s2 + rcy * c2 };
    }
  }
  return best;
}

export function rectPolygon(rect: MinRect): Pt[] {
  const hw = rect.w / 2;
  const hh = rect.h / 2;
  const local = [
    { x: -hw, y: -hh },
    { x: hw, y: -hh },
    { x: hw, y: hh },
    { x: -hw, y: hh },
  ];
  const c = Math.cos(rect.angle);
  const s = Math.sin(rect.angle);
  return local.map((p) => ({
    x: rect.cx + p.x * c - p.y * s,
    y: rect.cy + p.x * s + p.y * c,
  }));
}

function pointInTri(p: Pt, a: Pt, b: Pt, c: Pt): boolean {
  const c1 = cross(sub(b, a), sub(p, a));
  const c2 = cross(sub(c, b), sub(p, b));
  const c3 = cross(sub(a, c), sub(p, c));
  const hasNeg = c1 < 0 || c2 < 0 || c3 < 0;
  const hasPos = c1 > 0 || c2 > 0 || c3 > 0;
  return !(hasNeg && hasPos);
}

/** Ear clipping. Returns triples of vertex indices. */
export function triangulate(pts: Pt[]): number[] {
  if (pts.length < 3) return [];
  if (pts.length === 3) return [0, 1, 2];
  const indices: number[] = [];
  const V = pts.map((_, i) => i);
  const ccw = shoelace(pts) > 0;
  const isEar = (ip: number, i: number, inn: number) => {
    const a = pts[V[ip]];
    const b = pts[V[i]];
    const c = pts[V[inn]];
    const cr = cross(sub(b, a), sub(c, a));
    if (ccw ? cr <= 1e-10 : cr >= -1e-10) return false;
    for (let k = 0; k < V.length; k++) {
      if (k === ip || k === i || k === inn) continue;
      if (pointInTri(pts[V[k]], a, b, c)) return false;
    }
    return true;
  };
  let guard = 0;
  while (V.length > 3 && guard++ < pts.length * pts.length) {
    let cut = false;
    for (let i = 0; i < V.length; i++) {
      const ip = (i - 1 + V.length) % V.length;
      const inn = (i + 1) % V.length;
      if (!isEar(ip, i, inn)) continue;
      indices.push(V[ip], V[i], V[inn]);
      V.splice(i, 1);
      cut = true;
      break;
    }
    if (!cut) break;
  }
  if (V.length === 3) indices.push(V[0], V[1], V[2]);
  return indices;
}

/**
 * Compass arrow, degrees clockwise from page-up to true north.
 * `imageUpBearingDeg` is the compass bearing of the top of the photo.
 * `unrotationCcwDeg` is how far the photo was spun counter-clockwise on the page
 * to square the lot. Bearing is clockwise, so that spin reduces the bearing of page-up.
 */
export function northClockwiseFromPageUp(imageUpBearingDeg: number, unrotationCcwDeg: number): number {
  const pageUpBearing = imageUpBearingDeg - unrotationCcwDeg;
  return wrap180(-pageUpBearing);
}
