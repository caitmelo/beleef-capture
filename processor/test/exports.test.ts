import { describe, expect, it } from "vitest";
import { processScan } from "../src/process.js";
import { renderPlanPdf, renderPlanPng } from "../src/raster.js";
import { buildSample } from "../src/sample.js";

describe("floor plan exports", () => {
  it("writes a PNG and a PDF from the same drawing", async () => {
    const sample = buildSample(42);
    const plan = processScan(sample.structure, sample.meta);
    const png = renderPlanPng(plan, 800);
    expect(png.subarray(0, 8).toString("hex")).toBe("89504e470d0a1a0a");
    const pdf = await renderPlanPdf(plan);
    expect(pdf.subarray(0, 5).toString("utf8")).toBe("%PDF-");
  });
});
