import { leftNormal, norm, pointAlong, sub } from "./geometry.js";
import { isabellaFractions } from "./isabella-spec.js";
import { roomPoints } from "./process.js";
import type { Floorplan, Opening, Pt, Room, Wall } from "./types.js";

export type ListingStyle = "ausrealty" | "stone2d" | "stone3d";

const TEAL = "#00b9bc";
const INK = "#3a4352";
const OUTDOOR = "#d3d3d3";
const GRASS = "#39b054";
const TREE = "#24823e";
const CREAM = "#f3e2c4";
const TILE = "#a8d2d6";
const DECK = "#c8c8c8";

const STONE_NOTE =
  "PLEASE NOTE: These Floorplan + Site Plans have been generated for marketing purposes and are to be used as a guide only. While all care is taken, no guarantee can be given in respect of accuracy; sizes and dimensions are approximate, actual may vary.";
const STONE3D_LINES = [
  "The floor plan is not to scale; measurements are indicative and in metres. All features included in this 3D plan are for inspiration purposes only.",
  "This is not an exact replica of the property or the position of exterior elements. Plans should not be relied on. Interested parties should make and rely on their own enquiries.",
];
const AUS_NOTE =
  "Scale in metres. Indicative only. Dimensions are approximate. All information contained herein is gathered from sources we believe to be reliable. However we cannot guarantee its accuracy and interested persons should rely on their own enquiries.";

type Box = { x: number; y: number; w: number; h: number };

function esc(value: string) {
  return value.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

function fmt(n: number) {
  return (Math.round(n * 10) / 10).toFixed(1);
}

function outdoor(room: Room) {
  return room.categories.some((c) => ["balcony", "patio", "deck", "porch", "outdoor", "alfresco"].includes(c));
}

function cornerMap(plan: Floorplan) {
  return new Map(plan.corners.map((c) => [c.id, { x: c.x, y: c.y }]));
}

function poly(pts: Pt[]) {
  return pts.map((p) => `${p.x.toFixed(2)},${p.y.toFixed(2)}`).join(" ");
}

/** Marketing sheet in the Ausrealty or Stone style. Units are millimetres on an A3 landscape page. */
/** Plain isometric of the closed rooms, used as the scan model view. */
export function renderScanModel(plan: Floorplan): string {
  const sheet = renderListingSheet(plan, "stone3d");
  return sheet.replace(/<text[\s\S]*?<\/text>/g, "").replace(/STONE/g, "");
}

export function renderListingSheet(plan: Floorplan, style: ListingStyle, extras?: { stone3dPng?: Buffer }): string {
  const W = 420;
  const H = 297;
  const parts: string[] = [`<rect width="${W}" height="${H}" fill="#fff"/>`];
  if (style === "stone3d") parts.push(stone3d(plan, W, H, extras?.stone3dPng));
  else if (style === "stone2d") parts.push(stone2d(plan, W, H));
  else parts.push(ausrealty(plan, W, H));
  return `<?xml version="1.0" encoding="UTF-8"?>
<!-- beleef-sheet dot2d-v10 -->
<svg xmlns="http://www.w3.org/2000/svg" width="${W}mm" height="${H}mm" viewBox="0 0 ${W} ${H}" font-family="Helvetica, Arial, sans-serif">
${parts.join("\n")}
</svg>`;
}

type Rect = { x: number; y: number; w: number; h: number };
type Fit = { x: number; y: number; w: number; d: number; kind: string };

function streetName(plan: Floorplan) {
  const raw = (plan.meta.addressLine1 || "").trim();
  if (/\b(road|street|avenue|drive|lane|crescent|way|rd|st|ave)\b/i.test(raw)) {
    return raw.replace(/^\d+[a-z]?\s+/i, "");
  }
  return "Sample Road";
}

function wrapLines(text: string, maxChars: number) {
  const words = text.split(/\s+/).filter(Boolean);
  const lines: string[] = [];
  let line = "";
  for (const word of words) {
    const next = line ? `${line} ${word}` : word;
    if (line && next.length > maxChars) {
      lines.push(line);
      line = word;
    } else {
      line = next;
    }
  }
  if (line) lines.push(line);
  return lines;
}

function paragraph(x: number, y: number, text: string, font: number, color: string, maxChars: number, gap = 1.15, anchor: "start" | "middle" = "start", kind = "note") {
  return wrapLines(text, maxChars)
    .map(
      (line, index) =>
        `<text data-kind="${kind}" x="${x}" y="${(y + index * font * gap).toFixed(2)}" text-anchor="${anchor}" font-size="${font}" fill="${color}">${esc(line)}</text>`,
    )
    .join("\n");
}

function pointInPoly(p: Pt, ring: Pt[]) {
  let inside = false;
  for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    const a = ring[i];
    const b = ring[j];
    const hit = a.y > p.y !== b.y > p.y && p.x < ((b.x - a.x) * (p.y - a.y)) / (b.y - a.y || 1e-9) + a.x;
    if (hit) inside = !inside;
  }
  return inside;
}

function rectsOverlap(a: Rect, b: Rect) {
  return a.x < b.x + b.w && a.x + a.w > b.x && a.y < b.y + b.h && a.y + a.h > b.y;
}

/** Inter Bold advances (em), measured from the font the sheets rasterise with. */
const GLYPH: Record<string, number> = {
  A: 0.74, B: 0.64, C: 0.7, D: 0.68, E: 0.56, F: 0.56, G: 0.72, H: 0.7, I: 0.22, J: 0.54, K: 0.7, L: 0.54, M: 0.88,
  N: 0.7, O: 0.74, P: 0.62, Q: 0.74, R: 0.64, S: 0.62, T: 0.64, U: 0.68, V: 0.74, W: 1.02, X: 0.72, Y: 0.72, Z: 0.62,
  a: 0.54, b: 0.6, c: 0.56, d: 0.58, e: 0.58, f: 0.4, g: 0.58, h: 0.58, i: 0.22, j: 0.22, k: 0.58, l: 0.22, m: 0.86,
  n: 0.58, o: 0.58, p: 0.6, q: 0.58, r: 0.4, s: 0.54, t: 0.36, u: 0.58, v: 0.6, w: 0.84, x: 0.56, y: 0.6, z: 0.52,
  "0": 0.64, "1": 0.38, "2": 0.58, "3": 0.62, "4": 0.64, "5": 0.58, "6": 0.62, "7": 0.56, "8": 0.62, "9": 0.62,
  ".": 0.26, " ": 0.33,
};

function textWidth(text: string, font: number) {
  let em = 0;
  for (const ch of text) em += GLYPH[ch] ?? 0.64;
  return em * font;
}

function pageRect(rect: Rect, margin: number, page: Box) {
  return (
    rect.x >= page.x + margin &&
    rect.y >= page.y + margin &&
    rect.x + rect.w <= page.x + page.w - margin &&
    rect.y + rect.h <= page.y + page.h - margin
  );
}

function addressBlock(plan: Floorplan, x: number, y: number) {
  const street = plan.meta.addressLine1 || "Address";
  const suburb = plan.meta.addressLine2 || "";
  return `<text x="${x}" y="${y}" font-size="7.2" font-weight="600" fill="${INK}">${esc(street)}</text>
<text x="${x}" y="${y + 8}" font-size="7.2" font-weight="700" fill="${TEAL}">${esc(suburb)}</text>`;
}

function stoneLogo(x: number, y: number) {
  return `<g fill="none" stroke="${INK}" stroke-width="0.7">
    <rect x="${x}" y="${y}" width="36" height="16" rx="1.2"/>
    <path d="M ${x + 8} ${y + 16} L ${x + 5} ${y + 20} L ${x + 14} ${y + 16}"/>
  </g>
  <text x="${x + 18}" y="${y + 11.2}" text-anchor="middle" font-size="6.4" font-weight="650" letter-spacing="0.8" fill="${INK}">STONE</text>`;
}

function tealNorth(x: number, y: number) {
  return `<g data-kind="north" data-box="${(x - 5).toFixed(2)},${(y - 9).toFixed(2)},10,20" fill="${TEAL}" stroke="${TEAL}">
    <polygon points="${x},${y - 8} ${x + 3.2},${y + 4} ${x},${y + 1.2} ${x - 3.2},${y + 4}"/>
    <text x="${x}" y="${y + 9}" text-anchor="middle" font-size="4.2" font-weight="700" stroke="none">N</text>
  </g>`;
}

function compassNorth(x: number, y: number, scale = 1) {
  const s = scale;
  const tip = `${x},${(y - 16 * s).toFixed(2)}`;
  const right = `${(x + 7.6 * s).toFixed(2)},${(y + 7.2 * s).toFixed(2)}`;
  const notch = `${x},${(y + 1.6 * s).toFixed(2)}`;
  const left = `${(x - 7.6 * s).toFixed(2)},${(y + 7.2 * s).toFixed(2)}`;
  const font = (11 * s).toFixed(2);
  return `<g data-kind="north" stroke="#3c4654" stroke-width="${(0.9 * s).toFixed(2)}" stroke-linejoin="round">
    <polygon points="${tip} ${notch} ${left}" fill="${TEAL}"/>
    <polygon points="${tip} ${right} ${notch}" fill="#ffffff"/>
    <text x="${x}" y="${(y + 18 * s).toFixed(2)}" text-anchor="middle" font-size="${font}" font-weight="700" fill="#3c4654" stroke="none">N</text>
  </g>`;
}

function zNorth(x: number, y: number) {
  return `<g data-kind="north" data-box="${x.toFixed(2)},${(y - 2).toFixed(2)},12,10" fill="none" stroke="#111" stroke-width="0.9" stroke-linejoin="miter">
    <path d="M ${x} ${y + 6} H ${x + 7} L ${x} ${y} H ${x + 8}"/>
    <path d="M ${x + 8} ${y} l -2.2 -1.6 M ${x + 8} ${y} l -2.2 1.6"/>
  </g>`;
}

function planMapper(plan: Floorplan, box: Box, pad = 6) {
  const b = plan.bounds;
  const bw = Math.max(0.5, b.maxX - b.minX);
  const bh = Math.max(0.5, b.maxY - b.minY);
  const s = Math.min((box.w - pad * 2) / bw, (box.h - pad * 2) / bh);
  const ox = box.x + (box.w - bw * s) / 2;
  const oy = box.y + (box.h - bh * s) / 2;
  const map = (p: Pt) => ({ x: ox + (p.x - b.minX) * s, y: oy + (p.y - b.minY) * s });
  return { map, s, ox, oy };
}

function boundsOf(pts: Pt[]): Rect {
  const xs = pts.map((p) => p.x);
  const ys = pts.map((p) => p.y);
  const minX = Math.min(...xs);
  const minY = Math.min(...ys);
  return { x: minX, y: minY, w: Math.max(...xs) - minX, h: Math.max(...ys) - minY };
}

