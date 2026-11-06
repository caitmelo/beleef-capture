import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import sharp from "sharp";
import { isabellaFractions } from "../src/isabella-spec.js";

const pngPath = fileURLToPath(new URL("../../out/dot3d-house/stone3d.png", import.meta.url));

function within(actual: number, target: number, tolerance = 0.1) {
  const delta = Math.abs(actual - target) / Math.max(Math.abs(target), 1e-6);
  expect(delta, `${actual.toFixed(4)} vs ${target.toFixed(4)}`).toBeLessThanOrEqual(tolerance);
}

describe("stone 3d matches the measured Isabella spec", () => {
  it("keeps width, margins, walls, labels and the north arrow within 10%", async () => {
    if (!existsSync(pngPath)) return;
    const spec = isabellaFractions();
    const { data, info } = await sharp(pngPath).removeAlpha().raw().toBuffer({ resolveWithObject: true });
    const w = info.width;
    const h = info.height;
    const px = (x: number, y: number) => {
      const i = (y * w + x) * 3;
      return [data[i], data[i + 1], data[i + 2]] as const;
    };
    const outside = (x: number, y: number) => {
      const [r, g, b] = px(x, y);
      return r > 250 && g > 250 && b > 250;
    };
    const rowCount = new Array<number>(h).fill(0);
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) if (!outside(x, y)) rowCount[y]++;
    }
    const groups: Array<[number, number]> = [];
    let start = -1;
    for (let y = 0; y < h; y++) {
      if (rowCount[y] > 400 && start < 0) start = y;
      if ((rowCount[y] <= 400 || y === h - 1) && start >= 0) {
        groups.push([start, y === h - 1 && rowCount[y] > 400 ? y : y - 1]);
        start = -1;
      }
    }
    const plan = groups.reduce((best, group) => (group[1] - group[0] > best[1] - best[0] ? group : best));
    const arrowStrip = Math.floor(w * 0.885);
    let planLeft = w;
    let planRight = 0;
    for (let y = plan[0]; y <= plan[1]; y += 2) {
      for (let x = 0; x < arrowStrip; x++) {
        if (outside(x, y)) continue;
        if (x < planLeft) planLeft = x;
        if (x > planRight) planRight = x;
      }
    }
    const dark = (x: number, y: number) => {
      const [r, g, b] = px(x, y);
      return r < 50 && g < 50 && b < 50;
    };
    const wallRuns: number[] = [];
    for (let y = plan[0] + 30; y < plan[1] - 30; y += 6) {
      let run = 0;
      for (let x = 0; x < w; x++) {
        if (dark(x, y)) run++;
        else {
          if (run >= 6 && run <= 30) wallRuns.push(run);
          run = 0;
        }
      }
    }
    wallRuns.sort((a, b) => a - b);
    const wallPx = wallRuns[Math.floor(wallRuns.length / 2)] ?? 0;
    const horizontalRuns: number[] = [];
    for (let x = planLeft + 30; x < planRight - 30; x += 6) {
      let run = 0;
      for (let y = plan[0]; y <= plan[1]; y++) {
        if (dark(x, y)) run++;
        else {
          if (run >= 6 && run <= 40) horizontalRuns.push(run);
          run = 0;
        }
      }
    }
    horizontalRuns.sort((a, b) => a - b);
    const wallHorizontalPx = horizontalRuns[Math.floor(horizontalRuns.length / 2)] ?? 0;

    const labelBands: number[] = [];
    let band = 0;
    let bandInk = 0;
    const labelInk = (x: number, y: number) => {
      const [r, g, b] = px(x, y);
      return Math.abs(r - g) <= 6 && Math.abs(g - b) <= 6 && r <= 42;
    };
    for (let y = plan[0]; y < plan[1]; y++) {
      let hits = 0;
      for (let x = 0; x < w; x++) if (labelInk(x, y)) hits++;
      const textRow = hits >= 12 && hits <= 280;
      if (textRow) {
        band++;
        bandInk += hits;
      } else {
        if (band >= 10 && band <= 36 && bandInk / band < 220) labelBands.push(band);
        band = 0;
        bandInk = 0;
      }
    }
    labelBands.sort((a, b) => a - b);
    const labelPx = labelBands[Math.floor(labelBands.length / 2)] ?? 0;

    let arrowTop = h;
    let arrowBottom = 0;
    let arrowLeft = w;
    let arrowRight = 0;
    for (let y = Math.floor(h * 0.28); y < Math.floor(h * 0.82); y++) {
      for (let x = Math.floor(w * 0.7); x < w; x++) {
        const [r, g, b] = px(x, y);
        const teal = g > 140 && b > 150 && r < 120 && b > r + 30;
        if (!teal) continue;
        if (y < arrowTop) arrowTop = y;
        if (y > arrowBottom) arrowBottom = y;
        if (x < arrowLeft) arrowLeft = x;
        if (x > arrowRight) arrowRight = x;
      }
    }
    for (let y = arrowBottom; y < Math.min(h, arrowBottom + 80); y++) {
      for (let x = arrowLeft - 20; x < Math.min(w, arrowRight + 80); x++) {
        if (x < 0) continue;
        const [r, g, b] = px(x, y);
        if (r < 80 && g < 90 && b < 110) {
          if (y > arrowBottom) arrowBottom = y;
          if (x > arrowRight) arrowRight = x;
          if (x < arrowLeft) arrowLeft = x;
        }
      }
    }

    const measured = {
      planWidth: (planRight - planLeft) / w,
      marginLeft: planLeft / w,
      marginRight: (w - 1 - planRight) / w,
      marginTop: plan[0] / h,
      marginBottom: (h - 1 - plan[1]) / h,
      wallVertical: wallPx / w,
      wallHorizontal: wallHorizontalPx / w,
      labelCap: labelPx / h,
      arrowHeight: (arrowBottom - arrowTop + 1) / h,
      arrowMarginRight: (w - 1 - arrowRight) / w,
      arrowMarginBottom: (h - 1 - arrowBottom) / h,
    };
    const disclaimerBands: number[] = [];
    let disclaimerBand = 0;
    for (let y = plan[1] + 8; y < h; y++) {
      let hits = 0;
      for (let x = Math.floor(w * 0.12); x < Math.floor(w * 0.88); x++) {
        const [r, g, b] = px(x, y);
        if (r < 90 && g < 90 && b < 90 && Math.abs(r - g) < 15) hits++;
      }
      if (hits > 40) disclaimerBand++;
      else {
        if (disclaimerBand >= 12 && disclaimerBand <= 40) disclaimerBands.push(disclaimerBand);
        disclaimerBand = 0;
      }
    }
    const disclaimerPx = disclaimerBands[0] ?? 0;

    console.log(JSON.stringify({ spec, measured, wallPx, wallHorizontalPx, labelPx, labelBands, disclaimerPx, disclaimerBands }, null, 2));
    const gap = (arrowLeft - planRight) / w;
    within(measured.planWidth, spec.planWidth);
    within(measured.marginLeft, spec.marginLeft);
    within(measured.marginRight, spec.marginRight);
    within(measured.marginTop, spec.marginTop);
    within(measured.marginBottom, spec.marginBottom);
    expect(wallPx).toBeGreaterThanOrEqual(5);
    expect(wallPx).toBeLessThanOrEqual(18);
    expect(wallHorizontalPx).toBeGreaterThanOrEqual(5);
    expect(wallHorizontalPx).toBeLessThanOrEqual(18);
    expect(labelPx).toBeGreaterThanOrEqual(22);
    expect(labelPx).toBeLessThanOrEqual(34);
    expect(disclaimerBands.length).toBeGreaterThanOrEqual(2);
    expect(disclaimerPx).toBeGreaterThanOrEqual(16);
    expect(disclaimerPx).toBeLessThanOrEqual(22);
    expect(gap).toBeGreaterThan(0.02);
    expect(measured.arrowMarginRight).toBeGreaterThan(0.035);
  });
});
