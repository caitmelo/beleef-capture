import { describe, expect, it } from "vitest";
import { northClockwiseFromPageUp } from "../src/geometry.js";

describe("north arrow", () => {
  it("follows the page-up bearing after unrotation", () => {
    expect(northClockwiseFromPageUp(0, 0)).toBe(0);
    expect(northClockwiseFromPageUp(20, 0)).toBeCloseTo(-20, 5);
    expect(northClockwiseFromPageUp(20, 20)).toBeCloseTo(0, 5);
  });
});
