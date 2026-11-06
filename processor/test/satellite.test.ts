import sharp from "sharp";
import { describe, expect, it } from "vitest";
import { confirmSiteFlag } from "../src/site-edit.js";
import { renderSiteSvg } from "../src/site-render.js";
import { buildSatelliteSite, type SatelliteImage, type SatelliteParcel } from "../src/site-satellite.js";
import { PlanError } from "../src/types.js";

const SIZE = 400;
const MPP = 0.15;
const MIN_LON = 151.2;
const MAX_LAT = -33.82;
const M_LAT = 110540;
const M_LON = 111320 * Math.cos((MAX_LAT * Math.PI) / 180);
const WIDTH_M = SIZE * MPP;
const HEIGHT_M = SIZE * MPP;
const BBOX: SatelliteImage["bbox"] = [MIN_LON, MAX_LAT - HEIGHT_M / M_LAT, MIN_LON + WIDTH_M / M_LON, MAX_LAT];

function lonLat(x: number, y: number) {
  return { lon: MIN_LON + x / M_LON, lat: MAX_LAT - y / M_LAT };
}

function fill(data: Uint8Array, x0: number, y0: number, x1: number, y1: number, rgb: [number, number, number]) {
  const px0 = Math.max(0, Math.floor(x0 / MPP));
  const py0 = Math.max(0, Math.floor(y0 / MPP));
  const px1 = Math.min(SIZE, Math.ceil(x1 / MPP));
  const py1 = Math.min(SIZE, Math.ceil(y1 / MPP));
  for (let y = py0; y < py1; y++) {
    for (let x = px0; x < px1; x++) {
      const i = (y * SIZE + x) * 3;
      data[i] = rgb[0];
      data[i + 1] = rgb[1];
      data[i + 2] = rgb[2];
    }
  }
}

async function scene() {
  const raw = new Uint8Array(SIZE * SIZE * 3);
  raw.fill(30);
  fill(raw, 8, 8, 52, 50, [80, 140, 70]);
  fill(raw, 18, 21.5, 30, 30.5, [210, 208, 202]);
  fill(raw, 20, 30.5, 28, 34.5, [176, 168, 158]);
  fill(raw, 40, 40, 44, 43.5, [220, 214, 206]);
  const jpeg = await sharp(raw, { raw: { width: SIZE, height: SIZE, channels: 3 } }).jpeg().toBuffer();
  const ring = [
    [8, 8],
    [52, 8],
    [52, 50],
    [8, 50],
    [8, 8],
  ].map(([x, y]) => lonLat(x, y));
  const parcel: SatelliteParcel = { ring, label: "1 DP1" };
  const image: SatelliteImage = { jpeg, bbox: BBOX, width: SIZE, height: SIZE, provider: "esri" };
  const pin = lonLat(24, 26);
  return { parcel, image, pin };
}

describe("satellite site plan", () => {
  it("keeps the scan as the house and flags the patio and shed for one tap", async () => {
    const { parcel, image, pin } = await scene();
    const { plan } = await buildSatelliteSite({
      address: "42 Willoughby Road, Cremorne NSW 2090",
      footprint: { width: 12, depth: 9 },
      northClockwiseDeg: 0,
      located: { lon: pin.lon, lat: pin.lat, label: "42 Willoughby Road" },
      image,
      parcel,
      meta: { addressLine1: "42 Willoughby Road", addressLine2: "Cremorne NSW 2090", agencyName: "Beleef", logoText: "Beleef" },
    });

    expect(plan.source).toBe("satellite");
    expect(plan.scaleSource).toBe("satellite");
    const house = plan.features.find((feature) => feature.kind === "house");
    expect(house?.flagged).toBe(false);
    expect(house?.area).toBeCloseTo(108, 0);
    const lot = plan.features.find((feature) => feature.kind === "lot");
    expect(lot?.flagged).toBe(false);
    expect(lot && lot.area).toBeGreaterThan(1500);

    const patio = plan.features.find((feature) => feature.kind === "deck");
    const shed = plan.features.find((feature) => feature.kind === "outbuilding");
    expect(patio?.label).toBe("Covered patio");
    expect(shed?.label).toBe("Shed");
    expect(patio?.flagged).toBe(true);
    expect(shed?.flagged).toBe(true);
    expect(plan.flags.filter((flag) => flag.kind === "feature" && flag.status === "pending").map((flag) => flag.title).sort()).toEqual([
      "Covered patio",
      "Shed",
    ]);
    expect(plan.ready).toBe(false);
    expect(plan.notes.some((note) => note.startsWith("Address pin:"))).toBe(true);

    const patioFlag = plan.flags.find((flag) => flag.title === "Covered patio")!;
    const kept = confirmSiteFlag(plan, patioFlag.id, "primary");
    expect(kept.features.find((feature) => feature.id === patioFlag.featureId)?.flagged).toBe(false);
    expect(kept.flags.find((flag) => flag.id === patioFlag.id)?.status).toBe("confirmed");

    const shedFlag = kept.flags.find((flag) => flag.title === "Shed")!;
    const done = confirmSiteFlag(kept, shedFlag.id, "primary");
    expect(done.ready).toBe(true);

    const svg = renderSiteSvg(done);
    expect(svg).toContain('data-source="satellite"');
    expect(svg).toContain("COVERED PATIO");
    expect(svg).toContain("SHED");
    expect(svg).toContain("Scale: scan on satellite");
  });

  it("estimates a lot and asks for one confirm when the cadastre has no parcel", async () => {
    const raw = new Uint8Array(SIZE * SIZE * 3);
    for (let i = 0; i < raw.length; i += 3) {
      raw[i] = 70;
      raw[i + 1] = 130;
      raw[i + 2] = 60;
    }
    const jpeg = await sharp(raw, { raw: { width: SIZE, height: SIZE, channels: 3 } }).jpeg().toBuffer();
    const pin = lonLat(30, 30);
    const { plan } = await buildSatelliteSite({
      address: "1 Example Street, Melbourne VIC 3000",
      footprint: { width: 10, depth: 8 },
      located: { lon: pin.lon, lat: pin.lat, label: "1 Example Street" },
      image: { jpeg, bbox: BBOX, width: SIZE, height: SIZE, provider: "esri" },
      parcel: null,
    });
    expect(plan.features.some((feature) => feature.kind === "deck" || feature.kind === "outbuilding")).toBe(false);
    expect(plan.flags.map((flag) => flag.title)).toEqual(["Lot boundary", "Scan footprint"]);
    expect(plan.flags.every((flag) => flag.kind === "feature")).toBe(true);
    expect(plan.features.find((feature) => feature.kind === "house")?.area).toBeCloseTo(80, 0);
  });

  it("refuses satellite without a scanned footprint", async () => {
    await expect(
      buildSatelliteSite({
        address: "42 Willoughby Road, Cremorne NSW 2090",
        footprint: { width: 0, depth: 0 },
        located: { lon: MIN_LON, lat: MAX_LAT, label: "pin" },
        parcel: null,
        image: { jpeg: Buffer.from([0xff, 0xd8, 0xff]), bbox: BBOX, width: 1, height: 1, provider: "esri" },
      }),
    ).rejects.toBeInstanceOf(PlanError);
  });
});
