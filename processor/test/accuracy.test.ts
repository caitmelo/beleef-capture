import { describe, expect, it } from "vitest";
import { pointInPoly } from "../src/geometry.js";
import { processScan, roomPoints } from "../src/process.js";
import { renderFloorplanSvg } from "../src/render-floorplan.js";
import { buildSample } from "../src/sample.js";
import { gltfFromPlan } from "../src/gltf.js";

describe("Cremorne sample accuracy", () => {
  const sample = buildSample(42);
  const plan = processScan(sample.structure, sample.meta);

  it("drops the stray fragment and keeps a confident plan", () => {
    expect(plan.processing.droppedWallIds).toContain(sample.truth.fragmentId);
    expect(plan.summary.confidence).toBeGreaterThanOrEqual(0.9);
    expect(plan.summary.maxWallLengthError).toBeLessThanOrEqual(0.02);
    expect(plan.summary.dimensionCheck).toBe("pass");
    expect(plan.summary.beds).toBe(3);
    expect(plan.summary.baths).toBe(2);
  });

  it("matches input wall lengths within 2%", () => {
    for (const wall of plan.walls) {
      for (const src of wall.sources) {
        if (src.length < 0.4) continue;
        expect(Math.abs(wall.length - src.length) / src.length).toBeLessThanOrEqual(0.02);
      }
    }
  });

  it("matches room areas, widths, and the footprint within 2%", () => {
    const within = (actual: number, expected: number) => {
      expect(Math.abs(actual - expected) / expected).toBeLessThanOrEqual(0.02);
    };
    for (const truth of sample.truth.rooms) {
      const cx = (truth.x0 + truth.x1) / 2;
      const cy = (truth.y0 + truth.y1) / 2;
      const room = plan.rooms.find((r) => pointInPoly({ x: cx, y: cy }, roomPoints(plan, r)));
      expect(room, truth.id).toBeTruthy();
      within(room!.area, truth.area);
      const sideA = Math.max(room!.width, room!.depth);
      const sideB = Math.min(room!.width, room!.depth);
      const expA = Math.max(truth.width, truth.depth);
      const expB = Math.min(truth.width, truth.depth);
      within(sideA, expA);
      within(sideB, expB);
    }
    within(plan.summary.internalArea, sample.truth.totalArea);
    const spanX = plan.bounds.maxX - plan.bounds.minX;
    const spanY = plan.bounds.maxY - plan.bounds.minY;
    within(Math.max(spanX, spanY), Math.max(sample.truth.width, sample.truth.depth));
    within(Math.min(spanX, spanY), Math.min(sample.truth.width, sample.truth.depth));
  });

  it("labels rooms the way a Beleef listing would", () => {
    const labels = plan.rooms.map((r) => r.labels.join(" / "));
    expect(labels.some((l) => l.includes("Living") && l.includes("Dining"))).toBe(true);
    expect(labels).toContain("Kitchen");
    expect(labels).toContain("Laundry");
    expect(labels).toContain("Bath");
    expect(labels).toContain("Ens");
    expect(labels).toContain("Hall");
    expect(labels).toContain("WIR");
    expect(labels.filter((l) => l.startsWith("Bed"))).toEqual(expect.arrayContaining(["Bed 1", "Bed 2", "Bed 3"]));
  });

  it("flags the medium wall, the low window, and the stray chair", () => {
    expect(plan.flags.some((f) => f.kind === "wall")).toBe(true);
    expect(plan.flags.some((f) => f.kind === "opening")).toBe(true);
    expect(plan.flags.some((f) => f.kind === "fixture")).toBe(true);
  });

  it("draws a branded plan with a north arrow", () => {
    const svg = renderFloorplanSvg(plan, { showFixtures: "fixed", showFlags: true });
    expect(svg).toContain("BELEEF");
    expect(svg).toContain("BED 1");
    expect(svg).toContain('data-kind="north"');
    expect(plan.northClockwiseDeg).toBe(14);
    const gltf = JSON.parse(gltfFromPlan(plan)) as { meshes: unknown[]; asset: { version: string } };
    expect(gltf.asset.version).toBe("2.0");
    expect(gltf.meshes.length).toBeGreaterThan(0);
  });
});
