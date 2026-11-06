import sharp from "sharp";
import { SWATCH } from "./site-palette.js";
import { HOUSE_ROOF, SITE_SCENE, type RectM } from "./site-scene.js";
import { writeDroneJpeg } from "./site-exif.js";

export type SiteImageOptions = {
  /** Degrees. Omit the tag entirely when null. Default −90. */
  gimbalPitch?: number | null;
};

type RGB = [number, number, number];

function inRect(x: number, y: number, r: RectM): boolean {
  return x >= r.x0 && x <= r.x1 && y >= r.y0 && y <= r.y1;
}

function distToRectEdge(x: number, y: number, r: RectM): number {
  const inside = inRect(x, y, r);
  const dl = Math.abs(x - r.x0);
  const dr = Math.abs(x - r.x1);
  const dt = Math.abs(y - r.y0);
  const db = Math.abs(y - r.y1);
  if (inside) return Math.min(dl, dr, dt, db);
  const cx = Math.max(r.x0, Math.min(r.x1, x));
  const cy = Math.max(r.y0, Math.min(r.y1, y));
  return Math.hypot(x - cx, y - cy);
}

function hash(ix: number, iy: number): number {
  let n = (ix * 374761393 + iy * 668265263) | 0;
  n = Math.imul(n ^ (n >>> 13), 1274126177);
  return ((n ^ (n >>> 16)) >>> 0) / 4294967296;
}

function jitter(rgb: readonly number[], ix: number, iy: number, amount: number): RGB {
  const n = hash(ix, iy) - 0.5;
  const n2 = hash(iy, ix) - 0.5;
  const n3 = hash(ix + 19, iy - 7) - 0.5;
  return [
    Math.max(0, Math.min(255, Math.round(rgb[0] + n * amount))),
    Math.max(0, Math.min(255, Math.round(rgb[1] + n2 * amount))),
    Math.max(0, Math.min(255, Math.round(rgb[2] + n3 * amount))),
  ];
}

/** Clockwise rotation in a y-down frame. */
function rotClockwise(dx: number, dy: number, deg: number): { x: number; y: number } {
  const a = (deg * Math.PI) / 180;
  const c = Math.cos(a);
  const s = Math.sin(a);
  return { x: dx * c - dy * s, y: dx * s + dy * c };
}

export function pixelToWorld(px: number, py: number): { x: number; y: number } {
  const s = SITE_SCENE;
  const fx = s.originX + px * s.gsd;
  const fy = s.originY + py * s.gsd;
  const cx = s.originX + s.widthM / 2;
  const cy = s.originY + s.heightM / 2;
  const r = rotClockwise(fx - cx, fy - cy, -s.droneYawDeg);
  return { x: cx + r.x, y: cy + r.y };
}

function colourAt(x: number, y: number, ix: number, iy: number): RGB {
  const s = SITE_SCENE;
  const gate =
    Math.abs(y - s.lot.y0) <= s.fenceHalfM + 0.02 && x >= s.driveway.x0 - 0.05 && x <= s.driveway.x1 + 0.05;
  if (!gate && distToRectEdge(x, y, s.lot) <= s.fenceHalfM) return jitter(SWATCH.fence, ix, iy, 5);

  const car = s.car;
  if (Math.abs(x - car.x) <= car.w / 2 && Math.abs(y - car.y) <= car.h / 2) return jitter(SWATCH.car, ix, iy, 6);

  if (Math.hypot(x - s.shrub.x, y - s.shrub.y) <= s.shrub.r) return jitter(SWATCH.tree, ix, iy, 7);

  for (const tree of s.trees) {
    if (Math.hypot(x - tree.x, y - tree.y) <= tree.r) return jitter(SWATCH.tree, ix, iy, 8);
  }
  if (inRect(x, y, s.pool)) return jitter(SWATCH.pool, ix, iy, 7);
  if (inRect(x, y, s.deck)) return jitter(SWATCH.deck, ix, iy, 7);
  if (inRect(x, y, s.granny)) return jitter(SWATCH.roof, ix, iy, 6);
  if (inRect(x, y, HOUSE_ROOF)) {
    const panel = Math.floor((x - HOUSE_ROOF.x0) / 0.9) % 2 === 0 ? 4 : -3;
    const base = SWATCH.roof;
    return jitter([base[0] + panel, base[1] + panel, base[2] + panel], ix, iy, 5);
  }
  if (inRect(x, y, s.driveway)) return jitter(SWATCH.driveway, ix, iy, 6);
  if (inRect(x, y, s.garden)) return jitter(SWATCH.garden, ix, iy, 7);
  if (inRect(x, y, s.lot)) {
    const stripe = Math.sin(y * 7.5) * 7;
    const base = SWATCH.lawn;
    return jitter([base[0], base[1] + stripe, base[2]], ix, iy, 6);
  }

  const neighbourWest = { x0: -4.2, y0: 8, x1: -1.3, y1: 18 };
  const neighbourEast = { x0: 22.2, y0: 6, x1: 24.4, y1: 16 };
  if (inRect(x, y, neighbourWest) || inRect(x, y, neighbourEast)) return jitter(SWATCH.neighbour, ix, iy, 6);

  if (y < s.lot.y0 - 0.35 && y > s.lot.y0 - 1.5 && x > s.lot.x0 - 1 && x < s.lot.x1 + 1) {
    return jitter(SWATCH.path, ix, iy, 5);
  }
  return jitter(SWATCH.street, ix, iy, 5);
}

export async function generateSiteJpeg(options: SiteImageOptions = {}): Promise<Buffer> {
  const s = SITE_SCENE;
  const width = Math.round(s.widthM / s.gsd);
  const height = Math.round(s.heightM / s.gsd);
  const raw = Buffer.alloc(width * height * 3);
  for (let py = 0; py < height; py++) {
    for (let px = 0; px < width; px++) {
      const world = pixelToWorld(px + 0.5, py + 0.5);
      const rgb = colourAt(world.x, world.y, px, py);
      const i = (py * width + px) * 3;
      raw[i] = rgb[0];
      raw[i + 1] = rgb[1];
      raw[i + 2] = rgb[2];
    }
  }
  const jpeg = await sharp(raw, { raw: { width, height, channels: 3 } })
    .jpeg({ quality: 93, chromaSubsampling: "4:4:4" })
    .toBuffer();
  const pitch = options.gimbalPitch === undefined ? -90 : options.gimbalPitch;
  return writeDroneJpeg(jpeg, {
    width,
    altitudeM: s.altitudeM,
    focalMm: s.focalMm,
    sensorMm: s.sensorMm,
    lat: s.gps.lat,
    lon: s.gps.lon,
    flightYawDeg: s.imageUpBearingDeg,
    gimbalPitchDeg: pitch,
  });
}

export const SAMPLE_FOOTPRINT = {
  width: SITE_SCENE.house.x1 - SITE_SCENE.house.x0,
  depth: SITE_SCENE.house.y1 - SITE_SCENE.house.y0,
};
