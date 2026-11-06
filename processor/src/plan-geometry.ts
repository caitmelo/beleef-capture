/** On-device plan rules. The Swift PlanGeometry type follows this file. */

export type GeoWall = {
  id: string;
  x1: number;
  y1: number;
  x2: number;
  y2: number;
  gap: boolean;
};

export type GeoRoom = {
  id: string;
  name: string;
  kind: string;
  floor: string;
  x: number;
  y: number;
  width: number;
  depth: number;
  confidence: number;
};

export type PlanIssue = { code: string; message: string };

export function round1(value: number): number {
  return Math.round(value * 10) / 10;
}

function angleDeg(dx: number, dy: number): number {
  return (Math.atan2(dy, dx) * 180) / Math.PI;
}

function wrap(degrees: number): number {
  let d = degrees;
  while (d > 180) d -= 360;
  while (d < -180) d += 360;
  return d;
}

function snapWall(wall: GeoWall): GeoWall {
  const dx = wall.x2 - wall.x1;
  const dy = wall.y2 - wall.y1;
  const length = Math.hypot(dx, dy);
  if (length < 0.05) {
    return { ...wall, x1: round1(wall.x1), y1: round1(wall.y1), x2: round1(wall.x2), y2: round1(wall.y2) };
  }
  const angle = angleDeg(dx, dy);
  const targets = [0, 90, -90, 180, -180];
  let best = targets[0];
  let bestAbs = Math.abs(wrap(angle - best));
  for (const target of targets) {
    const diff = Math.abs(wrap(angle - target));
    if (diff < bestAbs) {
      best = target;
      bestAbs = diff;
    }
  }
  if (bestAbs > 8) {
    return { ...wall, x1: round1(wall.x1), y1: round1(wall.y1), x2: round1(wall.x2), y2: round1(wall.y2) };
  }
  const rad = (best * Math.PI) / 180;
  return {
    ...wall,
    x1: round1(wall.x1),
    y1: round1(wall.y1),
    x2: round1(wall.x1 + Math.cos(rad) * length),
    y2: round1(wall.y1 + Math.sin(rad) * length),
  };
}

function alignParallels(walls: GeoWall[]): GeoWall[] {
  const next = walls.map((wall) => ({ ...wall }));
  for (let i = 0; i < next.length; i++) {
    for (let j = i + 1; j < next.length; j++) {
      const a = next[i];
      const b = next[j];
      const aHoriz = Math.abs(a.y1 - a.y2) < 0.02;
      const bHoriz = Math.abs(b.y1 - b.y2) < 0.02;
      const aVert = Math.abs(a.x1 - a.x2) < 0.02;
      const bVert = Math.abs(b.x1 - b.x2) < 0.02;
      if (aHoriz && bHoriz && Math.abs(a.y1 - b.y1) > 0 && Math.abs(a.y1 - b.y1) <= 0.12) {
        const y = round1((a.y1 + b.y1) / 2);
        next[i] = { ...a, y1: y, y2: y };
        next[j] = { ...b, y1: y, y2: y };
      }
      if (aVert && bVert && Math.abs(a.x1 - b.x1) > 0 && Math.abs(a.x1 - b.x1) <= 0.12) {
        const x = round1((a.x1 + b.x1) / 2);
        next[i] = { ...a, x1: x, x2: x };
        next[j] = { ...b, x1: x, x2: x };
      }
    }
  }
  return next;
}

function closeGaps(walls: GeoWall[]): GeoWall[] {
  const raw: { x: number; y: number }[] = [];
  for (const wall of walls) raw.push({ x: wall.x1, y: wall.y1 }, { x: wall.x2, y: wall.y2 });
  const canon = raw.map((point) => ({ ...point }));
  const used = new Set<number>();
  for (let i = 0; i < raw.length; i++) {
    if (used.has(i)) continue;
    const cluster = [i];
    for (let j = i + 1; j < raw.length; j++) {
      if (used.has(j)) continue;
      if (Math.hypot(raw[i].x - raw[j].x, raw[i].y - raw[j].y) <= 0.15) cluster.push(j);
    }
    if (cluster.length < 2) continue;
    const x = round1(cluster.reduce((sum, index) => sum + raw[index].x, 0) / cluster.length);
    const y = round1(cluster.reduce((sum, index) => sum + raw[index].y, 0) / cluster.length);
    for (const index of cluster) {
      canon[index] = { x, y };
      used.add(index);
    }
  }
  let cursor = 0;
  return walls.map((wall) => {
    const start = canon[cursor++];
    const end = canon[cursor++];
    return { ...wall, x1: start.x, y1: start.y, x2: end.x, y2: end.y };
  });
}

