import { leftNormal, norm, pointAlong, sub, triangulate } from "./geometry.js";
import { roomPoints } from "./process.js";
import type { Floorplan, Pt } from "./types.js";

export type MeshBuffer = {
  name: string;
  positions: number[];
  normals: number[];
  indices: number[];
  color: [number, number, number];
};

function pushQuad(mesh: MeshBuffer, pts: Pt[], y0: number, y1: number) {
  // pts: 4 corners of the footprint, CCW-ish
  const base = mesh.positions.length / 3;
  const pairs: [Pt, Pt, number, number][] = [];
  for (let i = 0; i < 4; i++) {
    const a = pts[i];
    const b = pts[(i + 1) % 4];
    const d = norm(sub(b, a));
    const n = leftNormal(d);
    const start = mesh.positions.length / 3;
    for (const p of [a, b]) {
      mesh.positions.push(p.x, y0, p.y, p.x, y1, p.y);
      mesh.normals.push(n.x, 0, n.y, n.x, 0, n.y);
    }
    mesh.indices.push(start, start + 1, start + 2, start + 2, start + 1, start + 3);
    void pairs;
  }
  // top
  const top = mesh.positions.length / 3;
  for (const p of pts) {
    mesh.positions.push(p.x, y1, p.y);
    mesh.normals.push(0, 1, 0);
  }
  mesh.indices.push(top, top + 1, top + 2, top, top + 2, top + 3);
  void base;
}

function box(mesh: MeshBuffer, cx: number, cy: number, cz: number, sx: number, sy: number, sz: number, yaw: number) {
  const hx = sx / 2;
  const hy = sy / 2;
  const hz = sz / 2;
  const c = Math.cos(yaw);
  const s = Math.sin(yaw);
  const corners: Pt[] = [
    { x: -hx, y: -hz },
    { x: hx, y: -hz },
    { x: hx, y: hz },
    { x: -hx, y: hz },
  ].map((p) => ({ x: cx + p.x * c - p.y * s, y: cz + p.x * s + p.y * c }));
  pushQuad(mesh, corners, cy - hy, cy + hy);
}

function stoneFloor(categories: string[]): [number, number, number] {
  if (categories.includes("bedroom")) return [0.95, 0.86, 0.76];
  if (categories.includes("bathroom")) return [0.78, 0.87, 0.9];
  if (categories.includes("kitchen")) return [0.93, 0.88, 0.74];
  if (categories.includes("livingRoom") || categories.includes("diningRoom")) return [0.96, 0.93, 0.88];
  return [0.98, 0.96, 0.93];
}

