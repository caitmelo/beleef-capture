import { leftNormal, norm, pointAlong, sub } from "./geometry.js";
import { roomPoints } from "./process.js";
import type { Floorplan, Opening, Pt, Wall } from "./types.js";

export type PlanTemplate = "beleef" | "ausrealty" | "stone";

export type FloorplanRenderOptions = {
  mode?: "screen" | "sheet";
  selectedId?: string | null;
  showFixtures?: "fixed" | "all" | "none";
  showFlags?: boolean;
  /** Ausrealty is black and white. Stone fills rooms in colour. */
  template?: PlanTemplate;
  /** Rotate the sheet so the north arrow points up the page. */
  northUp?: boolean;
};

export function sheetAspect(plan: Floorplan, northUp = false): "landscape" | "portrait" {
  const b = plan.bounds;
  const corners = [
    { x: b.minX, y: b.minY },
    { x: b.maxX, y: b.minY },
    { x: b.maxX, y: b.maxY },
    { x: b.minX, y: b.maxY },
  ];
  const turned = northUp ? corners.map((p) => rotateAbout(p, (b.minX + b.maxX) / 2, (b.minY + b.maxY) / 2, -plan.northClockwiseDeg)) : corners;
  const width = Math.max(...turned.map((p) => p.x)) - Math.min(...turned.map((p) => p.x));
  const depth = Math.max(...turned.map((p) => p.y)) - Math.min(...turned.map((p) => p.y));
  return width >= depth ? "landscape" : "portrait";
}

function rotateAbout(p: Pt, cx: number, cy: number, clockwiseDeg: number): Pt {
  const rad = (clockwiseDeg * Math.PI) / 180;
  const c = Math.cos(rad);
  const s = Math.sin(rad);
  const dx = p.x - cx;
  const dy = p.y - cy;
  return { x: cx + dx * c - dy * s, y: cy + dx * s + dy * c };
}

function esc(s: string) {
  return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
}

function fmt(n: number) {
  return n.toFixed(2);
}
function fmtArea(n: number) {
  return n.toFixed(1);
}

function poly(pts: Pt[]) {
  return pts.map((p) => `${p.x.toFixed(3)},${p.y.toFixed(3)}`).join(" ");
}

function wallIntervals(length: number, openings: Opening[]) {
  const cuts = openings
    .map((o) => [Math.max(0, o.offset), Math.min(length, o.offset + o.width)] as const)
    .filter((c) => c[1] - c[0] > 0.02)
    .sort((a, b) => a[0] - b[0]);
  const spans: [number, number][] = [];
  let cursor = 0;
  for (const [s, e] of cuts) {
    if (s > cursor + 0.01) spans.push([cursor, s]);
    cursor = Math.max(cursor, e);
  }
  if (length > cursor + 0.01) spans.push([cursor, length]);
  return spans;
}

function quad(a: Pt, b: Pt, thickness: number, extendStart: number, extendEnd: number): Pt[] {
  const d = norm(sub(b, a));
  const n = leftNormal(d);
  const a2 = { x: a.x - d.x * extendStart, y: a.y - d.y * extendStart };
  const b2 = { x: b.x + d.x * extendEnd, y: b.y + d.y * extendEnd };
  const ht = thickness / 2;
  return [
    { x: a2.x + n.x * ht, y: a2.y + n.y * ht },
    { x: b2.x + n.x * ht, y: b2.y + n.y * ht },
    { x: b2.x - n.x * ht, y: b2.y - n.y * ht },
    { x: a2.x - n.x * ht, y: a2.y - n.y * ht },
  ];
}

function cornerMap(plan: Floorplan) {
  return new Map(plan.corners.map((c) => [c.id, c]));
}

function roomPaint(template: PlanTemplate, categories: string[], selected: boolean) {
  if (selected) return template === "stone" ? "#efe2cf" : "#f3f3f3";
  if (template !== "stone") return "#fff";
  if (categories.includes("bedroom")) return "#f3e2d0";
  if (categories.includes("bathroom")) return "#d5e4ea";
  if (categories.includes("kitchen")) return "#f3ead2";
  if (categories.includes("livingRoom") || categories.includes("diningRoom")) return "#f7f1e6";
  return "#fbf7f2";
}

