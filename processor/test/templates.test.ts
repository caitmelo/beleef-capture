import { describe, expect, it } from "vitest";
import { meshesFromPlan } from "../src/meshes.js";
import { processScan } from "../src/process.js";
import { renderFloorplanSvg, sheetAspect } from "../src/render-floorplan.js";
import { buildSample } from "../src/sample.js";
import { streetRuns } from "../src/street.js";

describe("listing templates and north", () => {
  const plan = processScan(buildSample(42).structure, buildSample(42).meta);

  it("draws Ausrealty in black and white with north up the page", () => {
    const svg = renderFloorplanSvg(plan, { template: "ausrealty", northUp: true });
    expect(svg).toContain('data-template="ausrealty"');
    expect(svg).toContain("AUSREALTY");
    expect(svg).toContain('data-north-up="true"');
    expect(svg).toContain("rotate(-14.00");
    expect(svg).not.toContain("#f3e2d0");
    expect(sheetAspect(plan, true)).toBe(sheetAspect(plan, false));
  });

  it("fills Stone rooms and builds a coloured isometric mesh", () => {
    const svg = renderFloorplanSvg(plan, { template: "stone", northUp: false });
    expect(svg).toContain('data-template="stone"');
    expect(svg).toContain("STONE");
    expect(svg).toContain("#f3e2d0");
    expect(svg).toContain("#fbf7f2");
    expect(svg).toContain("#b08d57");
    expect(svg).toContain('data-north-up="false"');
    const meshes = meshesFromPlan(plan, { stone: true });
    expect(meshes.some((mesh) => mesh.name.startsWith("floor-"))).toBe(true);
    expect(meshes.find((mesh) => mesh.name === "walls")?.color).toEqual([0.17, 0.15, 0.13]);
  });

  it("names the street axis without treating it as north", () => {
    expect(streetRuns(90)).toBe("east–west");
    expect(streetRuns(0)).toBe("north–south");
  });
});
