import { mkdir, readFile, writeFile } from "node:fs/promises";
import { planFromPolygons, type PolygonOpening, type PolygonRoom } from "./polygon-plan.js";
import { renderListingSheet, renderScanModel } from "./listing-sheet.js";
import { renderStone3dView } from "./render-stone3d-view.js";
import { pngToPdf, svgToPng } from "./raster.js";

const inputPath = process.argv[2] ?? "fixtures/resplan-3807-polygons.json";
const outDir = process.argv[3] ?? "../out/real-house";
const input = JSON.parse(await readFile(inputPath, "utf8")) as {
  rooms: PolygonRoom[];
  openings: PolygonOpening[];
  targetInternal: number;
  meta: { addressLine1: string; addressLine2: string; agencyName: string; logoText: string };
  source?: {
    url: string;
    license: string;
    credit: string;
    why: string;
    notes: string[];
  };
};
const plan = planFromPolygons(input.rooms, input.openings, {
  addressLine1: input.meta.addressLine1,
  addressLine2: input.meta.addressLine2,
  agencyName: input.meta.agencyName,
  logoText: input.meta.logoText,
  level: "Ground floor",
  captureMethod: input.source?.license ?? "resplan-cc-by-4.0",
}, input.targetInternal);
await mkdir(outDir, { recursive: true });

const stone3dPng = await renderStone3dView(plan);
await writeFile(`${outDir}/stone3d-labels.json`, JSON.stringify(stone3dPng.labels ?? [], null, 2));
const styles = ["ausrealty", "stone2d", "stone3d"] as const;
for (const style of styles) {
  const svg = renderListingSheet(plan, style, style === "stone3d" ? { stone3dPng } : undefined);
  await writeFile(`${outDir}/${style}.svg`, svg);
  await writeFile(`${outDir}/${style}.png`, svgToPng(svg, 2400));
  await writeFile(`${outDir}/${style}.pdf`, await pngToPdf(svgToPng(svg, 2400), "landscape"));
}
await writeFile(`${outDir}/scan-model.svg`, renderScanModel(plan));
await writeFile(`${outDir}/scan-model.png`, svgToPng(renderScanModel(plan), 1600));

const report = {
  sourceUrl: input.source?.url ?? "https://github.com/m-agour/ResPlan",
  sourceLicense: input.source?.license ?? "CC BY 4.0",
  sourceCredit: input.source?.credit ?? "ResPlan",
  sourceWhy: input.source?.why ?? "",
  sourceId: input.source ? "dot3d-2br" : 3807,
  sourceRooms: input.source
    ? { note: "Room counts below are what the pipeline drew from the scan." }
    : {
        bedrooms: 4,
        living: 1,
        kitchen: 1,
        bathrooms: 4,
        balconies: 3,
        netAreaM2: 129.3,
      },
  pipeline: {
    beds: plan.summary.beds,
    baths: plan.summary.baths,
    internalAreaM2: Number(plan.summary.internalArea.toFixed(1)),
    externalAreaM2: Number(plan.rooms.filter((r) => r.categories.includes("balcony")).reduce((s, r) => s + r.area, 0).toFixed(1)),
    confidence: Number(plan.summary.confidence.toFixed(2)),
    dimensionCheck: plan.summary.dimensionCheck,
    maxWallLengthError: Number(plan.summary.maxWallLengthError.toFixed(3)),
    wallError: plan.wallError,
    rooms: plan.rooms.map((room) => ({
      label: room.labels.join(" / "),
      categories: room.categories,
      widthM: Number(room.width.toFixed(2)),
      depthM: Number(room.depth.toFixed(2)),
      areaM2: Number(room.area.toFixed(1)),
      confidence: Number(room.confidence.toFixed(2)),
    })),
  },
  missed: input.source?.notes ?? [
    "Furniture symbols are typical fittings for the room type. ResPlan has no scanned furniture.",
    "This is a CC BY 4.0 listing plan, not a RoomPlan LiDAR capture. No public CapturedRoom of a whole house was found with a licence that allows reuse.",
  ],
};
await writeFile(`${outDir}/report.json`, JSON.stringify(report, null, 2));
console.log(JSON.stringify(report.pipeline, null, 2));