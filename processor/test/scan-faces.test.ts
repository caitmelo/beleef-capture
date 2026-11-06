import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { roomFaces, type Seg } from "../src/scan-faces.js";

describe("room faces from one captured floor", () => {
  it("splits two rooms that share a wall instead of one bounding box", () => {
    const walls: Seg[] = [
      { x1: 0, y1: 0, x2: 10, y2: 0 },
      { x1: 10, y1: 0, x2: 10, y2: 6 },
      { x1: 10, y1: 6, x2: 0, y2: 6 },
      { x1: 0, y1: 6, x2: 0, y2: 0 },
      { x1: 4, y1: 0, x2: 4, y2: 6 },
    ];
    const faces = roomFaces(walls);
    expect(faces).toHaveLength(2);
    const areas = faces.map((ring) => Math.abs(ring.reduce((s, p, i) => {
      const q = ring[(i + 1) % ring.length];
      return s + p.x * q.y - q.x * p.y;
    }, 0) / 2)).sort((a, b) => a - b);
    expect(areas[0]).toBeCloseTo(24, 0);
    expect(areas[1]).toBeCloseTo(36, 0);
  });

  it("recovers every marketing-house room from the wall graph of one scan", () => {
    const fixture = JSON.parse(readFileSync(new URL("../fixtures/marketing-house.json", import.meta.url), "utf8")) as {
      rooms: { label: string; ring: { x: number; y: number }[] }[];
    };
    const walls: Seg[] = [];
    const seen = new Set<string>();
    for (const room of fixture.rooms) {
      for (let i = 0; i < room.ring.length; i++) {
        const a = room.ring[i];
        const b = room.ring[(i + 1) % room.ring.length];
        const key = [a.x, a.y, b.x, b.y].map((n) => n.toFixed(2)).sort().join("|");
        if (seen.has(key)) continue;
        seen.add(key);
        walls.push({ x1: a.x, y1: a.y, x2: b.x, y2: b.y });
      }
    }
    const faces = roomFaces(walls, 0.2);
    expect(faces.length).toBe(fixture.rooms.length);
  });
});