export function renderFloorplanSvg(plan: Floorplan, options: FloorplanRenderOptions = {}): string {
  const mode = options.mode ?? "screen";
  const template = options.template ?? "beleef";
  const showFixtures = options.showFixtures ?? "fixed";
  const wallFill = template === "stone" ? "#2c2825" : "#111";
  const by = cornerMap(plan);
  const b = plan.bounds;
  const pad = mode === "sheet" ? 0 : 1.35;
  const caption = mode === "sheet" ? 0 : 2.55;
  const minX = b.minX - pad;
  const minY = b.minY - pad - 0.15;
  const width = b.maxX - b.minX + pad * 2;
  const height = b.maxY - b.minY + pad * 2 + caption;

  const parts: string[] = [];
  const selected = options.selectedId;

  for (const room of plan.rooms) {
    const pts = roomPoints(plan, room);
    if (pts.length < 3) continue;
    const sel = selected === room.id ? "true" : "false";
    parts.push(
      `<g data-kind="room" data-id="${room.id}" data-selected="${sel}"><polygon points="${poly(pts)}" fill="${roomPaint(template, room.categories, selected === room.id)}" stroke="none"/></g>`,
    );
  }

  for (const wall of plan.walls) {
    const a = by.get(wall.a);
    const bpt = by.get(wall.b);
    if (!a || !bpt) continue;
    const openings = plan.openings.filter((o) => o.wallId === wall.id).sort((p, q) => p.offset - q.offset);
    const spans = wallIntervals(wall.length, openings);
    const extend = wall.thickness / 2;
    const sel = selected === wall.id;
    const chunks = spans.map((span, index) => {
      const p0 = pointAlong(a, bpt, span[0]);
      const p1 = pointAlong(a, bpt, span[1]);
      const extS = index === 0 ? extend : 0;
      const extE = index === spans.length - 1 ? extend : 0;
      return `<polygon points="${poly(quad(p0, p1, wall.thickness, extS, extE))}" fill="${wallFill}"/>`;
    });
    const hit0 = pointAlong(a, bpt, 0);
    const hit1 = pointAlong(a, bpt, wall.length);
    parts.push(
      `<g data-kind="wall" data-id="${wall.id}" data-selected="${sel ? "true" : "false"}">${chunks.join("")}<line x1="${hit0.x.toFixed(3)}" y1="${hit0.y.toFixed(3)}" x2="${hit1.x.toFixed(3)}" y2="${hit1.y.toFixed(3)}" stroke="transparent" stroke-width="0.42" stroke-linecap="round"/>${sel ? `<line x1="${hit0.x.toFixed(3)}" y1="${hit0.y.toFixed(3)}" x2="${hit1.x.toFixed(3)}" y2="${hit1.y.toFixed(3)}" stroke="#fff" stroke-width="0.035"/>` : ""}</g>`,
    );
    for (const opening of openings) parts.push(renderOpening(a, bpt, wall, opening, selected === opening.id));
  }

  for (const room of plan.rooms) parts.push(renderRoomLabel(plan, room));

  const fixtures = plan.fixtures.filter((f) => (showFixtures === "all" ? true : showFixtures === "fixed" ? f.fixed : false));
  for (const f of fixtures) parts.push(renderFixture(f, selected === f.id, showFixtures === "all"));

  if (options.showFlags) {
    for (const flag of plan.flags) parts.push(renderFlag(plan, flag.targetId, flag.kind));
  }

  parts.push(renderDimensions(plan));
  parts.push(renderNorth(b.maxX + 0.15, b.minY - 0.15, plan.northClockwiseDeg));
  parts.push(renderScaleBar(b.minX, b.maxY + 0.85));

  const captionY = b.maxY + 1.35;
  const brandName = template === "ausrealty" ? "AUSREALTY" : template === "stone" ? "STONE" : plan.meta.logoText || "Beleef";
  parts.push(renderCaption(plan, b.minX, captionY, b.maxX - b.minX, brandName, template));

  const cx = (b.minX + b.maxX) / 2;
  const cy = (b.minY + b.maxY) / 2;
  const northUp = Boolean(options.northUp) && Math.abs(plan.northClockwiseDeg) > 0.5;
  const spin = northUp ? -plan.northClockwiseDeg : 0;
  const box = northUp
    ? boundsOfPoints(
        [
          { x: minX, y: minY },
          { x: minX + width, y: minY },
          { x: minX + width, y: minY + height + 0.3 },
          { x: minX, y: minY + height + 0.3 },
        ].map((p) => rotateAbout(p, cx, cy, spin)),
      )
    : { minX, minY, maxX: minX + width, maxY: minY + height + 0.3 };
  const vb = `${box.minX.toFixed(3)} ${box.minY.toFixed(3)} ${(box.maxX - box.minX).toFixed(3)} ${(box.maxY - box.minY).toFixed(3)}`;
  const paper = template === "stone" ? "#fbf7f2" : "#fff";
  const body = parts.join("\n  ");
  const spun = northUp ? `<g transform="rotate(${spin.toFixed(2)} ${cx.toFixed(3)} ${cy.toFixed(3)})">${body}</g>` : body;
  const aspect = sheetAspect(plan, northUp);
  if (mode === "sheet") return renderSheet(plan, spun, vb, box.maxX - box.minX, box.maxY - box.minY, paper, template, aspect, northUp);

  return `<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" viewBox="${vb}" data-plan="screen" data-template="${template}" data-aspect="${aspect}" data-north-up="${northUp ? "true" : "false"}" font-family="Inter, Helvetica, Arial, sans-serif">
  <rect x="${box.minX.toFixed(3)}" y="${box.minY.toFixed(3)}" width="${(box.maxX - box.minX).toFixed(3)}" height="${(box.maxY - box.minY).toFixed(3)}" fill="${paper}"/>
  ${spun}
</svg>`;
}