function mapRect(map: (p: Pt) => Pt, fit: Fit): Rect {
  const a = map({ x: fit.x, y: fit.y });
  const b = map({ x: fit.x + fit.w, y: fit.y + fit.d });
  const x = Math.min(a.x, b.x);
  const y = Math.min(a.y, b.y);
  return { x, y, w: Math.abs(b.x - a.x), h: Math.abs(b.y - a.y) };
}

function fittingsFor(room: Room, pts: Pt[]): Fit[] {
  if (pts.length < 3 || outdoor(room)) return [];
  const box = boundsOf(pts);
  const inset = 0.32;
  const ix = box.x + inset;
  const iy = box.y + inset;
  const iw = Math.max(0.4, box.w - inset * 2);
  const id = Math.max(0.4, box.h - inset * 2);
  const clamp = (kind: string, x: number, y: number, w: number, d: number): Fit => {
    const fw = Math.min(w, iw);
    const fd = Math.min(d, id);
    return {
      kind,
      x: Math.min(Math.max(x, ix), ix + iw - fw),
      y: Math.min(Math.max(y, iy), iy + id - fd),
      w: fw,
      d: fd,
    };
  };
  if (room.categories.includes("bathroom")) {
    const fits = [clamp("toilet", ix, iy, 0.42, 0.62), clamp("vanity", ix + 0.5, iy, 0.66, 0.42)];
    if (room.area > 8 && id > 2.4) fits.push(clamp("bath", ix, iy + id - 0.75, Math.min(1.5, iw * 0.6), 0.68));
    if (Math.min(iw, id) > 3.2) fits.push(clamp("shower", ix + iw - 0.85, iy + id - 0.85, 0.8, 0.8));
    return fits;
  }
  if (room.categories.includes("kitchen")) {
    const fits = [
      clamp("bench", ix, iy, iw, Math.min(0.62, id * 0.28)),
      clamp("bench", ix, iy, Math.min(0.62, iw * 0.22), Math.min(id * 0.72, 2.4)),
    ];
    if (iw > 3.2 && id > 2.4) fits.push(clamp("island", ix + iw - 1.55, iy + id * 0.55, 1.25, 0.7));
    return fits;
  }
  if (room.categories.includes("laundry")) {
    return [clamp("laundry", ix + iw - Math.min(1.2, iw * 0.5), iy, Math.min(1.15, iw * 0.48), Math.min(0.5, id * 0.28))];
  }
  if (room.categories.includes("garage")) {
    const carW = Math.min(1.55, iw * 0.34);
    const carD = Math.min(2.7, id * 0.48);
    const carY = iy + id - carD - 0.05;
    return [
      clamp("car", ix + 0.12, carY, carW, carD),
      clamp("car", ix + iw - carW - 0.12, carY, carW, carD),
      { kind: "spacer", x: ix, y: carY - 0.15, w: iw, d: carD + 0.2 },
    ];
  }
  if (room.categories.includes("hall")) {
    return [clamp("stairs", ix, iy, 0.58, 0.5)];
  }
  if (room.categories.includes("bedroom")) {
    const fits = [clamp("bed", ix + 0.08, iy + 0.12, Math.min(1.55, iw * 0.46), Math.min(1.85, id * 0.42))];
    if (Math.min(iw, id) > 4.2) fits.push(clamp("robe", ix + iw - 0.55, iy + id - Math.min(1.5, id * 0.36), 0.5, Math.min(1.4, id * 0.34)));
    return fits;
  }
  if (room.categories.includes("sunroom")) {
    return [clamp("chair", ix, iy, 0.7, 0.7), clamp("chair", ix + iw - 0.75, iy + id - 0.75, 0.7, 0.7)];
  }
  if (room.categories.includes("livingRoom")) {
    const fits = [
      clamp("sofa", ix, iy, Math.min(2.3, iw * 0.46), 0.9),
      clamp("table", ix + 0.45, iy + 1.15, 1.05, 0.6),
    ];
    return fits;
  }
  if (room.categories.includes("dining")) {
    const dw = Math.min(1.35, iw * 0.4);
    const dd = Math.min(0.85, id * 0.32);
    return [clamp("dining", ix + (iw - dw) / 2, iy + id - dd - 0.15, dw, dd)];
  }
  return [];
}

function edgeKey(a: string, b: string) {
  return a < b ? `${a}|${b}` : `${b}|${a}`;
}

function sharedEdges(plan: Floorplan) {
  const count = new Map<string, number>();
  const outdoorEdge = new Set<string>();
  for (const room of plan.rooms) {
    const out = outdoor(room);
    const ids = room.cornerIds;
    for (let i = 0; i < ids.length; i++) {
      const key = edgeKey(ids[i], ids[(i + 1) % ids.length]);
      count.set(key, (count.get(key) || 0) + 1);
      if (out) outdoorEdge.add(key);
    }
  }
  return { count, outdoorEdge };
}

function drawPlan(plan: Floorplan, box: Box, uppercase: boolean, pad = 6, walls = { out: 0.22, inn: 0.09 }) {
  const { map, s } = planMapper(plan, box, pad);
  const by = cornerMap(plan);
  const chunks: string[] = [];
  const obstacles: Rect[] = [];
  const { count: shares, outdoorEdge } = sharedEdges(plan);

  for (const room of plan.rooms) {
    const pts = roomPoints(plan, room).map(map);
    if (pts.length < 3) continue;
    const fill = outdoor(room) ? OUTDOOR : "#fff";
    chunks.push(`<polygon points="${poly(pts)}" fill="${fill}" stroke="none"/>`);
  }

  for (const wall of plan.walls) {
    const a = by.get(wall.a);
    const b = by.get(wall.b);
    if (!a || !b) continue;
    const openings = plan.openings.filter((o) => o.wallId === wall.id).sort((p, q) => p.offset - q.offset);
    const spans = intervals(wall.length, openings);
    spans.forEach((span) => {
      const p0 = pointAlong(a, b, span[0]);
      const p1 = pointAlong(a, b, span[1]);
      const key = edgeKey(wall.a, wall.b);
      const exterior = (shares.get(key) || 1) < 2 || outdoorEdge.has(key);
      const thickness = exterior ? walls.out : walls.inn;
      const join = thickness * 0.62;
      const atStart = span[0] < 0.04;
      const atEnd = span[1] > wall.length - 0.04;
      const quad = thick(p0, p1, thickness, atStart ? join : 0.04, atEnd ? join : 0.04).map(map);
      chunks.push(`<polygon data-kind="wall" points="${poly(quad)}" fill="#000" stroke="none"/>`);
    });
    for (const opening of openings) {
      chunks.push(drawOpening(a, b, wall, opening, map));
      for (const swing of doorSwingRects(a, b, opening, map)) obstacles.push(swing);
    }
  }

  const size = chooseLabelSize(plan, map, s, uppercase, shares, outdoorEdge, walls);
  chunks.unshift(`<!-- label-size ${size.toFixed(2)} -->`);
  const placed: Rect[] = [];
  for (const room of plan.rooms) {
    const raw = roomPoints(plan, room);
    const fits = fittingsFor(room, raw);
    const fitRects = fits.filter((fit) => fit.kind !== "spacer").map((fit) => inflate(mapRect(map, fit), 0.3));
    const label = placeLabel(plan, room, map, [...obstacles, ...fitRects], placed, uppercase, size, shares, outdoorEdge, walls, s);
    const kept = fits.filter((fit) => fit.kind !== "spacer" && (!label || !rectsOverlap(inflate(mapRect(map, fit), 0.15), label.rect)));
    chunks.push(drawFits(kept, map));
    for (const fit of kept) obstacles.push(inflate(mapRect(map, fit), 0.3));
    if (label) {
      placed.push(label.rect);
      chunks.push(label.svg);
    }
  }
  const marks = obstacles
    .map(
      (rect) =>
        `<rect data-kind="obstacle" x="${rect.x.toFixed(2)}" y="${rect.y.toFixed(2)}" width="${rect.w.toFixed(2)}" height="${rect.h.toFixed(2)}" fill="none" stroke="none"/>`,
    )
    .join("");
  return `${marks}\n${chunks.join("\n")}`;
}

function inflate(rect: Rect, pad: number): Rect {
  return { x: rect.x - pad, y: rect.y - pad, w: rect.w + pad * 2, h: rect.h + pad * 2 };
}

function intervals(length: number, openings: Opening[]) {
  const cuts = openings
    .map((o) => [o.offset, o.offset + o.width] as [number, number])
    .filter((span) => span[1] > span[0]);
  const spans: [number, number][] = [];
  let cursor = 0;
  for (const [start, end] of cuts) {
    if (start > cursor + 0.02) spans.push([cursor, start]);
    cursor = Math.max(cursor, end);
  }
  if (cursor < length - 0.02) spans.push([cursor, length]);
  return spans.length ? spans : [[0, length] as [number, number]];
}

function thick(a: Pt, b: Pt, thickness: number, extendStart: number, extendEnd: number): Pt[] {
  const d = norm(sub(b, a));
  const n = leftNormal(d);
  const s = { x: a.x - d.x * extendStart, y: a.y - d.y * extendStart };
  const e = { x: b.x + d.x * extendEnd, y: b.y + d.y * extendEnd };
  const h = thickness / 2;
  return [
    { x: s.x + n.x * h, y: s.y + n.y * h },
    { x: e.x + n.x * h, y: e.y + n.y * h },
    { x: e.x - n.x * h, y: e.y - n.y * h },
    { x: s.x - n.x * h, y: s.y - n.y * h },
  ];
}

function doorSwingRects(a: Pt, b: Pt, opening: Opening, map: (p: Pt) => Pt): Rect[] {
  if (opening.kind !== "door" || opening.width > 2.2) return [];
  const d = norm(sub(b, a));
  const n = leftNormal(d);
  const hingeT = opening.hinge === 0 ? opening.offset : opening.offset + opening.width;
  const hinge = pointAlong(a, b, hingeT);
  const leaf = {
    x: hinge.x - n.x * opening.side * opening.width,
    y: hinge.y - n.y * opening.side * opening.width,
  };
  const latch = pointAlong(a, b, opening.hinge === 0 ? opening.offset : opening.offset + opening.width);
  const hm = map(hinge);
  const lm = map(leaf);
  const km = map(latch);
  const ang1 = Math.atan2(km.y - hm.y, km.x - hm.x);
  const ang2 = Math.atan2(lm.y - hm.y, lm.x - hm.x);
  let sweep = ang2 - ang1;
  while (sweep > Math.PI) sweep -= Math.PI * 2;
  while (sweep < -Math.PI) sweep += Math.PI * 2;
  const radius = Math.hypot(lm.x - hm.x, lm.y - hm.y);
  const rects: Rect[] = [];
  const stamp = (px: number, py: number) => rects.push({ x: px - 0.7, y: py - 0.7, w: 1.4, h: 1.4 });
  const steps = Math.max(6, Math.ceil(radius / 0.7));
  for (let i = 0; i <= steps; i++) {
    const ang = ang1 + (sweep * i) / steps;
    stamp(hm.x + Math.cos(ang) * radius, hm.y + Math.sin(ang) * radius);
  }
  for (let i = 1; i <= steps; i++) {
    const t = i / steps;
    stamp(hm.x + (lm.x - hm.x) * t, hm.y + (lm.y - hm.y) * t);
  }
  return rects;
}

