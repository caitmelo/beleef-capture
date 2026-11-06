import { describe, expect, it } from "vitest";
import {
  australianBedNames,
  kindForObjects,
  roomConfidence,
  round1,
  squareRooms,
  squareWalls,
  validatePlan,
  type GeoRoom,
  type GeoWall,
} from "../src/plan-geometry.js";

function room(partial: Partial<GeoRoom> & Pick<GeoRoom, "id">): GeoRoom {
  return {
    name: "Living",
    kind: "living",
    floor: "Ground floor",
    x: 0,
    y: 0,
    width: 3,
    depth: 3,
    confidence: 0.93,
    ...partial,
  };
}

describe("plan geometry", () => {
  it("squares a wall within 8 degrees and leaves a 20 degree wall diagonal", () => {
    const slanted = squareWalls([{ id: "near", x1: 0, y1: 0, x2: 4, y2: Math.tan((4 * Math.PI) / 180) * 4, gap: false }]);
    expect(slanted[0].y2).toBe(0);
    expect(slanted[0].x2).toBe(4);
    const diagonal = squareWalls([{ id: "far", x1: 0, y1: 0, x2: 2, y2: Math.tan((20 * Math.PI) / 180) * 2, gap: false }]);
    expect(diagonal[0].y2).toBeGreaterThan(0.5);
  });

  it("aligns near-parallel walls and closes a 0.1 m gap", () => {
    const parallel = squareWalls([
      { id: "a", x1: 0, y1: 0, x2: 3, y2: 0, gap: false },
      { id: "b", x1: 0, y1: 0.08, x2: 3, y2: 0.08, gap: false },
    ]);
    expect(parallel[0].y1).toBe(parallel[1].y1);
    const gapped = squareWalls([
      { id: "a", x1: 0, y1: 0, x2: 2, y2: 0, gap: false },
      { id: "b", x1: 2.1, y1: 0, x2: 2.1, y2: 2, gap: true },
    ]);
    expect(Math.hypot(gapped[0].x2 - gapped[1].x1, gapped[0].y2 - gapped[1].y1)).toBeLessThan(0.001);
  });

  it("rounds room size to 0.1 m", () => {
    expect(round1(3.14)).toBe(3.1);
    expect(round1(3.16)).toBe(3.2);
    const [squared] = squareRooms([room({ id: "a", width: 3.14, depth: 2.26 })]);
    expect(squared.width).toBe(3.1);
    expect(squared.depth).toBe(2.3);
  });

  it("flags overlap, an open wall, a bad area, a repeated label, and a weak room", () => {
    const rooms = [
      room({ id: "a", name: "Living", x: 0, y: 0, width: 3, depth: 3 }),
      room({ id: "b", name: "Living", x: 1, y: 1, width: 3, depth: 3 }),
      room({ id: "c", name: "Bed 2", x: 10, y: 10, width: 3, depth: 3, confidence: 0.45, kind: "bedroom" }),
    ];
    const walls: GeoWall[] = [{ id: "s", x1: 0, y1: 0, x2: 3, y2: 0, gap: true }];
    const issues = validatePlan(rooms, walls, 100);
    expect(issues.map((issue) => issue.code)).toEqual(expect.arrayContaining(["overlap", "open-wall", "area", "label", "confidence"]));
  });

  it("classifies a bed photo as a bedroom and numbers the largest Bed 1", () => {
    expect(kindForObjects(["bed"], ["bedroom"])).toBe("bedroom");
    expect(kindForObjects(["stove", "sink"])).toBe("kitchen");
    expect(roomConfidence(0, true)).toBe(0.45);
    expect(roomConfidence(2, false)).toBe(0.93);
    const names = australianBedNames([
      { kind: "bedroom", area: 10, name: "" },
      { kind: "bedroom", area: 14, name: "" },
      { kind: "living", area: 20, name: "" },
    ]);
    expect(names).toEqual(["Bed 2", "Bed 1", ""]);
  });
});