function boundsOfPoints(pts: Pt[]) {
  return {
    minX: Math.min(...pts.map((p) => p.x)) - 0.35,
    minY: Math.min(...pts.map((p) => p.y)) - 0.35,
    maxX: Math.max(...pts.map((p) => p.x)) + 0.35,
    maxY: Math.max(...pts.map((p) => p.y)) + 0.35,
  };
}

function renderOpening(a: Pt, b: Pt, wall: Wall, opening: Opening, selected: boolean) {
  const d = norm(sub(b, a));
  const n = leftNormal(d);
  const s = opening.offset;
  const e = opening.offset + opening.width;
  const p0 = pointAlong(a, b, s);
  const p1 = pointAlong(a, b, e);
  const hingeT = opening.hinge === 0 ? s : e;
  const latchT = opening.hinge === 0 ? e : s;
  const hinge = pointAlong(a, b, hingeT);
  const latch = pointAlong(a, b, latchT);
  const leaf = {
    x: hinge.x + n.x * opening.side * opening.width,
    y: hinge.y + n.y * opening.side * opening.width,
  };
  const ht = wall.thickness / 2;
  const marks: string[] = [];
  if (opening.kind === "window") {
    for (const off of [-ht * 0.55, 0, ht * 0.55]) {
      const a1 = { x: p0.x + n.x * off, y: p0.y + n.y * off };
      const b1 = { x: p1.x + n.x * off, y: p1.y + n.y * off };
      marks.push(
        `<line x1="${a1.x.toFixed(3)}" y1="${a1.y.toFixed(3)}" x2="${b1.x.toFixed(3)}" y2="${b1.y.toFixed(3)}" stroke="#111" stroke-width="0.018"/>`,
      );
    }
  } else if (opening.kind === "door") {
    const v1 = sub(latch, hinge);
    const v2 = sub(leaf, hinge);
    const cross = v1.x * v2.y - v1.y * v2.x;
    const sweep = cross > 0 ? 1 : 0;
    marks.push(
      `<line x1="${hinge.x.toFixed(3)}" y1="${hinge.y.toFixed(3)}" x2="${leaf.x.toFixed(3)}" y2="${leaf.y.toFixed(3)}" stroke="#111" stroke-width="0.02"/>`,
      `<path d="M ${latch.x.toFixed(3)} ${latch.y.toFixed(3)} A ${opening.width.toFixed(3)} ${opening.width.toFixed(3)} 0 0 ${sweep} ${leaf.x.toFixed(3)} ${leaf.y.toFixed(3)}" fill="none" stroke="#111" stroke-width="0.018"/>`,
    );
  } else {
    const c0 = { x: p0.x, y: p0.y };
    const c1 = { x: p1.x, y: p1.y };
    marks.push(
      `<line x1="${c0.x.toFixed(3)}" y1="${c0.y.toFixed(3)}" x2="${c1.x.toFixed(3)}" y2="${c1.y.toFixed(3)}" stroke="#111" stroke-width="0.015" stroke-dasharray="0.08 0.06"/>`,
    );
  }
  const hit = pointAlong(a, b, (s + e) / 2);
  return `<g data-kind="opening" data-id="${opening.id}" data-selected="${selected ? "true" : "false"}">${marks.join("")}<circle cx="${hit.x.toFixed(3)}" cy="${hit.y.toFixed(3)}" r="0.18" fill="transparent"/></g>`;
}