function drawOpening(a: Pt, b: Pt, wall: Wall, opening: Opening, map: (p: Pt) => Pt) {
  const d = norm(sub(b, a));
  const n = leftNormal(d);
  const hingeT = opening.hinge === 0 ? opening.offset : opening.offset + opening.width;
  const latchT = opening.hinge === 0 ? opening.offset + opening.width : opening.offset;
  const hinge = pointAlong(a, b, hingeT);
  const latch = pointAlong(a, b, latchT);
  const p0 = map(pointAlong(a, b, opening.offset));
  const p1 = map(pointAlong(a, b, opening.offset + opening.width));
  const hm = map(hinge);
  const lm = map(latch);
  if (opening.kind === "window") {
    const ht = wall.thickness * 0.28;
    return [-ht, 0, ht]
      .map((off) => {
        const u = map({ x: pointAlong(a, b, opening.offset).x + n.x * off, y: pointAlong(a, b, opening.offset).y + n.y * off });
        const v = map({ x: pointAlong(a, b, opening.offset + opening.width).x + n.x * off, y: pointAlong(a, b, opening.offset + opening.width).y + n.y * off });
        return `<line x1="${u.x.toFixed(2)}" y1="${u.y.toFixed(2)}" x2="${v.x.toFixed(2)}" y2="${v.y.toFixed(2)}" stroke="#111" stroke-width="0.28"/>`;
      })
      .join("");
  }
  if (opening.kind === "door" && opening.width > 2.2) {
    const mid = map(pointAlong(a, b, opening.offset + opening.width / 2));
    return `<line x1="${p0.x.toFixed(2)}" y1="${p0.y.toFixed(2)}" x2="${p1.x.toFixed(2)}" y2="${p1.y.toFixed(2)}" stroke="#111" stroke-width="0.45"/>
<line x1="${p0.x.toFixed(2)}" y1="${p0.y.toFixed(2)}" x2="${mid.x.toFixed(2)}" y2="${mid.y.toFixed(2)}" stroke="#111" stroke-width="0.2"/>`;
  }
  if (opening.kind !== "door") {
    return `<line x1="${p0.x.toFixed(2)}" y1="${p0.y.toFixed(2)}" x2="${p1.x.toFixed(2)}" y2="${p1.y.toFixed(2)}" stroke="#111" stroke-width="0.25" stroke-dasharray="1 0.7"/>`;
  }
  const leaf = map({
    x: hinge.x - n.x * opening.side * opening.width,
    y: hinge.y - n.y * opening.side * opening.width,
  });
  const radius = Math.hypot(leaf.x - hm.x, leaf.y - hm.y);
  const cross = (lm.x - hm.x) * (leaf.y - hm.y) - (lm.y - hm.y) * (leaf.x - hm.x);
  const sweep = cross > 0 ? 1 : 0;
  return `<line x1="${hm.x.toFixed(2)}" y1="${hm.y.toFixed(2)}" x2="${leaf.x.toFixed(2)}" y2="${leaf.y.toFixed(2)}" stroke="#222" stroke-width="0.28"/>
<path d="M ${lm.x.toFixed(2)} ${lm.y.toFixed(2)} A ${radius.toFixed(2)} ${radius.toFixed(2)} 0 0 ${sweep} ${leaf.x.toFixed(2)} ${leaf.y.toFixed(2)}" fill="none" stroke="#222" stroke-width="0.25"/>`;
}

function labelCopy(room: Room, uppercase: boolean) {
  const name = (room.labels[0] || "Room").replace(/^Room$/, outdoor(room) ? "Balcony" : "Room");
  const title = uppercase ? name.toUpperCase() : name;
  const dim = `${fmt(room.width)} x ${fmt(room.depth)}m`;
  return { title, dim };
}

/** Cap height, baseline step, and descender, as fractions of the em. */
const CAP = 0.74;
const LINE = 1.12;
const DESC = 0.22;
const WALL_CLEAR = 1.5;
const LABEL_CAP = { stone: 3.64, aus: 5.46 };

function labelBlock(title: string, dim: string, size: number) {
  return {
    width: Math.max(textWidth(title, size), textWidth(dim, size)),
    height: size * (CAP + LINE + DESC),
  };
}

function labelSvg(rect: Rect, title: string, dim: string, size: number, roomId: string) {
  const cx = rect.x + rect.w / 2;
  const nameY = rect.y + size * CAP;
  const dimY = nameY + size * LINE;
  const line = (text: string, y: number, weight: number) => {
    const width = textWidth(text, size);
    const box = `${(cx - width / 2).toFixed(2)},${(y - size * CAP).toFixed(2)},${width.toFixed(2)},${(size * (CAP + DESC)).toFixed(2)}`;
    return `<text data-kind="label" data-room="${roomId}" data-box="${box}" x="${cx.toFixed(2)}" y="${y.toFixed(2)}" text-anchor="middle" font-size="${size.toFixed(2)}" font-weight="${weight}" fill="#111">${esc(text)}</text>`;
  };
  return `${line(title, nameY, 700)}\n${line(dim, dimY, 650)}`;
}

function innerRoom(
  room: Room,
  plan: Floorplan,
  map: (p: Pt) => Pt,
  s: number,
  shares: Map<string, number>,
  outdoorEdge: Set<string>,
  walls: { out: number; inn: number },
): Rect {
  const by = cornerMap(plan);
  const ids = room.cornerIds;
  const ring = roomPoints(plan, room).map(map);
  const box = boundsOf(ring);
  let left = 0;
  let right = 0;
  let top = 0;
  let bottom = 0;
  for (let i = 0; i < ids.length; i++) {
    const idA = ids[i];
    const idB = ids[(i + 1) % ids.length];
    const a = by.get(idA);
    const b = by.get(idB);
    if (!a || !b) continue;
    const key = edgeKey(idA, idB);
    const exterior = (shares.get(key) || 1) < 2 || outdoorEdge.has(key);
    const inset = ((exterior ? walls.out : walls.inn) / 2) * s + WALL_CLEAR;
    const mid = map({ x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 });
    if (Math.abs(b.x - a.x) >= Math.abs(b.y - a.y)) {
      if (mid.y <= box.y + box.h / 2) top = Math.max(top, inset);
      else bottom = Math.max(bottom, inset);
    } else if (mid.x <= box.x + box.w / 2) left = Math.max(left, inset);
    else right = Math.max(right, inset);
  }
  const fallback = (Math.max(walls.out, walls.inn) / 2) * s + WALL_CLEAR;
  if (left < WALL_CLEAR) left = fallback;
  if (right < WALL_CLEAR) right = fallback;
  if (top < WALL_CLEAR) top = fallback;
  if (bottom < WALL_CLEAR) bottom = fallback;
  return {
    x: box.x + left,
    y: box.y + top,
    w: Math.max(0, box.w - left - right),
    h: Math.max(0, box.h - top - bottom),
  };
}

function chooseLabelSize(
  plan: Floorplan,
  map: (p: Pt) => Pt,
  s: number,
  uppercase: boolean,
  shares: Map<string, number>,
  outdoorEdge: Set<string>,
  walls: { out: number; inn: number },
) {
  const cap = uppercase ? LABEL_CAP.stone : LABEL_CAP.aus;
  const rooms = plan.rooms.filter((room) => room.cornerIds.length >= 3);
  let chosen = 1.6;
  for (let size = cap; size >= 1.6 - 1e-9; size = Math.round((size - 0.02) * 1000) / 1000) {
    const fits = rooms.every((room) => {
      const inner = innerRoom(room, plan, map, s, shares, outdoorEdge, walls);
      const { title, dim } = labelCopy(room, uppercase);
      const block = labelBlock(title, dim, size);
      return inner.w >= block.width + 0.12 && inner.h >= block.height + 0.12;
    });
    if (fits) {
      chosen = size;
      break;
    }
  }
  return chosen;
}

function placeLabel(
  plan: Floorplan,
  room: Room,
  map: (p: Pt) => Pt,
  obstacles: Rect[],
  placed: Rect[],
  uppercase: boolean,
  size: number,
  shares: Map<string, number>,
  outdoorEdge: Set<string>,
  walls: { out: number; inn: number },
  s: number,
) {
  if (room.cornerIds.length < 3) return null;
  const { title, dim } = labelCopy(room, uppercase);
  const block = labelBlock(title, dim, size);
  const inner = innerRoom(room, plan, map, s, shares, outdoorEdge, walls);
  const width = block.width;
  const height = block.height;
  const xMin = inner.x;
  const yMin = inner.y;
  const xMax = inner.x + inner.w - width;
  const yMax = inner.y + inner.h - height;
  if (xMax < xMin - 0.05 || yMax < yMin - 0.05) return null;
  const centre = { x: inner.x + inner.w / 2, y: inner.y + inner.h / 2 };
  let best: { rect: Rect; svg: string; score: number } | null = null;
  for (let y = yMin; y <= yMax + 0.01; y += 0.65) {
    for (let x = xMin; x <= xMax + 0.01; x += 0.65) {
      const rect = { x, y, w: width, h: height };
      if (obstacles.some((item) => rectsOverlap(inflate(rect, 0.4), item))) continue;
      if (placed.some((item) => rectsOverlap(inflate(rect, 0.4), item))) continue;
      let gap = 40;
      for (const item of obstacles) {
        const dx = Math.max(item.x - (rect.x + rect.w), rect.x - (item.x + item.w), 0);
        const dy = Math.max(item.y - (rect.y + rect.h), rect.y - (item.y + item.h), 0);
        gap = Math.min(gap, Math.hypot(dx, dy));
      }
      const score = gap * 5 - Math.hypot(rect.x + rect.w / 2 - centre.x, rect.y + rect.h / 2 - centre.y) * 0.12;
      if (!best || score > best.score) best = { rect, svg: labelSvg(rect, title, dim, size, room.id), score };
    }
  }
  if (best) return best;
  const rect = {
    x: inner.x + Math.max(0, (inner.w - width) / 2),
    y: inner.y + Math.max(0, (inner.h - height) / 2),
    w: width,
    h: height,
  };
  return { rect, svg: labelSvg(rect, title, dim, size, room.id), score: 0 };
}