/** Snap walls within 8° of square, align near-parallel lines, and close gaps under 0.15 m. */
export function squareWalls(walls: GeoWall[]): GeoWall[] {
  return closeGaps(alignParallels(walls.map(snapWall)));
}

export function squareRooms(rooms: GeoRoom[]): GeoRoom[] {
  return rooms.map((room) => ({
    ...room,
    x: round1(room.x),
    y: round1(room.y),
    width: Math.max(0.6, round1(room.width)),
    depth: Math.max(0.6, round1(room.depth)),
  }));
}

function indoors(room: GeoRoom) {
  return !["outdoor", "deck", "patio", "balcony", "alfresco", "pool", "garage"].includes(room.kind);
}

function overlaps(a: GeoRoom, b: GeoRoom) {
  const ix = Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x);
  const iy = Math.min(a.y + a.depth, b.y + b.depth) - Math.max(a.y, b.y);
  return ix > 0.05 && iy > 0.05;
}

export function validatePlan(rooms: GeoRoom[], walls: GeoWall[], statedInternal?: number | null): PlanIssue[] {
  const found: PlanIssue[] = [];
  const inside = rooms.filter(indoors);
  for (let i = 0; i < inside.length; i++) {
    for (let j = i + 1; j < inside.length; j++) {
      if (inside[i].floor === inside[j].floor && overlaps(inside[i], inside[j])) {
        found.push({
          code: "overlap",
          message: `${inside[i].name || "A room"} overlaps ${inside[j].name || "another room"}.`,
        });
      }
    }
  }
  if (walls.some((wall) => wall.gap)) {
    found.push({ code: "open-wall", message: "A wall is open. Rescan that spot." });
  }
  const total = round1(inside.reduce((sum, room) => sum + room.width * room.depth, 0));
  if (statedInternal != null && Math.abs(statedInternal - total) > 0.5) {
    found.push({
      code: "area",
      message: `Internal area ${statedInternal.toFixed(1)} m² does not match the rooms (${total.toFixed(1)} m²).`,
    });
  }
  const seen = new Map<string, GeoRoom>();
  for (const room of rooms) {
    if (room.confidence < 0.7 && room.name) {
      found.push({ code: "confidence", message: `${room.name} is a weak read.` });
    }
    if (!room.name) continue;
    const key = `${room.floor}|${room.name.toLowerCase()}`;
    const other = seen.get(key);
    if (other) {
      found.push({ code: "label", message: `${room.name} is used twice on ${room.floor}.` });
      const dx = room.x + room.width / 2 - (other.x + other.width / 2);
      const dy = room.y + room.depth / 2 - (other.y + other.depth / 2);
      if (Math.hypot(dx, dy) < 0.4) {
        found.push({ code: "label-collision", message: `${room.name} sits on ${other.name}.` });
      }
    } else {
      seen.set(key, room);
    }
  }
  return found;
}

export function roomConfidence(objectCount: number, openWall: boolean): number {
  if (openWall) return 0.45;
  if (objectCount === 0) return 0.62;
  if (objectCount === 1) return 0.8;
  return 0.93;
}

export function kindForObjects(objects: string[], vision: string[] = []): string {
  const text = [...objects, ...vision].join(" ").toLowerCase();
  if (text.includes("bed")) return "bedroom";
  if (text.includes("toilet") || text.includes("bathtub") || text.includes("bath")) return "bathroom";
  if (text.includes("stove") || text.includes("oven") || text.includes("refrigerator") || text.includes("fridge") || text.includes("dishwasher")) return "kitchen";
  if (text.includes("washer") || text.includes("laundry")) return "laundry";
  if (text.includes("sofa") || text.includes("couch")) return "living";
  if (text.includes("table") || text.includes("dining")) return "dining";
  if (text.includes("stairs")) return "hall";
  return "room";
}

/** Largest bedroom is Bed 1. Names already set are left alone by the caller. */
export function australianBedNames(rooms: { kind: string; area: number; name: string }[]): string[] {
  const used = rooms
    .filter((room) => room.kind === "bedroom" && /^bed\s+\d+$/i.test(room.name))
    .map((room) => Number(room.name.split(/\s+/).pop()));
  let next = Math.max(0, ...used, 0) + 1;
  const names = rooms.map((room) => room.name);
  const open = rooms
    .map((room, index) => ({ room, index }))
    .filter((item) => item.room.kind === "bedroom" && !item.room.name)
    .sort((a, b) => b.room.area - a.room.area);
  for (const item of open) {
    names[item.index] = `Bed ${next}`;
    next += 1;
  }
  return names;
}