function renderRoomLabel(plan: Floorplan, room: Floorplan["rooms"][number]) {
  const pts = roomPoints(plan, room);
  if (!pts.length) return "";
  let cx = 0;
  let cy = 0;
  for (const p of pts) {
    cx += p.x;
    cy += p.y;
  }
  cx /= pts.length;
  cy /= pts.length;
  const tight = Math.min(room.width, room.depth) < 1.75;
  const labels = tight ? room.labels.slice(0, 1) : room.labels;
  const longest = Math.max(1, ...labels.map((l) => l.length));
  const size = Math.max(0.16, Math.min(0.34, (room.width * 0.82) / (longest * 0.62)));
  const lines: string[] = [];
  let y = cy - ((labels.length - 1) * size * 1.15) / 2 - (tight ? 0 : size * 0.9);
  for (const label of labels) {
    lines.push(
      `<text x="${cx.toFixed(3)}" y="${y.toFixed(3)}" text-anchor="middle" font-size="${size.toFixed(3)}" font-weight="560" letter-spacing="0.04" fill="#111">${esc(label.toUpperCase())}</text>`,
    );
    y += size * 1.2;
  }
  if (!tight) {
    lines.push(
      `<text x="${cx.toFixed(3)}" y="${y.toFixed(3)}" text-anchor="middle" font-size="${(size * 0.72).toFixed(3)}" fill="#222">${fmt(room.width)} × ${fmt(room.depth)}</text>`,
    );
    y += size * 0.95;
    lines.push(
      `<text x="${cx.toFixed(3)}" y="${y.toFixed(3)}" text-anchor="middle" font-size="${(size * 0.72).toFixed(3)}" fill="#111">${fmtArea(room.area)} m²</text>`,
    );
  }
  return `<g data-kind="room-label" data-id="${room.id}" pointer-events="none">${lines.join("")}</g>`;
}

function renderFixture(f: Floorplan["fixtures"][number], selected: boolean, emphasize: boolean) {
  const c = Math.cos(f.rotation);
  const s = Math.sin(f.rotation);
  const hw = f.width / 2;
  const hd = f.depth / 2;
  const local = [
    { x: -hw, y: -hd },
    { x: hw, y: -hd },
    { x: hw, y: hd },
    { x: -hw, y: hd },
  ];
  const pts = local.map((p) => ({ x: f.x + p.x * c - p.y * s, y: f.y + p.x * s + p.y * c }));
  const stroke = selected ? "#111" : emphasize && f.stray ? "#111" : "#444";
  const extra =
    f.category === "toilet"
      ? `<circle cx="${f.x.toFixed(3)}" cy="${f.y.toFixed(3)}" r="${(Math.min(f.width, f.depth) * 0.28).toFixed(3)}" fill="none" stroke="${stroke}" stroke-width="0.02"/>`
      : f.category === "sink"
        ? `<circle cx="${f.x.toFixed(3)}" cy="${f.y.toFixed(3)}" r="${(Math.min(f.width, f.depth) * 0.32).toFixed(3)}" fill="none" stroke="${stroke}" stroke-width="0.02"/>`
        : "";
  return `<g data-kind="fixture" data-id="${f.id}" data-selected="${selected ? "true" : "false"}"><polygon points="${poly(pts)}" fill="${selected ? "#f7f7f7" : "none"}" stroke="${stroke}" stroke-width="0.02"/>${extra}</g>`;
}