function overlapArea(a: Rect, b: Rect) {
  const w = Math.min(a.x + a.w, b.x + b.w) - Math.max(a.x, b.x);
  const h = Math.min(a.y + a.h, b.y + b.h) - Math.max(a.y, b.y);
  return w > 0 && h > 0 ? w * h : 0;
}

function drawFits(fits: Fit[], map: (p: Pt) => Pt) {
  return fits.map((fit) => fixtureSymbol(fit.kind, mapRect(map, fit))).join("");
}

function fixtureSymbol(kind: string, r: Rect) {
  const x = r.x;
  const y = r.y;
  const w = r.w;
  const h = r.h;
  const n = (v: number) => v.toFixed(2);
  const box = (px: number, py: number, pw: number, ph: number, extra = "") =>
    `<rect data-kind="fixture" x="${n(px)}" y="${n(py)}" width="${n(pw)}" height="${n(ph)}" fill="none" stroke="#111" stroke-width="0.28" ${extra}/>`;
  if (kind === "spacer") return "";
  if (kind === "toilet") {
    return `${box(x + w * 0.2, y, w * 0.6, h * 0.28)}
<ellipse data-kind="fixture" cx="${n(x + w / 2)}" cy="${n(y + h * 0.62)}" rx="${n(w * 0.34)}" ry="${n(h * 0.3)}" fill="none" stroke="#111" stroke-width="0.28"/>`;
  }
  if (kind === "vanity") {
    return `${box(x, y, w, h)}
<rect data-kind="fixture" x="${n(x + w * 0.28)}" y="${n(y + h * 0.22)}" width="${n(w * 0.44)}" height="${n(h * 0.5)}" fill="none" stroke="#111" stroke-width="0.24"/>
<circle data-kind="fixture" cx="${n(x + w / 2)}" cy="${n(y + h * 0.12)}" r="${n(Math.min(w, h) * 0.06)}" fill="none" stroke="#111" stroke-width="0.24"/>`;
  }
  if (kind === "bath") {
    return `<rect data-kind="fixture" x="${n(x)}" y="${n(y)}" width="${n(w)}" height="${n(h)}" rx="${n(Math.min(w, h) * 0.45)}" fill="none" stroke="#111" stroke-width="0.3"/>
<circle cx="${n(x + w * 0.38)}" cy="${n(y + h * 0.18)}" r="0.35" fill="none" stroke="#111" stroke-width="0.22"/>
<circle cx="${n(x + w * 0.62)}" cy="${n(y + h * 0.18)}" r="0.35" fill="none" stroke="#111" stroke-width="0.22"/>`;
  }
  if (kind === "shower") {
    return `${box(x, y, w, h)}
<path data-kind="fixture" d="M ${n(x)} ${n(y)} L ${n(x + w)} ${n(y + h)} M ${n(x + w)} ${n(y)} L ${n(x)} ${n(y + h)}" fill="none" stroke="#111" stroke-width="0.22"/>
<circle cx="${n(x + w / 2)}" cy="${n(y + h * 0.22)}" r="${n(Math.min(w, h) * 0.08)}" fill="none" stroke="#111" stroke-width="0.22"/>`;
  }
  if (kind === "bed") {
    const pillow = h * 0.16;
    return `${box(x, y, w, h)}
<rect data-kind="fixture" x="${n(x + w * 0.06)}" y="${n(y + h * 0.05)}" width="${n(w * 0.4)}" height="${n(pillow)}" rx="0.3" fill="none" stroke="#111" stroke-width="0.22"/>
<rect data-kind="fixture" x="${n(x + w * 0.54)}" y="${n(y + h * 0.05)}" width="${n(w * 0.4)}" height="${n(pillow)}" rx="0.3" fill="none" stroke="#111" stroke-width="0.22"/>
<line x1="${n(x + w * 0.5)}" y1="${n(y + h * 0.28)}" x2="${n(x + w * 0.5)}" y2="${n(y + h * 0.92)}" stroke="#111" stroke-width="0.18"/>`;
  }
  if (kind === "robe") {
    return `${box(x, y, w, h)}
<line x1="${n(x + w * 0.15)}" y1="${n(y + h * 0.18)}" x2="${n(x + w * 0.85)}" y2="${n(y + h * 0.18)}" stroke="#111" stroke-width="0.22"/>
<line x1="${n(x + w * 0.35)}" y1="${n(y + h * 0.18)}" x2="${n(x + w * 0.35)}" y2="${n(y + h * 0.42)}" stroke="#111" stroke-width="0.22"/>
<line x1="${n(x + w * 0.65)}" y1="${n(y + h * 0.18)}" x2="${n(x + w * 0.65)}" y2="${n(y + h * 0.42)}" stroke="#111" stroke-width="0.22"/>`;
  }
  if (kind === "bench") {
    const cell = Math.min(w, h) * 0.16;
    const gx = x + w * 0.08;
    const gy = y + h * 0.28;
    const squares = [0, 1, 2, 3]
      .map((i) => {
        const col = i % 2;
        const row = Math.floor(i / 2);
        return `<rect x="${n(gx + col * cell)}" y="${n(gy + row * cell)}" width="${n(cell * 0.86)}" height="${n(cell * 0.86)}" fill="none" stroke="#111" stroke-width="0.18"/>`;
      })
      .join("");
    return `${box(x, y, w, h)}
${squares}
<rect data-kind="fixture" x="${n(x + w * 0.58)}" y="${n(y + h * 0.32)}" width="${n(w * 0.28)}" height="${n(h * 0.36)}" rx="${n(Math.min(w, h) * 0.08)}" fill="none" stroke="#111" stroke-width="0.2"/>
<line x1="${n(x + w * 0.72)}" y1="${n(y + h * 0.32)}" x2="${n(x + w * 0.72)}" y2="${n(y + h * 0.22)}" stroke="#111" stroke-width="0.18"/>`;
  }
  if (kind === "island") {
    return `${box(x, y, w, h)}
<rect data-kind="fixture" x="${n(x + w * 0.22)}" y="${n(y + h * 0.28)}" width="${n(w * 0.22)}" height="${n(h * 0.4)}" fill="none" stroke="#111" stroke-width="0.2"/>
<rect data-kind="fixture" x="${n(x + w * 0.5)}" y="${n(y + h * 0.28)}" width="${n(w * 0.22)}" height="${n(h * 0.4)}" fill="none" stroke="#111" stroke-width="0.2"/>
<line x1="${n(x + w * 0.33)}" y1="${n(y + h * 0.28)}" x2="${n(x + w * 0.33)}" y2="${n(y + h * 0.16)}" stroke="#111" stroke-width="0.18"/>
<line x1="${n(x + w * 0.61)}" y1="${n(y + h * 0.28)}" x2="${n(x + w * 0.61)}" y2="${n(y + h * 0.16)}" stroke="#111" stroke-width="0.18"/>`;
  }
  if (kind === "sofa") {
    return `${box(x, y, w, h)}
<line x1="${n(x)}" y1="${n(y + h * 0.28)}" x2="${n(x + w)}" y2="${n(y + h * 0.28)}" stroke="#111" stroke-width="0.24"/>
<line x1="${n(x + w / 3)}" y1="${n(y + h * 0.28)}" x2="${n(x + w / 3)}" y2="${n(y + h)}" stroke="#111" stroke-width="0.2"/>
<line x1="${n(x + (2 * w) / 3)}" y1="${n(y + h * 0.28)}" x2="${n(x + (2 * w) / 3)}" y2="${n(y + h)}" stroke="#111" stroke-width="0.2"/>`;
  }
  if (kind === "table") {
    return `${box(x, y, w, h)}`;
  }
  if (kind === "dining") {
    const chairs = [
      [0.08, 0.28], [0.08, 0.62],
      [0.78, 0.28], [0.78, 0.62],
      [0.32, 0.04], [0.62, 0.04],
      [0.32, 0.78], [0.62, 0.78],
    ]
      .map(([cx, cy]) => box(x + w * cx, y + h * cy, w * 0.14, h * 0.16))
      .join("");
    return `${box(x + w * 0.22, y + h * 0.2, w * 0.56, h * 0.6)}
${chairs}`;
  }
  if (kind === "chair") {
    return `${box(x + w * 0.15, y + h * 0.2, w * 0.7, h * 0.55)}
<path d="M ${n(x + w * 0.15)} ${n(y + h * 0.2)} L ${n(x + w * 0.3)} ${n(y)} L ${n(x + w * 0.7)} ${n(y)} L ${n(x + w * 0.85)} ${n(y + h * 0.2)}" fill="none" stroke="#111" stroke-width="0.24"/>`;
  }
  if (kind === "car") {
    const wheel = (px: number, py: number) =>
      `<ellipse cx="${n(px)}" cy="${n(py)}" rx="${n(w * 0.065)}" ry="${n(h * 0.075)}" fill="#fff" stroke="#222" stroke-width="0.22"/>`;
    return `<g data-kind="fixture" fill="none" stroke="#222" stroke-width="0.26" stroke-linejoin="round" stroke-linecap="round">
      <path d="M ${n(x + w * 0.24)} ${n(y + h * 0.1)}
        C ${n(x + w * 0.36)} ${n(y + h * 0.03)}, ${n(x + w * 0.64)} ${n(y + h * 0.03)}, ${n(x + w * 0.76)} ${n(y + h * 0.1)}
        L ${n(x + w * 0.9)} ${n(y + h * 0.2)}
        L ${n(x + w * 0.9)} ${n(y + h * 0.8)}
        C ${n(x + w * 0.64)} ${n(y + h * 0.95)}, ${n(x + w * 0.36)} ${n(y + h * 0.95)}, ${n(x + w * 0.1)} ${n(y + h * 0.8)}
        L ${n(x + w * 0.1)} ${n(y + h * 0.2)} Z"/>
      <path d="M ${n(x + w * 0.1)} ${n(y + h * 0.24)} L ${n(x + w * 0.02)} ${n(y + h * 0.27)} L ${n(x + w * 0.04)} ${n(y + h * 0.34)} L ${n(x + w * 0.12)} ${n(y + h * 0.32)}"/>
      <path d="M ${n(x + w * 0.9)} ${n(y + h * 0.24)} L ${n(x + w * 0.98)} ${n(y + h * 0.27)} L ${n(x + w * 0.96)} ${n(y + h * 0.34)} L ${n(x + w * 0.88)} ${n(y + h * 0.32)}"/>
      <path d="M ${n(x + w * 0.26)} ${n(y + h * 0.2)} L ${n(x + w * 0.74)} ${n(y + h * 0.2)} L ${n(x + w * 0.68)} ${n(y + h * 0.33)} L ${n(x + w * 0.32)} ${n(y + h * 0.33)} Z"/>
      <path d="M ${n(x + w * 0.3)} ${n(y + h * 0.37)} L ${n(x + w * 0.7)} ${n(y + h * 0.37)} L ${n(x + w * 0.7)} ${n(y + h * 0.62)} L ${n(x + w * 0.3)} ${n(y + h * 0.62)} Z"/>
      <path d="M ${n(x + w * 0.32)} ${n(y + h * 0.66)} L ${n(x + w * 0.68)} ${n(y + h * 0.66)} L ${n(x + w * 0.74)} ${n(y + h * 0.78)} L ${n(x + w * 0.26)} ${n(y + h * 0.78)} Z"/>
      <line x1="${n(x + w * 0.2)}" y1="${n(y + h * 0.36)}" x2="${n(x + w * 0.2)}" y2="${n(y + h * 0.68)}"/>
      <line x1="${n(x + w * 0.8)}" y1="${n(y + h * 0.36)}" x2="${n(x + w * 0.8)}" y2="${n(y + h * 0.68)}"/>
      ${wheel(x + w * 0.22, y + h * 0.18)}
      ${wheel(x + w * 0.78, y + h * 0.18)}
      ${wheel(x + w * 0.22, y + h * 0.82)}
      ${wheel(x + w * 0.78, y + h * 0.82)}
    </g>`;
  }
  if (kind === "stairs") {
    const steps = 8;
    const lines = [];
    for (let i = 1; i < steps; i++) {
      const yy = y + (h * i) / steps;
      lines.push(`<line x1="${n(x)}" y1="${n(yy)}" x2="${n(x + w)}" y2="${n(yy)}" stroke="#111" stroke-width="0.22"/>`);
    }
    return `${box(x, y, w, h)}
${lines.join("")}
<line x1="${n(x + w * 0.5)}" y1="${n(y)}" x2="${n(x + w * 0.5)}" y2="${n(y + h)}" stroke="#111" stroke-width="0.22"/>
<polyline points="${n(x + w * 0.62)},${n(y + h * 0.72)} ${n(x + w * 0.5)},${n(y + h * 0.86)} ${n(x + w * 0.38)},${n(y + h * 0.72)}" fill="none" stroke="#111" stroke-width="0.22"/>`;
  }
  if (kind === "laundry") {
    return `${box(x, y, w, h)}
<circle cx="${n(x + w * 0.28)}" cy="${n(y + h / 2)}" r="${n(Math.min(w, h) * 0.28)}" fill="none" stroke="#111" stroke-width="0.26"/>
<circle cx="${n(x + w * 0.28)}" cy="${n(y + h / 2)}" r="${n(Math.min(w, h) * 0.12)}" fill="none" stroke="#111" stroke-width="0.2"/>
<rect x="${n(x + w * 0.55)}" y="${n(y + h * 0.2)}" width="${n(w * 0.32)}" height="${n(h * 0.6)}" fill="none" stroke="#111" stroke-width="0.24"/>`;
  }
  return box(x, y, w, h);
}

