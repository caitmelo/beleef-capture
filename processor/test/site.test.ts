import { describe, expect, it } from "vitest";
import { boundsOf, centroid } from "../src/geometry.js";
import { readDroneMeta } from "../src/site-exif.js";
import { SAMPLE_FOOTPRINT, generateSiteJpeg } from "../src/site-image.js";
import { detectSiteFromJpeg } from "../src/site-detect.js";
import { confirmSiteFlag } from "../src/site-edit.js";
import { renderSiteSvg } from "../src/site-render.js";
import { EAVES_M, SITE_SCENE } from "../src/site-scene.js";
import { PlanError } from "../src/types.js";
import sharp from "sharp";

describe("nadir site plan", () => {
  const jpegPromise = generateSiteJpeg();

  it("round-trips EXIF ground sample distance", async () => {
    const jpeg = await jpegPromise;
    const info = await sharp(jpeg).metadata();
    const meta = readDroneMeta(jpeg, info.width ?? 0, info.height ?? 0);
    expect(meta.metresPerPixel).toBeTruthy();
    expect(Math.abs((meta.metresPerPixel! - SITE_SCENE.exifGsd) / SITE_SCENE.exifGsd)).toBeLessThan(0.01);
    expect(meta.gimbalPitchDeg).toBeCloseTo(-90, 1);
  });

  it("rejects an oblique photo", async () => {
    const oblique = await generateSiteJpeg({ gimbalPitch: -40 });
    await expect(detectSiteFromJpeg(oblique, { footprint: SAMPLE_FOOTPRINT, eavesM: EAVES_M })).rejects.toBeInstanceOf(
      PlanError,
    );
  });

  it("rebuilds the lot from the photo and asks for two taps", async () => {
    const jpeg = await jpegPromise;
    const plan = await detectSiteFromJpeg(jpeg, {
      footprint: SAMPLE_FOOTPRINT,
      eavesM: EAVES_M,
      meta: {
        addressLine1: "42 Willoughby Road",
        addressLine2: "Cremorne NSW 2090",
        agencyName: "Beleef",
        logoText: "Beleef",
      },
    });

    const lot = plan.features.find((f) => f.kind === "lot");
    expect(lot).toBeTruthy();
    const lb = boundsOf(lot!.polygon);
    const lotW = lb.maxX - lb.minX;
    const lotD = lb.maxY - lb.minY;
    const shorter = Math.min(lotW, lotD);
    const longer = Math.max(lotW, lotD);
    expect(Math.abs(shorter - 20.4) / 20.4).toBeLessThan(0.03);
    expect(Math.abs(longer - 35.2) / 35.2).toBeLessThan(0.03);

    const house = plan.features.find((f) => f.kind === "house")!;
    const hc = centroid(house.polygon);
    expect(Math.abs(hc.x - lb.minX - 8.4)).toBeLessThan(0.4);
    expect(Math.abs(hc.y - lb.minY - 12.05)).toBeLessThan(0.4);
    const hb = boundsOf(house.polygon);
    expect(Math.abs(hb.maxX - hb.minX - 13.8)).toBeLessThan(0.05);
    expect(Math.abs(hb.maxY - hb.minY - 10.5)).toBeLessThan(0.05);

    const rel = (kind: string) => {
      const feature = plan.features.find((f) => f.kind === kind);
      expect(feature, kind).toBeTruthy();
      const c = centroid(feature!.polygon);
      return { x: c.x - lb.minX, y: c.y - lb.minY, area: feature!.area };
    };
    const pool = rel("pool");
    expect(Math.hypot(pool.x - 13, pool.y - 25)).toBeLessThan(0.8);
    const drive = rel("driveway");
    expect(drive.x).toBeGreaterThan(16);
    const deck = rel("deck");
    expect(deck.y).toBeGreaterThan(17.3);
    const granny = rel("granny-flat");
    expect(Math.hypot(granny.x - 17.85, granny.y - 31)).toBeLessThan(1.2);
    expect(plan.features.some((f) => f.kind === "garden")).toBe(true);
    expect(plan.features.some((f) => f.kind === "fence")).toBe(true);
    expect(plan.trees.filter((t) => !t.flagged).length).toBeGreaterThanOrEqual(6);
    expect(plan.trees.filter((t) => t.flagged)).toHaveLength(1);

    expect(plan.flags.filter((f) => f.status === "pending")).toHaveLength(2);
    expect(plan.flags.map((f) => f.kind).sort()).toEqual(["scale", "vegetation"]);
    expect(plan.scaleSource).toBe("lidar-footprint");
    expect(plan.scaleDisagreement ?? 0).toBeGreaterThan(0.03);
    expect(Math.abs(plan.northClockwiseDeg - -12)).toBeLessThan(3);
    expect(plan.ready).toBe(false);

    const svg = renderSiteSvg(plan);
    expect(svg).toContain("BELEEF");
    expect(svg).toContain('data-template="beleef-site"');
    expect(svg).toContain('data-slot="branding"');
    expect(svg).toContain("SITE PLAN");

    const kept = confirmSiteFlag(plan, "flag-scale", "primary");
    const done = confirmSiteFlag(kept, "flag-vegetation", "primary");
    expect(done.ready).toBe(true);
    expect(done.flags.every((f) => f.status !== "pending")).toBe(true);
    expect(done.scaleSource).toBe("lidar-footprint");

    const gps = confirmSiteFlag(plan, "flag-scale", "secondary");
    expect(gps.scaleSource).toBe("drone-gps");
    expect(gps.flags.find((f) => f.id === "flag-scale")?.status).toBe("rejected");
    const dropped = confirmSiteFlag(plan, "flag-vegetation", "secondary");
    expect(dropped.trees.some((t) => t.flagged)).toBe(false);
  }, 60000);
});
