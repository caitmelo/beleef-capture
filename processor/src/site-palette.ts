/** Shared paint / classify colours. Kept apart so JPEG noise still lands on the right class. */
export const SWATCH = {
  lawn: [106, 148, 72],
  tree: [28, 78, 36],
  garden: [142, 118, 70],
  roof: [90, 94, 102],
  driveway: [198, 196, 190],
  pool: [36, 132, 196],
  deck: [186, 108, 48],
  fence: [22, 18, 16],
  car: [186, 36, 40],
  street: [64, 64, 68],
  neighbour: [156, 74, 58],
  path: [168, 146, 118],
} as const;

export type SwatchName = keyof typeof SWATCH;

export const CLASS_ID: Record<SwatchName | "other", number> = {
  other: 0,
  lawn: 1,
  tree: 2,
  garden: 3,
  roof: 4,
  driveway: 5,
  pool: 6,
  deck: 7,
  fence: 8,
  car: 9,
  street: 10,
  neighbour: 11,
  path: 12,
};

const ENTRIES = (Object.keys(SWATCH) as SwatchName[]).map((name) => ({
  id: CLASS_ID[name],
  name,
  rgb: SWATCH[name],
}));

export function classifyRgb(r: number, g: number, b: number): number {
  let best = 0;
  let bestD = 70 * 70;
  for (const entry of ENTRIES) {
    const dr = r - entry.rgb[0];
    const dg = g - entry.rgb[1];
    const db = b - entry.rgb[2];
    const d = dr * dr + dg * dg + db * db;
    if (d < bestD) {
      bestD = d;
      best = entry.id;
    }
  }
  return best;
}