function hipRoof(x: number, y: number, w: number, h: number) {
  const n = (v: number) => v.toFixed(2);
  const ix = w * 0.22;
  const iy = h * 0.28;
  const rx = x + ix;
  const ry = y + iy;
  const rw = w - ix * 2;
  const rh = h - iy * 2;
  return `<g>
    <rect x="${n(x + 1.5)}" y="${n(y + 1.7)}" width="${n(w)}" height="${n(h)}" fill="rgba(35,48,28,0.28)"/>
    <rect x="${n(x)}" y="${n(y)}" width="${n(w)}" height="${n(h)}" fill="#e6e0d4" stroke="#2c2c2c" stroke-width="0.55"/>
    <line x1="${n(x)}" y1="${n(y)}" x2="${n(rx)}" y2="${n(ry)}" stroke="#6a6156" stroke-width="0.32"/>
    <line x1="${n(x + w)}" y1="${n(y)}" x2="${n(rx + rw)}" y2="${n(ry)}" stroke="#6a6156" stroke-width="0.32"/>
    <line x1="${n(x)}" y1="${n(y + h)}" x2="${n(rx)}" y2="${n(ry + rh)}" stroke="#6a6156" stroke-width="0.32"/>
    <line x1="${n(x + w)}" y1="${n(y + h)}" x2="${n(rx + rw)}" y2="${n(ry + rh)}" stroke="#6a6156" stroke-width="0.32"/>
    <line x1="${n(rx)}" y1="${n(ry + rh / 2)}" x2="${n(rx + rw)}" y2="${n(ry + rh / 2)}" stroke="#4e473f" stroke-width="0.4"/>
  </g>`;
}

function dimension(x1: number, y1: number, x2: number, y2: number, label: string) {
  const mx = (x1 + x2) / 2;
  const my = (y1 + y2) / 2;
  let rot = (Math.atan2(y2 - y1, x2 - x1) * 180) / Math.PI;
  if (rot > 90 || rot < -90) rot += 180;
  const nx = -(y2 - y1);
  const ny = x2 - x1;
  const nlen = Math.hypot(nx, ny) || 1;
  const tx = (nx / nlen) * 1.5;
  const ty = (ny / nlen) * 1.5;
  return `<line x1="${x1.toFixed(2)}" y1="${y1.toFixed(2)}" x2="${x2.toFixed(2)}" y2="${y2.toFixed(2)}" stroke="#243" stroke-width="0.28"/>
<line x1="${(x1 - tx).toFixed(2)}" y1="${(y1 - ty).toFixed(2)}" x2="${(x1 + tx).toFixed(2)}" y2="${(y1 + ty).toFixed(2)}" stroke="#243" stroke-width="0.28"/>
<line x1="${(x2 - tx).toFixed(2)}" y1="${(y2 - ty).toFixed(2)}" x2="${(x2 + tx).toFixed(2)}" y2="${(y2 + ty).toFixed(2)}" stroke="#243" stroke-width="0.28"/>
<text data-kind="site" x="${mx.toFixed(2)}" y="${(my - 0.7).toFixed(2)}" text-anchor="middle" font-size="2.35" fill="#1d2a24" stroke="#fff" stroke-width="0.7" paint-order="stroke" transform="rotate(${rot.toFixed(1)} ${mx.toFixed(2)} ${(my - 0.7).toFixed(2)})">${esc(label)}</text>`;
}

function lotRand(seed: number) {
  let s = seed >>> 0;
  return () => {
    s = (Math.imul(1664525, s) + 1013904223) >>> 0;
    return s / 4294967296;
  };
}

function siteGreen(x: number, y: number, w: number, h: number, _street: string) {
  const lot = [
    [x + w * 0.34, y],
    [x + w * 0.98, y + h * 0.15],
    [x + w * 0.98, y + h],
    [x + w * 0.03, y + h],
    [x, y + h * 0.74],
    [x, y + h * 0.3],
    [x + w * 0.32, y + h * 0.285],
    [x + w * 0.32, y + h * 0.012],
  ];
  const ring = lot.map(([px, py]) => ({ x: px, y: py }));
  const lotPoints = lot.map((p) => `${p[0].toFixed(2)},${p[1].toFixed(2)}`).join(" ");
  const hx = x + w * 0.3;
  const hy = y + h * 0.7;
  const hw = w * 0.46;
  const hh = h * 0.12;
  const house = { x: hx - 2, y: hy - 2, w: hw + 4, h: hh + 6 };
  const rand = lotRand(19);
  const n = (v: number) => v.toFixed(2);
  const greens = ["#3aaa42", "#2e9436", "#4cbc50", "#278a32"];
  const trees: string[] = [];
  const canopy = (px: number, py: number, r: number) => {
    if (px > house.x - 1 && px < house.x + house.w + 1 && py > house.y - 1 && py < house.y + house.h + 1) return;
    if (!pointInPoly({ x: px, y: py }, ring)) return;
    const fill = greens[Math.floor(rand() * greens.length)];
    trees.push(
      `<ellipse cx="${n(px + r * 0.12)}" cy="${n(py + r * 0.78)}" rx="${n(r * 0.9)}" ry="${n(r * 0.32)}" fill="rgba(36,64,20,0.20)"/>` +
        `<circle cx="${n(px)}" cy="${n(py)}" r="${n(r)}" fill="${fill}"/>`,
    );
  };
  const centroid = ring.reduce((s, p) => ({ x: s.x + p.x, y: s.y + p.y }), { x: 0, y: 0 });
  centroid.x /= ring.length;
  centroid.y /= ring.length;
  for (let i = 0; i < ring.length; i++) {
    const a = ring[i];
    const b = ring[(i + 1) % ring.length];
    const length = Math.hypot(b.x - a.x, b.y - a.y);
    const steps = Math.max(2, Math.round(length / 22));
    for (let s = 0; s < steps; s++) {
      if (rand() < 0.22) continue;
      const t = (s + 0.2 + rand() * 0.6) / steps;
      const px = a.x + (b.x - a.x) * t;
      const py = a.y + (b.y - a.y) * t;
      const dx = centroid.x - px;
      const dy = centroid.y - py;
      const len = Math.hypot(dx, dy) || 1;
      const ox = dx / len;
      const oy = dy / len;
      const count = 2 + Math.floor(rand() * 3);
      for (let k = 0; k < count; k++) {
        const inset = 4.2 + rand() * 4.5;
        const side = (rand() - 0.5) * 6.5;
        const radius = 2.3 + rand() * 2.2;
        canopy(px + ox * inset - oy * side, py + oy * inset + ox * side, radius);
      }
    }
  }
  for (const [fx, fy, radius] of [
    [0.4, 0.22, 5.4],
    [0.7, 0.3, 4.8],
    [0.24, 0.46, 4.4],
    [0.76, 0.56, 4.2],
    [0.36, 0.84, 5.0],
  ] as Array<[number, number, number]>) {
    canopy(x + w * fx, y + h * fy, radius);
  }
  const drive = `M ${n(x + w * 0.06)} ${n(y + h * 0.97)} C ${n(x + w * 0.2)} ${n(y + h * 0.8)}, ${n(hx - 2)} ${n(hy + hh)}, ${n(hx + hw * 0.2)} ${n(hy + hh * 0.7)}`;
  const stripes: string[] = [];
  const band = 16;
  for (let i = 0, my = y; my < y + h; i++, my += band) {
    if (i % 2 === 0) continue;
    stripes.push(`<rect x="${n(x - 2)}" y="${n(my)}" width="${n(w + 4)}" height="${band}" fill="#7eae32"/>`);
  }
  const glowX = x + w * 0.5;
  const glowY = y + h * 0.4;
  return `<defs>
    <clipPath id="lot-clip"><polygon points="${lotPoints}"/></clipPath>
    <radialGradient id="lawn-light" gradientUnits="userSpaceOnUse" cx="${n(glowX)}" cy="${n(glowY)}" r="${n(h * 0.62)}">
      <stop offset="0" stop-color="#d4f56e"/>
      <stop offset="0.42" stop-color="#9bc71c"/>
      <stop offset="1" stop-color="#5f8f24"/>
    </radialGradient>
    <pattern id="roof-hatch" width="1.5" height="1.5" patternUnits="userSpaceOnUse" patternTransform="rotate(42)">
      <rect width="1.5" height="1.5" fill="#f6f3ec"/>
      <line x1="0" y1="0" x2="0" y2="1.5" stroke="#8d8d8d" stroke-width="0.32"/>
    </pattern>
  </defs>
  <g clip-path="url(#lot-clip)">
    <rect x="${n(x)}" y="${n(y)}" width="${n(w)}" height="${n(h)}" fill="url(#lawn-light)"/>
    <g opacity="0.035">${stripes.join("")}</g>
    <path d="${drive}" fill="none" stroke="#e7dfc8" stroke-width="16" stroke-linecap="round"/>
    <path d="${drive}" fill="none" stroke="#d4cbb4" stroke-width="0.4" stroke-linecap="round"/>
    ${trees.join("")}
    <g data-kind="site-house">
      <rect x="${hx.toFixed(2)}" y="${hy.toFixed(2)}" width="${hw.toFixed(2)}" height="${hh.toFixed(2)}" fill="url(#roof-hatch)" stroke="#2a2a2a" stroke-width="0.45"/>
      <rect x="${(hx + hw * 0.4).toFixed(2)}" y="${(hy + hh).toFixed(2)}" width="${(hw * 0.22).toFixed(2)}" height="3.2" fill="#f4f1ea" stroke="#2a2a2a" stroke-width="0.3"/>
      <text data-kind="site" x="${(hx + hw / 2).toFixed(2)}" y="${(hy + hh * 0.62).toFixed(2)}" text-anchor="middle" font-size="3.4" font-weight="650" fill="#222">RESIDENCE</text>
    </g>
  </g>
  <polygon points="${lotPoints}" fill="none" stroke="#3c6b3a" stroke-width="0.7"/>`;
}

