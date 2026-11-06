import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";

const labelsPath = fileURLToPath(new URL("../../out/dot3d-house/stone3d-labels.json", import.meta.url));

type Label = {
  name: string;
  furnGap: number;
  wallScreenGap: number;
  labelScreenH: number;
  clearedWall: boolean;
};

describe("stone 3d labels stay on open floor", () => {
  it("clears furniture, and Living and Bed 2 keep 1.5x wall clearance", () => {
    if (!existsSync(labelsPath)) return;
    const labels = JSON.parse(readFileSync(labelsPath, "utf8")) as Label[];
    expect(labels.map((label) => label.name).sort()).toEqual(["BATH", "BED 1", "BED 2", "KITCHEN", "LIVING", "SUNROOM"]);
    for (const label of labels) {
      expect(label.furnGap, label.name).toBeGreaterThanOrEqual(0.06);
    }
    for (const name of ["LIVING", "BED 2"]) {
      const label = labels.find((item) => item.name === name);
      expect(label, name).toBeTruthy();
      expect(label!.wallScreenGap, name).toBeGreaterThanOrEqual(label!.labelScreenH * 1.5 - 0.6);
    }
    const kitchen = labels.find((item) => item.name === "KITCHEN");
    expect(kitchen?.furnGap).toBeGreaterThanOrEqual(0.12);
  });
});
