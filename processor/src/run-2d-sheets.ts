import { mkdir, readFile, writeFile } from "node:fs/promises";
import { planFromPolygons, type PolygonOpening, type PolygonRoom } from "./polygon-plan.js";
import { renderListingSheet } from "./listing-sheet.js";
import { pngToPdf, svgToPng } from "./raster.js";

const inputPath = process.argv[2] ?? "fixtures/marketing-house.json";
const outDir = process.argv[3] ?? "../out/dot3d-house";
const input = JSON.parse(await readFile(inputPath, "utf8")) as {
  rooms: PolygonRoom[];
  openings: PolygonOpening[];
  targetInternal: number;
  meta: { addressLine1: string; addressLine2: string; agencyName: string; logoText: string };
};
const plan = planFromPolygons(input.rooms, input.openings, {
  addressLine1: input.meta.addressLine1,
  addressLine2: input.meta.addressLine2,
  agencyName: input.meta.agencyName,
  logoText: input.meta.logoText,
  level: "Ground floor",
  captureMethod: "marketing-house",
}, input.targetInternal);
for (const room of plan.rooms) {
  if (room.categories[0] === "hall") room.labels = ["Entry"];
}
const patios = plan.rooms.filter((room) => room.categories[0] === "patio").sort((a, b) => a.area - b.area);
if (patios[0]) patios[0].labels = ["Deck"];
if (patios[1]) patios[1].labels = ["Patio"];
await mkdir(outDir, { recursive: true });
for (const style of ["ausrealty", "stone2d"] as const) {
  const svg = renderListingSheet(plan, style);
  await writeFile(`${outDir}/${style}.svg`, svg);
  const png = svgToPng(svg, 2400);
  await writeFile(`${outDir}/${style}.png`, png);
  await writeFile(`${outDir}/${style}.pdf`, await pngToPdf(png, "landscape"));
}
const names = plan.rooms.map((room) => `${room.labels[0] ?? "?"} ${room.width.toFixed(1)}x${room.depth.toFixed(1)}`);
console.log(names.join("\n"));
