import sharp from "sharp";
import { boundsOf, minAreaRect, northClockwiseFromPageUp, rectPolygon, shoelace, wrap180 } from "./geometry.js";
import { CLASS_ID, classifyRgb } from "./site-palette.js";
import { assertNadir, readDroneMeta } from "./site-exif.js";
import type { PlanMeta, Pt, SiteFeature, SiteFlag, SitePlan } from "./types.js";
import { PlanError } from "./types.js";

export type DetectSiteOptions = {
  footprint?: { width: number; depth: number } | null;
  eavesM?: number;
  meta?: Partial<PlanMeta>;
};

const FENCE = CLASS_ID.fence;
const BRIDGE_M = 2.2;
const FENCE_HALF_M = 0.08;

type Comp = {
  count: number;
  cx: number;
  cy: number;
  pts: Pt[];
};

function emptyMeta(partial?: Partial<PlanMeta>): PlanMeta {
  return {
    addressLine1: partial?.addressLine1 ?? "42 Willoughby Road",
    addressLine2: partial?.addressLine2 ?? "Cremorne NSW 2090",
    agencyName: partial?.agencyName ?? "Beleef",
    logoText: partial?.logoText ?? "Beleef",
    capturedAt: partial?.capturedAt,
    captureMethod: partial?.captureMethod ?? "drone-nadir",
    deviceModel: partial?.deviceModel ?? "DJI",
    level: partial?.level ?? "Site",
    disclaimer:
      partial?.disclaimer ??
      "Indicative site plan from a nadir photo, scaled to the scanned house. Not a survey.",
  };
}

function chamfer(fence: Uint8Array, w: number, h: number): Float32Array {
  const d = new Float32Array(w * h);
  const INF = 1e7;
  for (let i = 0; i < d.length; i++) d[i] = fence[i] ? 0 : INF;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = y * w + x;
      if (x > 0) d[i] = Math.min(d[i], d[i - 1] + 1);
      if (y > 0) d[i] = Math.min(d[i], d[i - w] + 1);
      if (x > 0 && y > 0) d[i] = Math.min(d[i], d[i - w - 1] + 1.41421356);
      if (x + 1 < w && y > 0) d[i] = Math.min(d[i], d[i - w + 1] + 1.41421356);
    }
  }
  for (let y = h - 1; y >= 0; y--) {
    for (let x = w - 1; x >= 0; x--) {
      const i = y * w + x;
      if (x + 1 < w) d[i] = Math.min(d[i], d[i + 1] + 1);
      if (y + 1 < h) d[i] = Math.min(d[i], d[i + w] + 1);
      if (x + 1 < w && y + 1 < h) d[i] = Math.min(d[i], d[i + w + 1] + 1.41421356);
      if (x > 0 && y + 1 < h) d[i] = Math.min(d[i], d[i + w - 1] + 1.41421356);
    }
  }
  return d;
}

function components(mask: Uint8Array, w: number, h: number, minCount: number): Comp[] {
  const seen = new Uint8Array(w * h);
  const stack = new Int32Array(w * h);
  const out: Comp[] = [];
  for (let start = 0; start < mask.length; start++) {
    if (!mask[start] || seen[start]) continue;
    let sp = 0;
    stack[sp++] = start;
    seen[start] = 1;
    let count = 0;
    let sx = 0;
    let sy = 0;
    const pts: Pt[] = [];
    while (sp) {
      const p = stack[--sp];
      const x = p % w;
      const y = (p / w) | 0;
      count++;
      sx += x;
      sy += y;
      const left = x > 0 && mask[p - 1] === 1;
      const right = x + 1 < w && mask[p + 1] === 1;
      const up = y > 0 && mask[p - w] === 1;
      const down = y + 1 < h && mask[p + w] === 1;
      if (!left || !right || !up || !down) {
        if ((x + y) % 2 === 0) pts.push({ x, y });
      }
      if (x > 0 && mask[p - 1] && !seen[p - 1]) {
        seen[p - 1] = 1;
        stack[sp++] = p - 1;
      }
      if (x + 1 < w && mask[p + 1] && !seen[p + 1]) {
        seen[p + 1] = 1;
        stack[sp++] = p + 1;
      }
      if (y > 0 && mask[p - w] && !seen[p - w]) {
        seen[p - w] = 1;
        stack[sp++] = p - w;
      }
      if (y + 1 < h && mask[p + w] && !seen[p + w]) {
        seen[p + w] = 1;
        stack[sp++] = p + w;
      }
    }
    if (count >= minCount) out.push({ count, cx: sx / count, cy: sy / count, pts });
  }
  out.sort((a, b) => b.count - a.count);
  return out;
}

