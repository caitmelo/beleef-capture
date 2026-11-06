import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { meshesFromPlan } from "./meshes.js";
import { processScan, roomPoints } from "./process.js";
import { renderPlanPdf, renderPlanPng, renderSitePng } from "./raster.js";
import { renderFloorplanSvg } from "./render-floorplan.js";
import { buildSample } from "./sample.js";
import { detectSiteFromJpeg } from "./site-detect.js";
import { renderSiteSvg } from "./site-render.js";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const outDir = path.join(root, "web/public/demo");
const jpegPath = path.join(root, "samples/cremorne-nadir.jpg");

const sample = buildSample(42);
const plan = processScan(sample.structure, sample.meta);
const footprint = {
  width: plan.bounds.maxX - plan.bounds.minX,
  depth: plan.bounds.maxY - plan.bounds.minY,
};
const site = await detectSiteFromJpeg(readFileSync(jpegPath), {
  footprint,
  eavesM: 0.4,
  meta: { ...plan.meta, level: "Site", captureMethod: "drone-nadir" },
});

const order = ["livingRoom", "diningRoom", "kitchen", "bathroom", "bedroom", "storage"];
const rooms = plan.rooms
  .map((room) => ({
    id: room.id,
    label: room.labels[0] ?? "Room",
    categories: room.categories,
    points: roomPoints(plan, room),
  }))
  .filter((room) => room.points.length >= 3)
  .sort((a, b) => {
    const ai = order.findIndex((name) => a.categories.includes(name));
    const bi = order.findIndex((name) => b.categories.includes(name));
    return (ai < 0 ? 99 : ai) - (bi < 0 ? 99 : bi);
  });

const living = rooms.find((room) => room.categories.includes("livingRoom")) ?? rooms[0];
const cx = living.points.reduce((sum, point) => sum + point.x, 0) / living.points.length;
const cy = living.points.reduce((sum, point) => sum + point.y, 0) / living.points.length;
const gap = plan.walls[plan.walls.length - 1];
const corners = new Map(plan.corners.map((corner) => [corner.id, corner]));
const gapA = corners.get(gap.a);
const gapB = corners.get(gap.b);
const review = renderFloorplanSvg(plan, { showFixtures: "none", template: "beleef" }).replace(
  "</svg>",
  `${
    gapA && gapB
      ? `<g data-kind="gap"><line x1="${gapA.x.toFixed(3)}" y1="${gapA.y.toFixed(3)}" x2="${gapB.x.toFixed(3)}" y2="${gapB.y.toFixed(3)}" stroke="#c2410c" stroke-width="0.18" stroke-dasharray="0.22 0.12"/><text x="${((gapA.x + gapB.x) / 2).toFixed(3)}" y="${((gapA.y + gapB.y) / 2 - 0.28).toFixed(3)}" text-anchor="middle" font-size="0.32" fill="#c2410c">Gap</text></g>`
      : ""
  }<circle data-kind="here" cx="${cx.toFixed(3)}" cy="${cy.toFixed(3)}" r="0.32" fill="#1d4ed8" stroke="#fff" stroke-width="0.07"/></svg>`,
);

const meshes = meshesFromPlan(plan, { stone: true })
  .filter((mesh) => mesh.indices.length && mesh.name !== "ground")
  .map((mesh) => ({
    name: mesh.name,
    color: mesh.color.map((channel) => Math.round(channel * 255)),
    positions: mesh.positions.map((value) => Math.round(value * 100) / 100),
    indices: mesh.indices,
  }));

mkdirSync(path.join(outDir, "downloads"), { recursive: true });
const stonePng = renderPlanPng(plan, 1400, { template: "stone", northUp: true, showFixtures: "fixed" });
const stonePdf = await renderPlanPdf(plan, { template: "stone", northUp: true, showFixtures: "fixed" });
const sitePng = renderSitePng(site, 1000);
writeFileSync(path.join(outDir, "downloads/stone-plan.png"), stonePng);
writeFileSync(path.join(outDir, "downloads/stone-plan.pdf"), stonePdf);
writeFileSync(path.join(outDir, "downloads/site-plan.png"), sitePng);

const lon = 151.2008;
const lat = -33.8264;
const span = 0.0022;
const mapUrl = `https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/export?bbox=${lon - span},${lat - span * 0.72},${lon + span},${lat + span * 0.72}&bboxSR=4326&imageSR=4326&size=780,420&f=image`;
try {
  const response = await fetch(mapUrl);
  if (response.ok) writeFileSync(path.join(outDir, "map.jpg"), Buffer.from(await response.arrayBuffer()));
} catch {
  // The address screen still shows the pin if the map image is missing.
}

const payload = {
  address1: plan.meta.addressLine1,
  address2: plan.meta.addressLine2,
  north: plan.northClockwiseDeg,
  bounds: plan.bounds,
  rooms,
  svgs: {
    ausrealty: renderFloorplanSvg(plan, { template: "ausrealty", northUp: true, showFixtures: "fixed" }),
    stone: renderFloorplanSvg(plan, { template: "stone", northUp: true, showFixtures: "fixed" }),
    site: renderSiteSvg(site),
    review,
  },
  meshes,
};
writeFileSync(path.join(outDir, "data.js"), `window.BELEEF_DEMO=${JSON.stringify(payload)};\n`);
const bytes = Buffer.byteLength(JSON.stringify(payload));
console.log(`demo data ${Math.round(bytes / 1024)} KB, rooms ${rooms.length}, meshes ${meshes.length}, north ${plan.northClockwiseDeg}`);