function rosette(kind: number, cx: number, cy: number, s: number, rot: number) {
  const n = (v: number) => v.toFixed(2);
  const green = kind % 2 === 0 ? "#66745c" : "#7d866f";
  const ink = "#2a2a2a";
  if (kind % 4 === 0) {
    const petals = Array.from({ length: 6 }, (_, i) => {
      const a = (i / 6) * Math.PI * 2;
      const px = Math.cos(a) * s * 0.28;
      const py = Math.sin(a) * s * 0.28;
      return `<ellipse cx="${n(px)}" cy="${n(py)}" rx="${n(s * 0.22)}" ry="${n(s * 0.11)}" fill="${green}" stroke="${ink}" stroke-width="0.2" transform="rotate(${n((a * 180) / Math.PI)} ${n(px)} ${n(py)})"/>`;
    }).join("");
    return `<g transform="translate(${n(cx)} ${n(cy)}) rotate(${n(rot)})">${petals}<circle r="${n(s * 0.08)}" fill="${ink}"/></g>`;
  }
  if (kind % 4 === 1) {
    const blobs = [
      [0, 0, 0.34, 0.26],
      [-0.22, 0.08, 0.24, 0.18],
      [0.22, 0.06, 0.22, 0.18],
      [0.02, -0.2, 0.2, 0.16],
      [-0.06, 0.2, 0.2, 0.15],
    ]
      .map(
        ([ox, oy, rx, ry]) =>
          `<ellipse cx="${n(ox * s)}" cy="${n(oy * s)}" rx="${n(rx * s)}" ry="${n(ry * s)}" fill="${green}" stroke="${ink}" stroke-width="0.18"/>`,
      )
      .join("");
    return `<g transform="translate(${n(cx)} ${n(cy)}) rotate(${n(rot)})">${blobs}<path d="M ${n(-s * 0.2)} ${n(-s * 0.16)} L ${n(s * 0.2)} ${n(s * 0.16)} M ${n(s * 0.16)} ${n(-s * 0.14)} L ${n(-s * 0.18)} ${n(s * 0.16)}" fill="none" stroke="${ink}" stroke-width="0.18"/></g>`;
  }
  if (kind % 4 === 2) {
    const needles = Array.from({ length: 7 }, (_, i) => {
      const t = (i / 6) * s * 0.7 - s * 0.32;
      const w = s * (0.34 - i * 0.03);
      return `<path d="M ${n(-w)} ${n(t)} Q 0 ${n(t - s * 0.08)} ${n(w)} ${n(t)}" fill="none" stroke="${ink}" stroke-width="0.22"/>`;
    }).join("");
    return `<g transform="translate(${n(cx)} ${n(cy)}) rotate(${n(rot)})"><path d="M 0 ${n(-s * 0.4)} L 0 ${n(s * 0.4)}" stroke="${green}" stroke-width="${n(s * 0.16)}" stroke-linecap="round"/>${needles}</g>`;
  }
  const spokes = Array.from({ length: 12 }, (_, i) => {
    const a = (i / 12) * Math.PI * 2;
    return `<line x1="0" y1="0" x2="${n(Math.cos(a) * s * 0.42)}" y2="${n(Math.sin(a) * s * 0.42)}" stroke="${ink}" stroke-width="0.18"/>`;
  }).join("");
  return `<g transform="translate(${n(cx)} ${n(cy)}) rotate(${n(rot)})"><circle r="${n(s * 0.44)}" fill="#8a8a8a" stroke="${ink}" stroke-width="0.25"/>${spokes}<circle r="${n(s * 0.12)}" fill="none" stroke="${ink}" stroke-width="0.18"/></g>`;
}

function siteBw(x: number, y: number, w: number, h: number, street: string) {
  const roadW = Math.min(16, h * 0.22);
  const roadX = x + w - roadW - 2;
  const lot = [
    [x + w * 0.05, y + h * 0.34],
    [x + w * 0.22, y + h * 0.12],
    [x + w * 0.48, y + h * 0.08],
    [x + w * 0.72, y + h * 0.14],
    [roadX - 6, y + h * 0.2],
    [roadX - 4, y + h * 0.84],
    [x + w * 0.46, y + h * 0.94],
    [x + w * 0.1, y + h * 0.9],
    [x + w * 0.02, y + h * 0.58],
  ];
  const lotPoints = lot.map((p) => `${p[0].toFixed(2)},${p[1].toFixed(2)}`).join(" ");
  const pool = { cx: x + w * 0.2, cy: y + h * 0.55, rx: w * 0.09, ry: h * 0.24 };
  const spa = { x: x + w * 0.055, y: y + h * 0.42, w: w * 0.055, h: h * 0.28 };
  const house = { x: x + w * 0.46, y: y + h * 0.24, w: w * 0.22, h: h * 0.5 };
  const drive = { x: house.x + house.w + 4, y: y + h * 0.28, w: roadX - (house.x + house.w) - 12, h: h * 0.42 };
  const plants: string[] = [];
  const bed: Array<[number, number]> = [];
  for (let i = 0; i < lot.length; i++) {
    const a = lot[i];
    const b = lot[(i + 1) % lot.length];
    const steps = 4;
    for (let s = 0; s < steps; s++) {
      const t = (s + 0.5) / steps;
      const px = a[0] + (b[0] - a[0]) * t;
      const py = a[1] + (b[1] - a[1]) * t;
      const nx = -(b[1] - a[1]);
      const ny = b[0] - a[0];
      const len = Math.hypot(nx, ny) || 1;
      bed.push([px + (nx / len) * h * 0.08, py + (ny / len) * h * 0.08]);
    }
  }
  bed.forEach(([px, py], index) => {
    if (px > roadX - 8) return;
    if (px > house.x - 2 && px < house.x + house.w + 2 && py > house.y - 2 && py < house.y + house.h + 2) return;
    if (Math.hypot(px - pool.cx, (py - pool.cy) * 1.6) < pool.rx * 0.85) return;
    const size = 4.6 + ((index * 17) % 5) * 0.55;
    plants.push(rosette(index, px, py, size, (index * 47) % 360));
  });
  for (let i = 0; i < 10; i++) {
    const a = (i / 10) * Math.PI * 2;
    const px = pool.cx + Math.cos(a) * (pool.rx + 5.5);
    const py = pool.cy + Math.sin(a) * (pool.ry + 3.2);
    plants.push(rosette(i + 1, px, py, 4.8 + (i % 3) * 0.7, i * 36));
  }
  for (let i = 0; i < 6; i++) {
    const a = (i / 6) * Math.PI * 2;
    const px = spa.x + spa.w / 2 + Math.cos(a) * (spa.w * 0.85);
    const py = spa.y + spa.h / 2 + Math.sin(a) * (spa.h * 0.7);
    plants.push(rosette(i + 2, px, py, 4.2, i * 50));
  }
  const roadMidY = y + h / 2;
  return `<defs><pattern id="bed-hatch" width="2.1" height="2.1" patternUnits="userSpaceOnUse" patternTransform="rotate(38)">
    <rect width="2.1" height="2.1" fill="#c6c6c6"/>
    <line x1="0" y1="0" x2="0" y2="2.1" stroke="#8d8d8d" stroke-width="0.55"/>
  </pattern></defs>
<rect x="${roadX.toFixed(2)}" y="${(y + 2).toFixed(2)}" width="${roadW.toFixed(2)}" height="${(h - 4).toFixed(2)}" fill="#efefef" stroke="#222" stroke-width="0.35"/>
<text data-kind="site" x="${(roadX + roadW / 2).toFixed(2)}" y="${roadMidY.toFixed(2)}" text-anchor="middle" font-size="3.4" font-weight="650" fill="#111" transform="rotate(-90 ${roadX + roadW / 2} ${roadMidY})">${esc(street)}</text>
<polygon points="${lotPoints}" fill="#f4f4f4" stroke="#111" stroke-width="0.4"/>
<polygon points="${lotPoints}" fill="url(#bed-hatch)" stroke="none" opacity="0.95"/>
<polygon points="${lot.map((p, i) => {
    const c = lot.reduce((s, q) => [s[0] + q[0], s[1] + q[1]], [0, 0]);
    const cx = c[0] / lot.length;
    const cy = c[1] / lot.length;
    return `${(cx + (p[0] - cx) * 0.82).toFixed(2)},${(cy + (p[1] - cy) * 0.72).toFixed(2)}`;
  }).join(" ")}" fill="#f7f7f7" stroke="none"/>
<ellipse cx="${pool.cx.toFixed(2)}" cy="${pool.cy.toFixed(2)}" rx="${(pool.rx + 6).toFixed(2)}" ry="${(pool.ry + 4).toFixed(2)}" fill="url(#bed-hatch)" stroke="#9a9a9a" stroke-width="0.3"/>
<rect x="${(spa.x - 3).toFixed(2)}" y="${(spa.y - 2.5).toFixed(2)}" width="${(spa.w + 6).toFixed(2)}" height="${(spa.h + 5).toFixed(2)}" rx="2.2" fill="url(#bed-hatch)" stroke="#9a9a9a" stroke-width="0.3"/>
${plants.join("")}
<ellipse cx="${pool.cx.toFixed(2)}" cy="${pool.cy.toFixed(2)}" rx="${pool.rx.toFixed(2)}" ry="${pool.ry.toFixed(2)}" fill="#b0b0b0" stroke="#222" stroke-width="0.45"/>
<text data-kind="site" x="${pool.cx.toFixed(2)}" y="${(pool.cy - 0.4).toFixed(2)}" text-anchor="middle" font-size="3.5" fill="#111">Swimming</text>
<text data-kind="site" x="${pool.cx.toFixed(2)}" y="${(pool.cy + 3.4).toFixed(2)}" text-anchor="middle" font-size="3.2" fill="#111">Pool</text>
<rect x="${spa.x.toFixed(2)}" y="${spa.y.toFixed(2)}" width="${spa.w.toFixed(2)}" height="${spa.h.toFixed(2)}" rx="1.6" fill="#a6a6a6" stroke="#222" stroke-width="0.4"/>
<text data-kind="site" x="${(spa.x + spa.w / 2).toFixed(2)}" y="${(spa.y + spa.h / 2 + 0.8).toFixed(2)}" text-anchor="middle" font-size="2.5" fill="#111">Spa</text>
<rect x="${(pool.cx + pool.rx + 6).toFixed(2)}" y="${(pool.cy - 2).toFixed(2)}" width="5" height="5" fill="none" stroke="#222" stroke-width="0.35"/>
<text data-kind="site" x="${(pool.cx + pool.rx + 13).toFixed(2)}" y="${(pool.cy + 1).toFixed(2)}" font-size="2.3" fill="#111">Outdoor Shower</text>
<polygon points="${drive.x},${drive.y} ${drive.x + drive.w},${drive.y + 1} ${drive.x + drive.w},${drive.y + drive.h} ${drive.x},${drive.y + drive.h - 2}" fill="#e4e4e4" stroke="#222" stroke-width="0.4"/>
<text data-kind="site" x="${(drive.x + drive.w / 2).toFixed(2)}" y="${(drive.y + drive.h / 2).toFixed(2)}" text-anchor="middle" font-size="2.6" fill="#111">Driveway</text>
<rect x="${house.x.toFixed(2)}" y="${house.y.toFixed(2)}" width="${house.w.toFixed(2)}" height="${house.h.toFixed(2)}" fill="#fff" stroke="#111" stroke-width="0.85"/>
<text data-kind="site" x="${(house.x + house.w / 2).toFixed(2)}" y="${(house.y + house.h / 2 + 1).toFixed(2)}" text-anchor="middle" font-size="3.6" fill="#111">Residence</text>
${dimension(x + 16, y + h * 0.38, x + 16, y + h * 0.88, "24.6 m")}
${dimension(x + w * 0.12, y + h + 4.2, x + w * 0.42, y + h + 4.2, "38.2 m")}`;
}

