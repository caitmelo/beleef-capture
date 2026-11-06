import { readFileSync, existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import sharp from "sharp";
import { stone3dFrame } from "../src/listing-sheet.js";

const MARGIN = 15;

describe("stone 3d sheet frame", () => {
  it("keeps the plan and the north arrow inside a 15 mm margin, clear of the title and logo", () => {
    for (const [pngW, pngH] of [
      [2400, 1400],
      [1800, 1700],
      [2200, 1100],
    ]) {
      const frame = stone3dFrame(pngW, pngH);
      const { image, arrow, logo, title, page } = frame;
      for (const box of [image, { x: arrow.left, y: arrow.top, w: arrow.right - arrow.left, h: arrow.bottom - arrow.top }]) {
        expect(box.x).toBeGreaterThanOrEqual(MARGIN);
        expect(box.y).toBeGreaterThanOrEqual(MARGIN);
        expect(box.x + box.w).toBeLessThanOrEqual(page.w - MARGIN);
        expect(box.y + box.h).toBeLessThanOrEqual(page.h - MARGIN);
      }
      expect(image.y).toBeGreaterThanOrEqual(title.y + title.h);
      expect(image.y).toBeGreaterThanOrEqual(logo.y + logo.h);
      const overlaps = (a: { x: number; y: number; w: number; h: number }, b: { x: number; y: number; w: number; h: number }) =>
        a.x < b.x + b.w && a.x + a.w > b.x && a.y < b.y + b.h && a.y + a.h > b.y;
      expect(overlaps(image, logo)).toBe(false);
      expect(overlaps(image, title)).toBe(false);
    }
  });
});

describe("rendered stone 3d sheet", () => {
  const pngPath = new URL("../../out/dot3d-house/stone3d.png", import.meta.url);
  const svgPath = new URL("../../out/dot3d-house/stone3d.svg", import.meta.url);

  it("keeps plan, labels and the north arrow inside the 15 mm page margin", async () => {
    if (!existsSync(pngPath) || !existsSync(svgPath)) return;
    const svg = readFileSync(svgPath, "utf8");
    const image = svg.match(/data-kind="plan"[^>]*x="([\d.]+)" y="([\d.]+)" width="([\d.]+)" height="([\d.]+)"/);
    const north = svg.match(/data-kind="north"/);
    expect(image).toBeTruthy();
    expect(north).toBeTruthy();
    const [, x, y, w, h] = image!.map(Number);
    expect(x).toBeGreaterThanOrEqual(MARGIN);
    expect(y).toBeGreaterThanOrEqual(38);
    expect(x + w).toBeLessThanOrEqual(420 - MARGIN);
    expect(y + h).toBeLessThanOrEqual(297 - MARGIN);

    const { data, info } = await sharp(fileURLToPath(pngPath)).ensureAlpha().raw().toBuffer({ resolveWithObject: true });
    const mmX = info.width / 420;
    const mmY = info.height / 297;
    const insetX = Math.ceil(MARGIN * mmX);
    const insetY = Math.ceil(MARGIN * mmY);
    const header = Math.floor(36 * mmY);
    let offender: string | null = null;
    for (let py = 0; py < info.height && !offender; py++) {
      for (let px = 0; px < info.width; px++) {
        const i = (py * info.width + px) * info.channels;
        const r = data[i];
        const g = data[i + 1];
        const b = data[i + 2];
        if (r > 248 && g > 248 && b > 248) continue;
        const inHeader = py < header && px > insetX && px < info.width - insetX;
        if (inHeader) continue;
        if (px < insetX || px >= info.width - insetX || py < insetY || py >= info.height - insetY) {
          offender = `${px},${py} rgb ${r},${g},${b}`;
          break;
        }
      }
    }
    expect(offender).toBeNull();
  });
});
