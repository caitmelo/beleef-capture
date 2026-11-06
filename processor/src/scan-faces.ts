import { shoelace } from "./geometry.js";
import type { Pt } from "./types.js";

export type Seg = { x1: number; y1: number; x2: number; y2: number };

/**
 * Closed rooms inside one RoomPlan capture.
 * A whole floor arrives as a single CapturedRoom. Taking the bounding box of
 * every wall turns that floor into one rectangle. This walks the wall graph
 * and returns each enclosed face instead.
 */
export function roomFaces(walls: Seg[], tol = 0.32): Pt[][] {
  const canon: Pt[] = [];
  const indexOf = (p: Pt) => {
    for (let i = 0; i < canon.length; i++) {
      if (Math.hypot(canon[i].x - p.x, canon[i].y - p.y) <= tol) return i;
    }
    canon.push({ x: p.x, y: p.y });
    return canon.length - 1;
  };

  type Edge = { a: number; b: number };
  let edges: Edge[] = [];
  for (const wall of walls) {
    const a = indexOf({ x: wall.x1, y: wall.y1 });
    const b = indexOf({ x: wall.x2, y: wall.y2 });
    if (a !== b) edges.push({ a, b });
  }

  let grew = true;
  while (grew) {
    grew = false;
    const next: Edge[] = [];
    for (const edge of edges) {
      const a = canon[edge.a];
      const b = canon[edge.b];
      const dx = b.x - a.x;
      const dy = b.y - a.y;
      const len2 = dx * dx + dy * dy;
      let hit = -1;
      let hitT = 2;
      for (let i = 0; i < canon.length; i++) {
        if (i === edge.a || i === edge.b || len2 < 1e-8) continue;
        const t = ((canon[i].x - a.x) * dx + (canon[i].y - a.y) * dy) / len2;
        if (t <= 0.04 || t >= 0.96) continue;
        const px = a.x + dx * t;
        const py = a.y + dy * t;
        if (Math.hypot(canon[i].x - px, canon[i].y - py) <= tol && t < hitT) {
          hit = i;
          hitT = t;
        }
      }
      if (hit >= 0) {
        next.push({ a: edge.a, b: hit }, { a: hit, b: edge.b });
        grew = true;
      } else {
        next.push(edge);
      }
    }
    edges = next;
  }

  const unique = new Map<string, Edge>();
  for (const edge of edges) {
    const key = edge.a < edge.b ? `${edge.a}|${edge.b}` : `${edge.b}|${edge.a}`;
    if (!unique.has(key)) unique.set(key, edge.a < edge.b ? edge : { a: edge.b, b: edge.a });
  }
  const undirected = [...unique.values()];
  const adj: number[][] = canon.map(() => []);
  for (const edge of undirected) {
    adj[edge.a].push(edge.b);
    adj[edge.b].push(edge.a);
  }
  for (let i = 0; i < adj.length; i++) {
    const origin = canon[i];
    adj[i].sort(
      (u, v) =>
        Math.atan2(canon[u].y - origin.y, canon[u].x - origin.x) -
        Math.atan2(canon[v].y - origin.y, canon[v].x - origin.x),
    );
  }

  const used = new Set<string>();
  const faces: Pt[][] = [];
  const nextHop = (from: number, via: number) => {
    const list = adj[via];
    const at = list.indexOf(from);
    if (at < 0 || list.length === 0) return from;
    return list[(at - 1 + list.length) % list.length];
  };

  for (const edge of undirected) {
    for (const [startA, startB] of [
      [edge.a, edge.b],
      [edge.b, edge.a],
    ] as Array<[number, number]>) {
      const seed = `${startA}>${startB}`;
      if (used.has(seed)) continue;
      const ring: number[] = [];
      let u = startA;
      let v = startB;
      for (let guard = 0; guard < 80; guard++) {
        const key = `${u}>${v}`;
        if (used.has(key)) break;
        used.add(key);
        ring.push(u);
        const w = nextHop(u, v);
        u = v;
        v = w;
        if (u === startA && v === startB) break;
      }
      if (ring.length < 3) continue;
      const poly = ring.map((index) => ({ ...canon[index] }));
      const area = shoelace(poly);
      if (area > 1.2) faces.push(poly);
    }
  }
  return faces;
}

export function pointInRing(p: Pt, ring: Pt[]) {
  let inside = false;
  for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    const a = ring[i];
    const b = ring[j];
    const hit = a.y > p.y !== b.y > p.y && p.x < ((b.x - a.x) * (p.y - a.y)) / (b.y - a.y || 1e-9) + a.x;
    if (hit) inside = !inside;
  }
  return inside;
}