function areas(plan: Floorplan) {
  const internal = Math.round(
    plan.rooms.filter((room) => !outdoor(room) && !room.categories.includes("garage")).reduce((sum, room) => sum + room.area, 0),
  );
  const external = Math.round(plan.rooms.filter(outdoor).reduce((sum, room) => sum + room.area, 0));
  return { internal, external };
}

function stone2d(plan: Floorplan, W: number, H: number) {
  const { internal, external } = areas(plan);
  const planBox: Box = { x: 40, y: 50, w: 233, h: 173 };
  return `${addressBlock(plan, 16, 16)}
${stoneLogo(W - 54, 8)}
<g data-kind="floorplan">${drawPlan(plan, planBox, true, 3, { out: 0.2, inn: 0.12 })}</g>
<text data-kind="caption" x="${planBox.x + planBox.w / 2}" y="${planBox.y + planBox.h + 7}" text-anchor="middle" font-size="3.1" letter-spacing="1.1" fill="#333">GROUND FLOOR</text>
${siteGreen(298, 36, 96, 220, streetName(plan))}
<text x="16" y="250" font-size="5.1" font-weight="700" fill="#111">INTERNAL:</text>
<text x="68" y="250" font-size="5.1" font-weight="700" fill="#111">${internal} sqm</text>
<text x="16" y="258" font-size="5.1" font-weight="700" fill="#111">EXTERNAL:</text>
<text x="68" y="258" font-size="5.1" font-weight="700" fill="#111">${external} sqm</text>
${paragraph(16, 270, STONE_NOTE, 2.35, "#444", 100, 1.35)}
${tealNorth(W - 18, H - 20)}`;
}

function ausrealty(plan: Floorplan, W: number, H: number) {
  const { internal } = areas(plan);
  const siteY = 4;
  const siteH = 78;
  const captionY = siteY + siteH + 8;
  const planTop = captionY + 6;
  const planBottom = 268;
  const planBox: Box = { x: 6, y: planTop, w: W - 12, h: planBottom - planTop };
  return `${siteBw(6, siteY, W - 14, siteH, streetName(plan))}
<text data-kind="caption" x="${W / 2}" y="${captionY.toFixed(1)}" text-anchor="middle" font-size="3.6" font-weight="700">SITE PLAN (NOT TO SCALE)</text>
<g data-kind="floorplan">${drawPlan(plan, planBox, false, 1, { out: 0.2, inn: 0.15 })}</g>
<text data-kind="caption" x="${W / 2}" y="276" text-anchor="middle" font-size="3.6" font-weight="700">GROUND FLOOR</text>
${zNorth(14, 284)}
<text data-kind="site" x="${W - 12}" y="276" text-anchor="end" font-size="4.0" font-weight="700">Internal Area : ${internal} m²</text>
${paragraph(32, 284, AUS_NOTE, 1.7, "#555", 170, 1.1)}`;
}

const SHEET_MARGIN = 15;

export function stone3dFrame(_pngWidth: number, _pngHeight: number) {
  const W = 420;
  const H = 297;
  const spec = isabellaFractions();
  const x = W * spec.marginLeft;
  const y = H * spec.marginTop;
  const w = W * spec.planWidth;
  const h = H * (1 - spec.marginTop - spec.marginBottom);
  const arrowScale = 0.9;
  const northX = Math.min(W - 26, x + w + 32);
  const northY = y + h * 0.72;
  return {
    page: { w: W, h: H },
    margin: SHEET_MARGIN,
    arrowScale,
    image: { x, y, w, h },
    arrow: {
      x: northX,
      y: northY,
      left: northX - 7.6 * arrowScale,
      right: northX + 7.6 * arrowScale,
      top: northY - 16 * arrowScale,
      bottom: northY + 22 * arrowScale,
    },
    logo: { x: W - 54, y: 8, w: 36, h: 22 },
    title: { x: 16, y: 10, w: 150, h: 24 },
  };
}

function stone3d(plan: Floorplan, W: number, H: number, png?: Buffer) {
  const pngW = png && png.length > 24 ? png.readUInt32BE(16) : 1600;
  const pngH = png && png.length > 24 ? png.readUInt32BE(20) : 1000;
  const frame = stone3dFrame(pngW, pngH);
  const { x, y, w, h } = frame.image;
  const image = png
    ? `<image data-kind="plan" href="data:image/png;base64,${png.toString("base64")}" x="${x.toFixed(2)}" y="${y.toFixed(2)}" width="${w.toFixed(2)}" height="${h.toFixed(2)}" preserveAspectRatio="none"/>`
    : "";
  const planMid = x + w / 2;
  const noteY = y + h + 8;
  const note = STONE3D_LINES.map(
    (line, index) =>
      `<text data-kind="disclaimer" x="${planMid.toFixed(2)}" y="${(noteY + index * 5.1).toFixed(2)}" text-anchor="middle" font-family="Inter" font-size="4.35" font-weight="400" fill="#333333">${esc(line)}</text>`,
  ).join("\n");
  return `${addressBlock(plan, 16, 18)}
${stoneLogo(W - 54, 8)}
${image}
${compassNorth(frame.arrow.x, frame.arrow.y, frame.arrowScale)}
${note}`;
}

function clearPoint(pts: Pt[], fits: Fit[]): Pt {
  const box = boundsOf(pts);
  let best = {
    x: pts.reduce((s, p) => s + p.x, 0) / pts.length,
    y: pts.reduce((s, p) => s + p.y, 0) / pts.length,
  };
  let bestScore = -1;
  for (let y = box.y + 0.45; y <= box.y + box.h - 0.45; y += 0.28) {
    for (let x = box.x + 0.45; x <= box.x + box.w - 0.45; x += 0.28) {
      if (!pointInPoly({ x, y }, pts)) continue;
      const wall = Math.min(x - box.x, box.x + box.w - x, y - box.y, box.y + box.h - y);
      const furn = fits.reduce((gap, fit) => {
        const dx = Math.max(fit.x - x, 0, x - (fit.x + fit.w));
        const dy = Math.max(fit.y - y, 0, y - (fit.y + fit.d));
        return Math.min(gap, Math.hypot(dx, dy));
      }, 99);
      const score = Math.min(wall, furn);
      if (score > bestScore) {
        bestScore = score;
        best = { x, y };
      }
    }
  }
  return best;
}

function prism(
  iso: (x: number, y: number, z: number) => Pt,
  x: number,
  y: number,
  z: number,
  w: number,
  d: number,
  h: number,
  top: string,
  side: string,
) {
  const p = (dx: number, dy: number, dz: number) => iso(x + dx, y + dy, z + dz);
  const face = (pts: Pt[], fill: string) => `<polygon points="${poly(pts)}" fill="${fill}" stroke="#2a2a2a" stroke-width="0.25"/>`;
  return [
    face([p(0, d, 0), p(w, d, 0), p(w, d, h), p(0, d, h)], side),
    face([p(w, 0, 0), p(w, d, 0), p(w, d, h), p(w, 0, h)], side),
    face([p(0, 0, h), p(w, 0, h), p(w, d, h), p(0, d, h)], top),
  ].join("");
}

function ovalAt(
  iso: (x: number, y: number, z: number) => Pt,
  cx: number,
  cy: number,
  z: number,
  rx: number,
  ry: number,
  fill: string,
  stroke = "#333",
) {
  const pts: Pt[] = [];
  for (let i = 0; i < 18; i++) {
    const a = (i / 18) * Math.PI * 2;
    pts.push(iso(cx + Math.cos(a) * rx, cy + Math.sin(a) * ry, z));
  }
  return `<polygon points="${poly(pts)}" fill="${fill}" stroke="${stroke}" stroke-width="0.12"/>`;
}