function renderFlag(plan: Floorplan, targetId: string, kind: string) {
  const by = cornerMap(plan);
  let x = 0;
  let y = 0;
  if (kind === "wall" || kind === "opening") {
    const wall =
      kind === "wall"
        ? plan.walls.find((w) => w.id === targetId)
        : plan.walls.find((w) => w.id === plan.openings.find((o) => o.id === targetId)?.wallId);
    if (!wall) return "";
    const a = by.get(wall.a);
    const b = by.get(wall.b);
    if (!a || !b) return "";
    if (kind === "opening") {
      const o = plan.openings.find((op) => op.id === targetId);
      if (!o) return "";
      const p = pointAlong(a, b, o.offset + o.width / 2);
      x = p.x;
      y = p.y;
    } else {
      x = (a.x + b.x) / 2;
      y = (a.y + b.y) / 2;
    }
  } else if (kind === "fixture") {
    const f = plan.fixtures.find((item) => item.id === targetId);
    if (!f) return "";
    x = f.x;
    y = f.y;
  } else return "";
  const r = 0.16;
  return `<path data-kind="flag" data-id="${targetId}" d="M ${x} ${y - r} L ${x + r} ${y} L ${x} ${y + r} L ${x - r} ${y} Z" fill="#111"/>`;
}

function renderDimensions(plan: Floorplan) {
  const b = plan.bounds;
  const y = b.minY - 0.55;
  const x = b.minX - 0.7;
  const w = b.maxX - b.minX;
  const d = b.maxY - b.minY;
  return `<g data-kind="dimensions" pointer-events="none" fill="#111" stroke="#111" stroke-width="0.015">
    <line x1="${b.minX.toFixed(3)}" y1="${(b.minY - 0.2).toFixed(3)}" x2="${b.minX.toFixed(3)}" y2="${(y - 0.12).toFixed(3)}"/>
    <line x1="${b.maxX.toFixed(3)}" y1="${(b.minY - 0.2).toFixed(3)}" x2="${b.maxX.toFixed(3)}" y2="${(y - 0.12).toFixed(3)}"/>
    <line x1="${b.minX.toFixed(3)}" y1="${y.toFixed(3)}" x2="${b.maxX.toFixed(3)}" y2="${y.toFixed(3)}"/>
    <text x="${((b.minX + b.maxX) / 2).toFixed(3)}" y="${(y - 0.12).toFixed(3)}" text-anchor="middle" font-size="0.22" stroke="none">${fmt(w)}</text>
    <line x1="${(b.minX - 0.2).toFixed(3)}" y1="${b.minY.toFixed(3)}" x2="${(x - 0.12).toFixed(3)}" y2="${b.minY.toFixed(3)}"/>
    <line x1="${(b.minX - 0.2).toFixed(3)}" y1="${b.maxY.toFixed(3)}" x2="${(x - 0.12).toFixed(3)}" y2="${b.maxY.toFixed(3)}"/>
    <line x1="${x.toFixed(3)}" y1="${b.minY.toFixed(3)}" x2="${x.toFixed(3)}" y2="${b.maxY.toFixed(3)}"/>
    <text x="${(x - 0.12).toFixed(3)}" y="${((b.minY + b.maxY) / 2).toFixed(3)}" text-anchor="middle" font-size="0.22" stroke="none" transform="rotate(-90 ${(x - 0.12).toFixed(3)} ${((b.minY + b.maxY) / 2).toFixed(3)})">${fmt(d)}</text>
  </g>`;
}

function renderNorth(x: number, y: number, clockwiseDeg: number) {
  return `<g data-kind="north" transform="translate(${x.toFixed(3)} ${y.toFixed(3)}) rotate(${clockwiseDeg.toFixed(2)})" pointer-events="none">
    <circle r="0.34" fill="none" stroke="#111" stroke-width="0.02"/>
    <polygon points="0,-0.46 0.09,-0.05 0,0.08 -0.09,-0.05" fill="#111"/>
    <text y="-0.52" text-anchor="middle" font-size="0.2" font-weight="600" fill="#111">N</text>
  </g>`;
}

