import { describe, expect, it } from "vitest";
import { parseRoomPlan } from "../src/parse.js";

const PUBLIC_WALL = {
  identifier: "1786EBF8-1C92-486A-9B99-D6168FDF6052",
  dimensions: [2.6529655, 2.415, 0],
  transform: [
    -0.50751626, 0, 0.8616421, 0, 0, 1, 0, 0, 0.8616421, 0, 0.50751626, 0, -0.49793836, -0.16968237, -0.6089062, 1,
  ],
  category: { wall: {} },
  confidence: { high: {} },
};

describe("public RoomPlan wall", () => {
  it("parses the Stack Overflow wall and keeps its length", () => {
    const scan = parseRoomPlan({ walls: [PUBLIC_WALL] });
    expect(scan.walls).toHaveLength(1);
    expect(scan.walls[0].id).toBe(PUBLIC_WALL.identifier);
    expect(scan.walls[0].confidence).toBe("high");
    expect(scan.walls[0].length).toBeCloseTo(2.6529655, 4);
  });
});