function softShadow(
  iso: (x: number, y: number, z: number) => Pt,
  x: number,
  y: number,
  w: number,
  d: number,
) {
  const pts = [0, 1, 2, 3].map((i) => {
    const px = x + (i === 1 || i === 2 ? w : 0) + 0.08;
    const py = y + (i >= 2 ? d : 0) + 0.1;
    return iso(px, py, 0.02);
  });
  return `<polygon points="${poly(pts)}" fill="#000" opacity="0.2" filter="url(#softShadow)"/>`;
}

function plantAt(iso: (x: number, y: number, z: number) => Pt, x: number, y: number) {
  return `${softShadow(iso, x, y, 0.38, 0.38)}
${ovalAt(iso, x + 0.19, y + 0.28, 0.12, 0.12, 0.1, "#8d6a45", "#6d5236")}
${ovalAt(iso, x + 0.19, y + 0.16, 0.42, 0.16, 0.13, "#2f8a45", "#246b36")}
${ovalAt(iso, x + 0.08, y + 0.2, 0.5, 0.11, 0.09, "#3aaa55", "none")}
${ovalAt(iso, x + 0.3, y + 0.18, 0.48, 0.1, 0.08, "#247a3c", "none")}`;
}

function chairAt(iso: (x: number, y: number, z: number) => Pt, x: number, y: number, face: "n" | "s" | "e" | "w") {
  const seat = ovalAt(iso, x, y, 0.42, 0.16, 0.14, "#d9c7b0", "#8a7058");
  const back =
    face === "n"
      ? ovalAt(iso, x, y - 0.16, 0.62, 0.14, 0.05, "#8d6b4e", "#6d5238")
      : face === "s"
        ? ovalAt(iso, x, y + 0.16, 0.62, 0.14, 0.05, "#8d6b4e", "#6d5238")
        : face === "w"
          ? ovalAt(iso, x - 0.16, y, 0.62, 0.05, 0.14, "#8d6b4e", "#6d5238")
          : ovalAt(iso, x + 0.16, y, 0.62, 0.05, 0.14, "#8d6b4e", "#6d5238");
  return softShadow(iso, x - 0.18, y - 0.18, 0.36, 0.36) + seat + back;
}

function furnishRoom(
  room: Room,
  pts: Pt[],
  bounds: Floorplan["bounds"],
  iso: (x: number, y: number, z: number) => Pt,
) {
  const pieces = fittingsFor(room, pts);
  const box = boundsOf(pts);
  const parts: string[] = [];
  if (!room.categories.includes("bathroom") && !outdoor(room) && box.w > 2.4 && box.h > 2.2) {
    const px = box.x - bounds.minX + 1.15;
    const py = box.y - bounds.minY + box.h - 1.35;
    const hits = pieces.some((piece) => px < piece.x - bounds.minX + piece.w + 0.2 && px + 0.4 > piece.x - bounds.minX && py < piece.y - bounds.minY + piece.d + 0.2 && py + 0.45 > piece.y - bounds.minY);
    if (!hits) parts.push(plantAt(iso, px, py));
  }
  for (const piece of pieces) {
    const x = piece.x - bounds.minX;
    const y = piece.y - bounds.minY;
    const w = piece.w;
    const d = piece.d;
    if (piece.kind === "sofa") {
      parts.push(softShadow(iso, x - 0.15, y - 0.15, w + 1.3, d + 1.5));
      parts.push(prism(iso, x - 0.2, y - 0.15, 0.03, w + 1.15, d + 1.45, 0.02, "#6e6a66", "#5a5652"));
      parts.push(prism(iso, x, y, 0.08, w, d * 0.72, 0.38, "#b9b6b1", "#8e8b86"));
      parts.push(prism(iso, x, y, 0.46, w, 0.22, 0.28, "#c8c5c0", "#9a9691"));
      parts.push(prism(iso, x + w * 0.33, y + 0.22, 0.46, 0.03, d * 0.5, 0.22, "#9a9691", "#7d7a75"));
      parts.push(prism(iso, x + w * 0.66, y + 0.22, 0.46, 0.03, d * 0.5, 0.22, "#9a9691", "#7d7a75"));
      parts.push(prism(iso, x + w - 0.15, y + d * 0.55, 0.08, 0.85, 0.85, 0.32, "#b0ada8", "#8a8782"));
      parts.push(prism(iso, x + w * 0.35, y + d * 0.95, 0.08, 0.7, 0.48, 0.28, "#4a4038", "#3a322c"));
      parts.push(ovalAt(iso, x + w * 0.55, y + d * 1.15, 0.4, 0.08, 0.06, "#f2f2f2", "#999"));
    } else if (piece.kind === "table") {
      parts.push(softShadow(iso, x, y, w, d));
      parts.push(prism(iso, x, y, 0.28, w, d, 0.06, "#5c4030", "#3e2c20"));
    } else if (piece.kind === "dining") {
      parts.push(softShadow(iso, x - 0.15, y - 0.15, w + 0.3, d + 0.3));
      const seats: Array<["n" | "s" | "e" | "w", number, number]> = [
        ["n", 0.35, 0.12],
        ["n", 0.65, 0.12],
        ["s", 0.35, 0.88],
        ["s", 0.65, 0.88],
        ["w", 0.08, 0.5],
        ["e", 0.92, 0.5],
      ];
      for (const [face, fx, fy] of seats) parts.push(chairAt(iso, x + w * fx, y + d * fy, face));
      parts.push(prism(iso, x + w * 0.22, y + d * 0.22, 0.7, w * 0.56, d * 0.56, 0.05, "#f7f4ee", "#e4ded4"));
      parts.push(ovalAt(iso, x + w * 0.5, y + d * 0.5, 0.78, 0.06, 0.05, "#ffffff", "#ccc"));
    } else if (piece.kind === "bed") {
      parts.push(softShadow(iso, x - 0.08, y - 0.08, w + 0.5, d + 0.15));
      parts.push(prism(iso, x, y, 0.08, w, d, 0.22, "#c4a574", "#8d6b45"));
      parts.push(prism(iso, x + 0.06, y + 0.28, 0.3, w - 0.12, d - 0.36, 0.16, "#f3efe8", "#ddd4c8"));
      parts.push(prism(iso, x + 0.08, y + d * 0.42, 0.46, w - 0.16, d * 0.5, 0.08, "#4d5c73", "#3c485c"));
      parts.push(prism(iso, x + 0.1, y + 0.08, 0.48, w * 0.38, 0.28, 0.1, "#f7f4ef", "#e7e0d6"));
      parts.push(prism(iso, x + w * 0.52, y + 0.08, 0.48, w * 0.38, 0.28, 0.1, "#f7f4ef", "#e7e0d6"));
    } else if (piece.kind === "robe") {
      parts.push(softShadow(iso, x, y, w, d));
      parts.push(prism(iso, x, y, 0.08, w, d, 1.7, "#f3f0ea", "#d5cfc4"));
      parts.push(prism(iso, x + 0.06, y + 0.08, 1.55, w - 0.12, 0.04, 0.04, "#c4a574", "#8d6b45"));
    } else if (piece.kind === "bench") {
      parts.push(softShadow(iso, x, y, w, d));
      parts.push(prism(iso, x, y, 0.08, w, d * 0.45, 0.86, "#8d6a43", "#6d5234"));
      parts.push(prism(iso, x, y + d * 0.35, 0.9, w, d * 0.65, 0.05, "#f7f7f7", "#dedede"));
      const burnX = x + 0.28;
      const burnY = y + d * 0.55;
      for (const [dx, dy] of [
        [0.12, 0.1],
        [0.32, 0.1],
        [0.12, 0.28],
        [0.32, 0.28],
      ]) {
        parts.push(ovalAt(iso, burnX + dx, burnY + dy, 0.98, 0.07, 0.06, "#2a2a2a", "#111"));
      }
      parts.push(ovalAt(iso, x + w * 0.72, y + d * 0.62, 0.98, 0.16, 0.1, "#d5dde0", "#9aa7ab"));
      parts.push(ovalAt(iso, x + w * 0.72 + 0.28, y + d * 0.62, 0.98, 0.16, 0.1, "#d5dde0", "#9aa7ab"));
    } else if (piece.kind === "island") {
      parts.push(softShadow(iso, x, y, w, d));
      parts.push(prism(iso, x, y, 0.08, w, d, 0.86, "#8d6a43", "#6d5234"));
      parts.push(prism(iso, x, y, 0.94, w, d, 0.05, "#fbfbfb", "#e6e6e6"));
    } else if (piece.kind === "toilet") {
      parts.push(softShadow(iso, x, y, w, d));
      parts.push(prism(iso, x + w * 0.18, y, 0.2, w * 0.64, d * 0.28, 0.28, "#f7f7f7", "#e0e0e0"));
      parts.push(ovalAt(iso, x + w / 2, y + d * 0.62, 0.32, w * 0.32, d * 0.26, "#ffffff", "#c8c8c8"));
    } else if (piece.kind === "vanity") {
      parts.push(softShadow(iso, x, y, w, d));
      parts.push(prism(iso, x, y, 0.08, w, d, 0.82, "#f4f1ec", "#ddd6cc"));
      parts.push(ovalAt(iso, x + w / 2, y + d * 0.55, 0.92, w * 0.22, d * 0.28, "#d5e4e6", "#8fb0b4"));
      parts.push(ovalAt(iso, x + w / 2, y + d * 0.18, 0.96, 0.04, 0.04, "#c0c0c0", "#888"));
    } else if (piece.kind === "bath") {
      parts.push(softShadow(iso, x, y, w, d));
      parts.push(ovalAt(iso, x + w / 2, y + d / 2, 0.28, w * 0.46, d * 0.42, "#f7f7f7", "#cfcfcf"));
      parts.push(ovalAt(iso, x + w / 2, y + d / 2, 0.34, w * 0.34, d * 0.28, "#e7f2f4", "#b7d0d4"));
    } else if (piece.kind === "shower") {
      parts.push(prism(iso, x, y, 0.08, w, d, 0.04, "#d7ebee", "#b7d0d4"));
      parts.push(prism(iso, x, y, 0.12, 0.04, d, 1.5, "#e8eef0", "#c5d5d8"));
      parts.push(ovalAt(iso, x + w * 0.3, y + d * 0.3, 0.2, 0.08, 0.08, "#d0d0d0", "#999"));
    } else if (piece.kind === "chair") {
      parts.push(chairAt(iso, x + w / 2, y + d / 2, "s"));
    }
  }
  return parts.join("");
}