function renderScaleBar(x: number, y: number) {
  return `<g data-kind="scale" pointer-events="none" fill="#111" stroke="#111">
    <rect x="${x.toFixed(3)}" y="${y.toFixed(3)}" width="2" height="0.08" fill="#111"/>
    <rect x="${(x + 2).toFixed(3)}" y="${y.toFixed(3)}" width="2" height="0.08" fill="#fff" stroke="#111" stroke-width="0.015"/>
    <text x="${x.toFixed(3)}" y="${(y + 0.32).toFixed(3)}" font-size="0.16" stroke="none">0</text>
    <text x="${(x + 2).toFixed(3)}" y="${(y + 0.32).toFixed(3)}" font-size="0.16" stroke="none" text-anchor="middle">2</text>
    <text x="${(x + 4).toFixed(3)}" y="${(y + 0.32).toFixed(3)}" font-size="0.16" stroke="none" text-anchor="end">4 m</text>
  </g>`;
}

function renderCaption(plan: Floorplan, x: number, y: number, width: number, brand: string, template: PlanTemplate) {
  const area = fmtArea(plan.summary.internalArea);
  const beds = `${plan.summary.beds} bed · ${plan.summary.baths} bath`;
  const ink = template === "stone" ? "#2c2825" : "#111";
  const font = template === "ausrealty" ? "Inter, Helvetica, Arial, sans-serif" : "Noto Serif, Times New Roman, serif";
  const rule = template === "stone" ? `<line x1="${x.toFixed(3)}" y1="${(y + 1.22).toFixed(3)}" x2="${(x + 3.15).toFixed(3)}" y2="${(y + 1.22).toFixed(3)}" stroke="#b08d57" stroke-width="0.045"/>` : "";
  return `<g data-slot="branding" data-template="${template}" pointer-events="none">
    <rect x="${x.toFixed(3)}" y="${y.toFixed(3)}" width="3.15" height="1.15" fill="none" stroke="${ink}" stroke-width="0.02"/>
    ${rule}
    <text x="${(x + 1.575).toFixed(3)}" y="${(y + 0.74).toFixed(3)}" text-anchor="middle" font-family="${font}" font-size="${template === "ausrealty" ? "0.32" : "0.48"}" letter-spacing="${template === "ausrealty" ? "0.14" : "0.06"}" fill="${ink}">${esc(brand.toUpperCase())}</text>
    <text x="${(x + 3.4).toFixed(3)}" y="${(y + 0.38).toFixed(3)}" font-size="0.28" font-weight="600" fill="${ink}">${esc(plan.meta.addressLine1)}</text>
    <text x="${(x + 3.4).toFixed(3)}" y="${(y + 0.72).toFixed(3)}" font-size="0.22" fill="${ink}">${esc(plan.meta.addressLine2)}</text>
    <text x="${(x + 3.4).toFixed(3)}" y="${(y + 1.08).toFixed(3)}" font-size="0.2" fill="${ink}">${area} m² internal · ${beds}</text>
    <text x="${(x + width).toFixed(3)}" y="${(y + 0.38).toFixed(3)}" text-anchor="end" font-size="0.2" letter-spacing="0.08" fill="${ink}">FLOOR PLAN</text>
    <text x="${(x + width).toFixed(3)}" y="${(y + 0.7).toFixed(3)}" text-anchor="end" font-size="0.16" fill="${ink}">${esc(plan.meta.disclaimer ?? "")}</text>
  </g>`;
}

function renderSheet(plan: Floorplan, inner: string, viewBox: string, width: number, height: number, paper: string, template: PlanTemplate, aspect: "landscape" | "portrait", northUp: boolean) {
  const pageW = aspect === "landscape" ? "420mm" : "297mm";
  const pageH = aspect === "landscape" ? "297mm" : "420mm";
  void plan;
  return `<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" viewBox="${viewBox}" width="${pageW}" height="${pageH}" data-template="${template}" data-aspect="${aspect}" data-north-up="${northUp ? "true" : "false"}" font-family="Inter, Helvetica, Arial, sans-serif">
  <rect x="${viewBox.split(" ")[0]}" y="${viewBox.split(" ")[1]}" width="${width.toFixed(3)}" height="${height.toFixed(3)}" fill="${paper}"/>
  ${inner}
</svg>`;
}
