import { mkdir, readFile, writeFile } from "node:fs/promises";
import { dirname } from "node:path";
import { gltfFromPlan } from "./gltf.js";
import { processScan } from "./process.js";
import { renderPlanPdf, renderPlanPng } from "./raster.js";
import { renderFloorplanSvg } from "./render-floorplan.js";

const file = process.argv[2];
if (!file) {
  console.error("Usage: npm run process -- <capture.json> [out-dir]");
  process.exit(1);
}
const outDir = process.argv[3] ?? "out";
const input = JSON.parse(await readFile(file, "utf8"));
const plan = processScan(input);
await mkdir(outDir, { recursive: true });
await writeFile(`${outDir}/plan.json`, JSON.stringify(plan, null, 2));
await writeFile(`${outDir}/plan.svg`, renderFloorplanSvg(plan, { showFixtures: "fixed" }));
await writeFile(`${outDir}/plan.png`, renderPlanPng(plan));
await writeFile(`${outDir}/plan.pdf`, await renderPlanPdf(plan));
await writeFile(`${outDir}/model.gltf`, gltfFromPlan(plan));
console.log(
  `${plan.meta.addressLine1}: ${plan.summary.beds} bed, ${plan.summary.internalArea.toFixed(1)} m², confidence ${(plan.summary.confidence * 100).toFixed(0)}%, wall error ${(plan.summary.maxWallLengthError * 100).toFixed(2)}%`,
);
void dirname;
