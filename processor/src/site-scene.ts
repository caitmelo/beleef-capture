/**
 * Authored Cremorne lot used only to paint the sample photo and to score detection.
 * The detector must not import this module.
 */
export type RectM = { x0: number; y0: number; x1: number; y1: number };

export const EAVES_M = 0.4;

export const SITE_SCENE = {
  lot: { x0: 0, y0: 0, x1: 20.4, y1: 35.2 } satisfies RectM,
  house: { x0: 1.5, y0: 6.8, x1: 15.3, y1: 17.3 } satisfies RectM,
  driveway: { x0: 16.05, y0: 0.15, x1: 19.35, y1: 15.6 } satisfies RectM,
  pool: { x0: 10.4, y0: 22.6, x1: 15.6, y1: 27.4 } satisfies RectM,
  deck: { x0: 3.2, y0: 17.85, x1: 12.4, y1: 20.6 } satisfies RectM,
  granny: { x0: 15.9, y0: 28.6, x1: 19.8, y1: 33.4 } satisfies RectM,
  garden: { x0: 0.55, y0: 19.4, x1: 9.4, y1: 34.4 } satisfies RectM,
  trees: [
    { x: 2.5, y: 21.6, r: 1.55 },
    { x: 6.6, y: 22.8, r: 1.45 },
    { x: 2.8, y: 27.2, r: 1.7 },
    { x: 7.2, y: 28.6, r: 1.4 },
    { x: 4.0, y: 32.5, r: 1.6 },
    { x: 11.2, y: 32.0, r: 1.5 },
  ],
  shrub: { x: 18.35, y: 20.9, r: 0.72 },
  car: { x: 17.7, y: 7.2, w: 1.7, h: 4.1 },
  /** Metres per original pixel. The EXIF altitude is intentionally ~6% higher. */
  gsd: 0.02,
  originX: -4.5,
  originY: -6,
  widthM: 29,
  heightM: 46,
  droneYawDeg: 5,
  lotBearingDeg: 12,
  /** Compass bearing of image-up before the lot is squared. lot bearing + drone yaw. */
  imageUpBearingDeg: 17,
  exifGsd: 0.0212,
  altitudeM: 21.518,
  focalMm: 6.72,
  sensorMm: 9.6,
  fenceHalfM: 0.08,
  gps: { lat: -33.8275, lon: 151.2278 },
};

export function expandRect(r: RectM, m: number): RectM {
  return { x0: r.x0 - m, y0: r.y0 - m, x1: r.x1 + m, y1: r.y1 + m };
}

export const HOUSE_ROOF = expandRect(SITE_SCENE.house, EAVES_M);