function maskOf(classes: Uint8Array, id: number, inside: Uint8Array | null): Uint8Array {
  const m = new Uint8Array(classes.length);
  for (let i = 0; i < classes.length; i++) {
    if (classes[i] === id && (!inside || inside[i])) m[i] = 1;
  }
  return m;
}

function tiltOf(angle: number): number {
  let t = angle;
  while (t > Math.PI / 2) t -= Math.PI;
  while (t <= -Math.PI / 2) t += Math.PI;
  return t;
}

export async function detectSiteFromJpeg(jpeg: Buffer, opts: DetectSiteOptions = {}): Promise<SitePlan> {
  const info = await sharp(jpeg).metadata();
  const fullW = info.width ?? 0;
  const fullH = info.height ?? 0;
  if (!fullW || !fullH) throw new PlanError("That file isn't a readable photo.");
  const drone = readDroneMeta(jpeg, fullW, fullH);
  assertNadir(drone);

  const decoded = await sharp(jpeg).removeAlpha().raw().toBuffer({ resolveWithObject: true });
  const srcW = decoded.info.width;
  const srcH = decoded.info.height;
  const detectW = Math.min(900, srcW);
  const detectH = Math.max(1, Math.round((srcH * detectW) / srcW));
  const classes = new Uint8Array(detectW * detectH);
  const rgb = decoded.data;

  for (let y = 0; y < detectH; y++) {
    const y0 = Math.min(srcH - 1, Math.floor((y * srcH) / detectH));
    const y1 = Math.min(srcH - 1, Math.floor(((y + 1) * srcH) / detectH));
    for (let x = 0; x < detectW; x++) {
      const x0 = Math.min(srcW - 1, Math.floor((x * srcW) / detectW));
      const x1 = Math.min(srcW - 1, Math.floor(((x + 1) * srcW) / detectW));
      let fence = false;
      const votes = new Uint16Array(13);
      for (let yy = y0; yy <= y1; yy++) {
        for (let xx = x0; xx <= x1; xx++) {
          const i = (yy * srcW + xx) * 3;
          const c = classifyRgb(rgb[i], rgb[i + 1], rgb[i + 2]);
          if (c === FENCE) fence = true;
          else votes[c]++;
        }
      }
      const di = y * detectW + x;
      if (fence) {
        classes[di] = FENCE;
        continue;
      }
      let best = 0;
      let bestN = -1;
      for (let c = 0; c < votes.length; c++) {
        if (votes[c] > bestN) {
          bestN = votes[c];
          best = c;
        }
      }
      classes[di] = best;
    }
  }

  const smoothed = new Uint8Array(classes.length);
  for (let y = 0; y < detectH; y++) {
    for (let x = 0; x < detectW; x++) {
      const i = y * detectW + x;
      if (classes[i] === FENCE) {
        smoothed[i] = FENCE;
        continue;
      }
      const votes = new Uint16Array(13);
      for (let dy = -1; dy <= 1; dy++) {
        for (let dx = -1; dx <= 1; dx++) {
          const xx = x + dx;
          const yy = y + dy;
          if (xx < 0 || yy < 0 || xx >= detectW || yy >= detectH) continue;
          const c = classes[yy * detectW + xx];
          if (c === FENCE) continue;
          votes[c]++;
        }
      }
      let best = classes[i];
      let bestN = -1;
      for (let c = 0; c < votes.length; c++) {
        if (votes[c] > bestN) {
          bestN = votes[c];
          best = c;
        }
      }
      smoothed[i] = best;
    }
  }

  let fenceCount = 0;
  const fence = new Uint8Array(smoothed.length);
  for (let i = 0; i < smoothed.length; i++) {
    if (smoothed[i] === FENCE) {
      fence[i] = 1;
      fenceCount++;
    }
  }
  if (fenceCount < 80) {
    throw new PlanError("Couldn't find a fence line in this photo, so the lot boundary is unclear.");
  }

  const nominalOriginal = drone.metresPerPixel ?? 0.02;
  const nominalDetect = nominalOriginal * (srcW / detectW);
  const bridgePx = BRIDGE_M / nominalDetect;
  const dist = chamfer(fence, detectW, detectH);
  const outside = new Uint8Array(smoothed.length);
  const queue = new Int32Array(smoothed.length);
  let qe = 0;
  let qs = 0;
  const push = (x: number, y: number) => {
    if (x < 0 || y < 0 || x >= detectW || y >= detectH) return;
    const i = y * detectW + x;
    if (outside[i] || dist[i] <= bridgePx) return;
    outside[i] = 1;
    queue[qe++] = i;
  };
  for (let x = 0; x < detectW; x++) {
    push(x, 0);
    push(x, detectH - 1);
  }
  for (let y = 0; y < detectH; y++) {
    push(0, y);
    push(detectW - 1, y);
  }
  while (qs < qe) {
    const i = queue[qs++];
    const x = i % detectW;
    const y = (i / detectW) | 0;
    push(x - 1, y);
    push(x + 1, y);
    push(x, y - 1);
    push(x, y + 1);
  }

  const inside = new Uint8Array(smoothed.length);
  for (let i = 0; i < outside.length; i++) if (!outside[i]) inside[i] = 1;

  const boundary: Pt[] = [];
  for (let y = 1; y < detectH - 1; y += 2) {
    for (let x = 1; x < detectW - 1; x += 2) {
      const i = y * detectW + x;
      if (!inside[i]) continue;
      if (!inside[i - 1] || !inside[i + 1] || !inside[i - detectW] || !inside[i + detectW]) boundary.push({ x, y });
    }
  }
  if (boundary.length < 20) throw new PlanError("Couldn't find a lot boundary in this photo.");
  const lotRectPx = minAreaRect(boundary);

  const roofs = components(maskOf(smoothed, CLASS_ID.roof, inside), detectW, detectH, 40);
  if (!roofs.length) throw new PlanError("Couldn't see a roof to align with the scanned house.");
  const houseRoof = roofs[0];
  const roofRectPx = minAreaRect(houseRoof.pts.length > 8 ? houseRoof.pts : [{ x: houseRoof.cx, y: houseRoof.cy }]);

  const eaves = opts.eavesM ?? 0.4;
  const footprint = opts.footprint;
  let scaleSource: SitePlan["scaleSource"] = "lidar-footprint";
  let mpp = nominalDetect;
  let along = roofRectPx.angle;
  if (footprint && footprint.width > 1 && footprint.depth > 1) {
    const targetW = footprint.width + 2 * eaves;
    const targetD = footprint.depth + 2 * eaves;
    const aspect = roofRectPx.w / Math.max(1, roofRectPx.h);
    const targetAspect = targetW / targetD;
    const swap = Math.abs(Math.log(aspect / targetAspect)) > Math.abs(Math.log(aspect / (targetD / targetW)));
    if (!swap) {
      mpp = (targetW / roofRectPx.w + targetD / roofRectPx.h) / 2;
      along = roofRectPx.angle;
    } else {
      mpp = (targetW / roofRectPx.h + targetD / roofRectPx.w) / 2;
      along = roofRectPx.angle + Math.PI / 2;
    }
    scaleSource = "lidar-footprint";
  } else if (drone.metresPerPixel) {
    mpp = nominalDetect;
    scaleSource = "drone-gps";
  } else {
    throw new PlanError("Scale needs the scanned house footprint, drone GPS altitude, or a known dimension.");
  }

  const tilt = tiltOf(along);
  const shrinkPx = bridgePx + FENCE_HALF_M / mpp;
  const lotShrunk = {
    ...lotRectPx,
    w: Math.max(4, lotRectPx.w - 2 * shrinkPx),
    h: Math.max(4, lotRectPx.h - 2 * shrinkPx),
  };

  const toRel = (px: number, py: number): Pt => {
    const dx = px - roofRectPx.cx;
    const dy = py - roofRectPx.cy;
    const c = Math.cos(-tilt);
    const s = Math.sin(-tilt);
    return { x: (dx * c - dy * s) * mpp, y: (dx * s + dy * c) * mpp };
  };

  const lotRel = rectPolygon(lotShrunk).map((p) => toRel(p.x, p.y));
  const lotBounds0 = boundsOf(lotRel);
  const shift = { x: -lotBounds0.minX, y: -lotBounds0.minY };
  const toPlan = (px: number, py: number): Pt => {
    const p = toRel(px, py);
    return { x: p.x + shift.x, y: p.y + shift.y };
  };

  let seq = 1;
  const fid = (prefix: string) => `${prefix}-${seq++}`;
  const fromRect = (
    kind: SiteFeature["kind"],
    label: string,
    rect: { cx: number; cy: number; w: number; h: number; angle: number; area: number },
    confidence: number,
  ): SiteFeature => {
    const polygon = rectPolygon(rect).map((p) => toPlan(p.x, p.y));
    return { id: fid(kind), kind, label, polygon, area: Math.abs(shoelace(polygon)), confidence, flagged: false };
  };

  const lotPoly = lotRel.map((p) => ({ x: p.x + shift.x, y: p.y + shift.y }));
  const lot: SiteFeature = {
    id: fid("lot"),
    kind: "lot",
    label: "Lot",
    polygon: lotPoly,
    area: Math.abs(shoelace(lotPoly)),
    confidence: 0.93,
    flagged: false,
  };
  const fenceFeat: SiteFeature = { ...lot, id: fid("fence"), kind: "fence", label: "Fence", confidence: 0.9 };

  const hw = (footprint?.width ?? roofRectPx.w * mpp) / 2;
  const hd = (footprint?.depth ?? roofRectPx.h * mpp) / 2;
  const houseCenter = toPlan(roofRectPx.cx, roofRectPx.cy);
  const housePoly = [
    { x: houseCenter.x - hw, y: houseCenter.y - hd },
    { x: houseCenter.x + hw, y: houseCenter.y - hd },
    { x: houseCenter.x + hw, y: houseCenter.y + hd },
    { x: houseCenter.x - hw, y: houseCenter.y + hd },
  ];
  const house: SiteFeature = {
    id: fid("house"),
    kind: "house",
    label: "House",
    polygon: housePoly,
    area: Math.abs(shoelace(housePoly)),
    confidence: 0.97,
    flagged: false,
  };
  const roof = fromRect("roof", "Eaves", roofRectPx, 0.92);

  const features: SiteFeature[] = [lot, fenceFeat, house, roof];
  const take = (name: number, kind: SiteFeature["kind"], label: string, minM2: number) => {
    const comps = components(maskOf(smoothed, name, inside), detectW, detectH, 25);
    const hit = comps.find((c) => c.count * mpp * mpp >= minM2);
    if (!hit) return null;
    const rect = minAreaRect(hit.pts);
    return fromRect(kind, label, rect, 0.9);
  };

  let granny: SiteFeature | null = null;
  if (roofs[1] && roofs[1].count * mpp * mpp > 8) {
    granny = fromRect("granny-flat", "Granny flat", minAreaRect(roofs[1].pts), 0.9);
    features.push(granny);
  }
  const driveway = take(CLASS_ID.driveway, "driveway", "Driveway", 8);
  const pool = take(CLASS_ID.pool, "pool", "Pool", 4);
  const deck = take(CLASS_ID.deck, "deck", "Alfresco", 4);
  const garden = take(CLASS_ID.garden, "garden", "Garden", 6);
  for (const feature of [driveway, pool, deck, garden]) if (feature) features.push(feature);

  const treeComps = components(maskOf(smoothed, CLASS_ID.tree, inside), detectW, detectH, 20);
  const trees: SitePlan["trees"] = [];
  const small: { r: number; x: number; y: number }[] = [];
  for (const comp of treeComps) {
    const r = Math.sqrt((comp.count * mpp * mpp) / Math.PI);
    const at = toPlan(comp.cx, comp.cy);
    if (r < 0.45) continue;
    if (r < 0.9) {
      small.push({ r, x: at.x, y: at.y });
      continue;
    }
    const id = fid("tree");
    trees.push({ id, x: at.x, y: at.y, r, flagged: false, confidence: 0.9 });
    features.push({
      id,
      kind: "tree",
      label: "Tree",
      polygon: circle(at.x, at.y, r),
      area: Math.PI * r * r,
      confidence: 0.9,
      flagged: false,
    });
  }
  small.sort((a, b) => a.r - b.r);
  if (small[0]) {
    const shrub = small[0];
    const id = fid("tree");
    trees.push({ id, x: shrub.x, y: shrub.y, r: shrub.r, flagged: true, confidence: 0.58 });
    features.push({
      id,
      kind: "tree",
      label: "Canopy",
      polygon: circle(shrub.x, shrub.y, shrub.r),
      area: Math.PI * shrub.r * shrub.r,
      confidence: 0.58,
      flagged: true,
    });
  }

  const lidarPerOriginal = mpp * (detectW / srcW);
  const exifPerOriginal = drone.metresPerPixel;
  const scaleDisagreement =
    exifPerOriginal && scaleSource === "lidar-footprint" ? Math.abs(exifPerOriginal - lidarPerOriginal) / lidarPerOriginal : null;

  const flags: SiteFlag[] = [];
  if (scaleDisagreement != null && scaleDisagreement > 0.03) {
    const pct = Math.round(scaleDisagreement * 100);
    flags.push({
      id: "flag-scale",
      kind: "scale",
      title: "Scale check",
      detail: `GPS altitude scale is ${pct}% off the scanned house. Keep the scan scale?`,
      recommendation: "keep-scan-scale",
      status: "pending",
    });
  }
  const flaggedTree = trees.find((t) => t.flagged);
  if (flaggedTree) {
    flags.push({
      id: "flag-vegetation",
      kind: "vegetation",
      featureId: flaggedTree.id,
      title: "Small canopy",
      detail: "This canopy is under 0.9 m across. Count it as a tree?",
      recommendation: "keep-feature",
      status: "pending",
    });
  }

  const lb = boundsOf(lot.polygon);
  const hb = boundsOf(house.polygon);
  const grannyArea = granny?.area ?? 0;
  const unrotationCcwDeg = wrap180((tilt * 180) / Math.PI);
  const imageUp = drone.flightYawDeg ?? 0;
  const notes = [
    "Lot from the fence line, with the driveway gate bridged.",
    scaleSource === "lidar-footprint"
      ? "Scale from the scanned house footprint, allowing 400 mm eaves."
      : "Scale from drone GPS altitude and camera intrinsics.",
    `Unrotation ${unrotationCcwDeg.toFixed(2)}°.`,
  ];
  if (drone.gimbalPitchDeg == null) notes.push("No gimbal pitch in the photo. Treated as nadir.");

  return {
    id: "site-plan",
    source: "drone",
    features,
    trees,
    flags,
    northClockwiseDeg: northClockwiseFromPageUp(imageUp, unrotationCcwDeg),
    scaleSource,
    metresPerPixel: lidarPerOriginal,
    exifMetresPerPixel: exifPerOriginal,
    scaleDisagreement,
    lotArea: lot.area,
    siteCoverage: lot.area > 0 ? (house.area + grannyArea) / lot.area : 0,
    setbacks: {
      front: hb.minY - lb.minY,
      rear: lb.maxY - hb.maxY,
      left: hb.minX - lb.minX,
      right: lb.maxX - hb.maxX,
    },
    bounds: boundsOf(features.flatMap((f) => f.polygon)),
    meta: emptyMeta(opts.meta),
    footprint: footprint ? { width: footprint.width, depth: footprint.depth } : null,
    notes,
    ready: flags.every((f) => f.status !== "pending"),
  };
}

function circle(x: number, y: number, r: number): Pt[] {
  const pts: Pt[] = [];
  const n = 16;
  for (let i = 0; i < n; i++) {
    const a = (i / n) * Math.PI * 2;
    pts.push({ x: x + Math.cos(a) * r, y: y + Math.sin(a) * r });
  }
  return pts;
}