export function meshesFromPlan(plan: Floorplan, options?: { stone?: boolean }): MeshBuffer[] {
  const stone = Boolean(options?.stone);
  const walls: MeshBuffer = { name: "walls", positions: [], normals: [], indices: [], color: stone ? [0.17, 0.15, 0.13] : [1, 1, 1] };
  const floors: MeshBuffer = { name: "floors", positions: [], normals: [], indices: [], color: [0.93, 0.93, 0.93] };
  const glass: MeshBuffer = { name: "glass", positions: [], normals: [], indices: [], color: stone ? [0.55, 0.72, 0.78] : [0.12, 0.12, 0.12] };
  const doors: MeshBuffer = { name: "doors", positions: [], normals: [], indices: [], color: stone ? [0.45, 0.3, 0.2] : [0.82, 0.82, 0.82] };
  const fixtures: MeshBuffer = { name: "fixtures", positions: [], normals: [], indices: [], color: stone ? [0.62, 0.5, 0.38] : [0.75, 0.75, 0.75] };
  const ground: MeshBuffer = { name: "ground", positions: [], normals: [], indices: [], color: stone ? [0.9, 0.86, 0.78] : [0.9, 0.9, 0.9] };
  const roomFloors: MeshBuffer[] = [];
  const by = new Map(plan.corners.map((c) => [c.id, c]));

  const b = plan.bounds;
  const pad = 1.4;
  box(ground, (b.minX + b.maxX) / 2, -0.02, (b.minY + b.maxY) / 2, b.maxX - b.minX + pad * 2, 0.04, b.maxY - b.minY + pad * 2, 0);

  for (const room of plan.rooms) {
    const pts = roomPoints(plan, room);
    const tris = triangulate(pts);
    const target = stone
      ? { name: `floor-${room.id}`, positions: [] as number[], normals: [] as number[], indices: [] as number[], color: stoneFloor(room.categories) }
      : floors;
    for (let i = 0; i < tris.length; i += 3) {
      const tri = [pts[tris[i]], pts[tris[i + 1]], pts[tris[i + 2]]];
      const start = target.positions.length / 3;
      for (const p of tri) {
        target.positions.push(p.x, 0.025, p.y);
        target.normals.push(0, 1, 0);
      }
      target.indices.push(start, start + 1, start + 2);
    }
    if (stone && target !== floors && target.indices.length) roomFloors.push(target);
  }

  for (const wall of plan.walls) {
    const a = by.get(wall.a);
    const bp = by.get(wall.b);
    if (!a || !bp) continue;
    const openings = plan.openings.filter((o) => o.wallId === wall.id).sort((p, q) => p.offset - q.offset);
    const cuts: [number, number][] = [[0, wall.length]];
    const solids: [number, number][] = [];
    let cursor = 0;
    const spans = openings.map((o) => [o.offset, o.offset + o.width] as [number, number]);
    for (const [s, e] of spans) {
      if (s > cursor) solids.push([cursor, s]);
      cursor = Math.max(cursor, e);
    }
    if (cursor < wall.length) solids.push([cursor, wall.length]);
    void cuts;
    const d = norm(sub(bp, a));
    const yaw = Math.atan2(d.y, d.x);
    const base = 0.02;
    const top = wall.height;
    for (const [s, e] of solids) {
      const mid = pointAlong(a, bp, (s + e) / 2);
      box(walls, mid.x, (base + top) / 2, mid.y, e - s, top - base, wall.thickness, yaw);
    }
    for (const opening of openings) {
      const mid = pointAlong(a, bp, opening.offset + opening.width / 2);
      const sill = opening.kind === "window" ? opening.sill : 0;
      const head = Math.min(top - 0.05, sill + opening.height);
      if (sill > base + 0.05) {
        box(walls, mid.x, (base + sill) / 2, mid.y, opening.width, sill - base, wall.thickness, yaw);
      }
      if (top - head > 0.05) {
        box(walls, mid.x, (head + top) / 2, mid.y, opening.width, top - head, wall.thickness, yaw);
      }
      if (opening.kind === "window") {
        box(glass, mid.x, sill + opening.height / 2, mid.y, opening.width * 0.92, opening.height * 0.88, 0.02, yaw);
      } else if (opening.kind === "door") {
        const n = leftNormal(d);
        const hingeShift = (opening.hinge === 0 ? -1 : 1) * (opening.width / 2 - 0.03);
        const hx = mid.x + d.x * hingeShift;
        const hy = mid.y + d.y * hingeShift;
        const swing = Math.atan2(n.y * opening.side, n.x * opening.side);
        const ajar = swing;
        // Door slab swung about 70° from the wall toward `side`.
        const wallYaw = yaw;
        const doorYaw = wallYaw + opening.side * (70 * Math.PI) / 180 * (opening.hinge === 0 ? 1 : -1);
        const leaf = opening.width * 0.96;
        const ox = hx + Math.cos(doorYaw) * (leaf / 2) * (opening.hinge === 0 ? 1 : -1);
        const oz = hy + Math.sin(doorYaw) * (leaf / 2) * (opening.hinge === 0 ? 1 : -1);
        box(doors, ox, opening.height / 2, oz, leaf, opening.height * 0.96, 0.04, doorYaw);
        void ajar;
      }
    }
  }

  for (const f of plan.fixtures) {
    box(fixtures, f.x, f.height / 2, f.y, f.width, f.height, f.depth, f.rotation);
  }

  return [ground, ...(stone ? roomFloors : [floors]), walls, doors, glass, fixtures].filter((m) => m.indices.length);
}
