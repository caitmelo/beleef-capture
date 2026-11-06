import sharp from "sharp";
import { boundsOf, centroid, minAreaRect, pointInPoly, rectPolygon, shoelace } from "./geometry.js";
import type { PlanMeta, Pt, SiteFeature, SiteFlag, SitePlan } from "./types.js";
import { PlanError } from "./types.js";

export type LonLat = { lon: number; lat: number };

export type SatelliteImage = {
  jpeg: Buffer;
  /** minLon, minLat, maxLon, maxLat */
  bbox: [number, number, number, number];
  width: number;
  height: number;
  provider: string;
};

export type SatelliteParcel = {
  ring: LonLat[];
  label: string;
};

export type SatelliteBuildInput = {
  address: string;
  footprint: { width: number; depth: number };
  northClockwiseDeg?: number;
  meta?: Partial<PlanMeta>;
  /** Injected by tests. Live builds geocode the address. */
  located?: { lon: number; lat: number; label: string };
  /** Injected by tests. Live builds fetch aerial imagery. */
  image?: SatelliteImage;
  /** `null` means no parcel was found. Omit to query the cadastre. */
  parcel?: SatelliteParcel | null;
};

const M_PER_DEG_LAT = 110540;

function metresPerDegLon(lat: number) {
  return 111320 * Math.cos((lat * Math.PI) / 180);
}

function toPlan(lon: number, lat: number, bbox: SatelliteImage["bbox"], mLon: number, mLat: number): Pt {
  const [minLon, , , maxLat] = bbox;
  return { x: (lon - minLon) * mLon, y: (maxLat - lat) * mLat };
}

function orientedRect(cx: number, cy: number, width: number, depth: number, clockwiseRad: number): Pt[] {
  const hx = width / 2;
  const hy = depth / 2;
  const c = Math.cos(clockwiseRad);
  const s = Math.sin(clockwiseRad);
  return [
    [-hx, -hy],
    [hx, -hy],
    [hx, hy],
    [-hx, hy],
  ].map(([x, y]) => ({ x: cx + x * c - y * s, y: cy + x * s + y * c }));
}

function distToSegment(p: Pt, a: Pt, b: Pt) {
  const dx = b.x - a.x;
  const dy = b.y - a.y;
  const l2 = dx * dx + dy * dy;
  if (l2 === 0) return Math.hypot(p.x - a.x, p.y - a.y);
  let t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2;
  t = Math.max(0, Math.min(1, t));
  return Math.hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy));
}

function distToPoly(p: Pt, poly: Pt[]) {
  if (poly.length >= 3 && pointInPoly(p, poly)) return 0;
  let best = Infinity;
  for (let i = 0; i < poly.length; i++) best = Math.min(best, distToSegment(p, poly[i], poly[(i + 1) % poly.length]));
  return best;
}

function fractionInside(poly: Pt[], container: Pt[]) {
  if (poly.length < 3) return 0;
  const samples = [centroid(poly), ...poly];
  const mid = (a: Pt, b: Pt) => ({ x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 });
  for (let i = 0; i < poly.length; i++) samples.push(mid(poly[i], poly[(i + 1) % poly.length]));
  const inside = samples.filter((p) => pointInPoly(p, container)).length;
  return inside / samples.length;
}

type PixelClass = "veg" | "water" | "roof" | "ground";

function classifyPixel(r: number, g: number, b: number): PixelClass {
  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  const sat = max === 0 ? 0 : (max - min) / max;
  if (g > r + 10 && g > b + 5 && g > 55) return "veg";
  if (b > 80 && b > r + 18 && b > g + 8) return "water";
  if (r > 115 && r > g + 12 && r > b + 12) return "roof";
  if (max > 125 && sat < 0.32) return "roof";
  return "ground";
}

type Blob = { count: number; pts: Pt[]; touchesHouse: boolean; klass: "roof" | "water" };

function collectBlobs(
  rgb: Buffer,
  width: number,
  height: number,
  mppX: number,
  mppY: number,
  lot: Pt[],
  house: Pt[],
): (Blob & { area: number })[] {
  const step = Math.max(1, Math.round(Math.max(width, height) / 480));
  const cols = Math.ceil(width / step);
  const rows = Math.ceil(height / step);
  const mask = new Uint8Array(cols * rows);
  const klassAt = new Uint8Array(cols * rows);
  for (let gy = 0; gy < rows; gy++) {
    const py = Math.min(height - 1, gy * step);
    for (let gx = 0; gx < cols; gx++) {
      const px = Math.min(width - 1, gx * step);
      const plan = { x: (px + 0.5) * mppX, y: (py + 0.5) * mppY };
      if (!pointInPoly(plan, lot) || distToPoly(plan, house) < 0.45) continue;
      const i = (py * width + px) * 3;
      const klass = classifyPixel(rgb[i], rgb[i + 1], rgb[i + 2]);
      if (klass !== "roof" && klass !== "water") continue;
      const cell = gy * cols + gx;
      mask[cell] = 1;
      klassAt[cell] = klass === "water" ? 2 : 1;
    }
  }

  const seen = new Uint8Array(mask.length);
  const blobs: Blob[] = [];
  const stack: number[] = [];
  for (let start = 0; start < mask.length; start++) {
    if (!mask[start] || seen[start]) continue;
    stack.length = 0;
    stack.push(start);
    seen[start] = 1;
    let count = 0;
    let water = 0;
    let touches = false;
    const pts: Pt[] = [];
    while (stack.length) {
      const cell = stack.pop()!;
      count++;
      if (klassAt[cell] === 2) water++;
      const gx = cell % cols;
      const gy = (cell / cols) | 0;
      const px = Math.min(width - 1, gx * step);
      const py = Math.min(height - 1, gy * step);
      const plan = { x: (px + 0.5) * mppX, y: (py + 0.5) * mppY };
      if (distToPoly(plan, house) < 1.6) touches = true;
      if ((gx + gy) % 2 === 0) pts.push(plan);
      const neighbours = [
        gx > 0 ? cell - 1 : -1,
        gx + 1 < cols ? cell + 1 : -1,
        gy > 0 ? cell - cols : -1,
        gy + 1 < rows ? cell + cols : -1,
      ];
      for (const next of neighbours) {
        if (next >= 0 && mask[next] && !seen[next]) {
          seen[next] = 1;
          stack.push(next);
        }
      }
    }
    blobs.push({ count, pts, touchesHouse: touches, klass: water > count / 2 ? "water" : "roof" });
  }
  const pixelArea = mppX * mppY * step * step;
  return blobs
    .map((blob) => ({ ...blob, area: blob.count * pixelArea }))
    .filter((blob) => blob.area >= 3.5 && blob.area <= 90 && blob.pts.length >= 4)
    .sort((a, b) => b.area - a.area) as (Blob & { area: number })[];
}

function roofCoverage(
  rgb: Buffer,
  width: number,
  height: number,
  mppX: number,
  mppY: number,
  house: Pt[],
) {
  let total = 0;
  let roof = 0;
  const step = 2;
  for (let py = 0; py < height; py += step) {
    for (let px = 0; px < width; px += step) {
      const plan = { x: (px + 0.5) * mppX, y: (py + 0.5) * mppY };
      if (!pointInPoly(plan, house)) continue;
      total++;
      const i = (py * width + px) * 3;
      if (classifyPixel(rgb[i], rgb[i + 1], rgb[i + 2]) === "roof") roof++;
    }
  }
  return total ? roof / total : 0;
}

async function readImage(jpeg: Buffer) {
  const decoded = await sharp(jpeg).removeAlpha().raw().toBuffer({ resolveWithObject: true });
  return { rgb: decoded.data, width: decoded.info.width, height: decoded.info.height };
}

function emptyMeta(partial: Partial<PlanMeta> | undefined, provider: string): PlanMeta {
  return {
    addressLine1: partial?.addressLine1 ?? "Untitled scan",
    addressLine2: partial?.addressLine2 ?? "",
    agencyName: partial?.agencyName ?? "Beleef",
    logoText: partial?.logoText ?? "Beleef",
    capturedAt: partial?.capturedAt,
    captureMethod: `satellite:${provider}`,
    deviceModel: partial?.deviceModel,
    level: "Site",
    trueNorthClockwiseFromPlanUpDeg: partial?.trueNorthClockwiseFromPlanUpDeg,
    cameraFacingHeadingDeg: partial?.cameraFacingHeadingDeg,
    disclaimer:
      "House from the LiDAR scan. Lot checked against the boundary. Patios and sheds from satellite stay dashed until confirmed. Not a survey.",
  };
}

export async function geocodeAddress(address: string): Promise<{ lon: number; lat: number; label: string }> {
  const query = address.trim();
  if (query.length < 6 || /^untitled\b/i.test(query)) {
    throw new PlanError("Add a street address before using satellite.");
  }
  const url = new URL("https://geocode.arcgis.com/arcgis/rest/services/World/GeocodeServer/findAddressCandidates");
  url.searchParams.set("SingleLine", query);
  url.searchParams.set("countryCode", "AUS");
  url.searchParams.set("category", "Address");
  url.searchParams.set("maxLocations", "1");
  url.searchParams.set("f", "json");
  const response = await fetch(url, { signal: AbortSignal.timeout(12000) });
  if (!response.ok) throw new PlanError("The address search didn't answer. Upload a drone photo, or try satellite again.");
  const body = (await response.json()) as {
    candidates?: { address?: string; score?: number; location?: { x: number; y: number } }[];
  };
  const hit = body.candidates?.[0];
  if (!hit?.location || (hit.score ?? 0) < 80) {
    throw new PlanError("Couldn't find that address. Check the street and suburb, or upload a drone photo.");
  }
  return { lon: hit.location.x, lat: hit.location.y, label: hit.address || query };
}

async function queryLots(lon: number, lat: number, distanceM: number) {
  const url = new URL(
    "https://portal.spatial.nsw.gov.au/server/rest/services/NSW_Land_Parcel_Property_Theme_multiCRS/FeatureServer/8/query",
  );
  url.searchParams.set("geometry", `${lon},${lat}`);
  url.searchParams.set("geometryType", "esriGeometryPoint");
  url.searchParams.set("inSR", "4326");
  url.searchParams.set("outSR", "4326");
  url.searchParams.set("spatialRel", "esriSpatialRelIntersects");
  if (distanceM > 0) {
    url.searchParams.set("distance", String(distanceM));
    url.searchParams.set("units", "esriSRUnit_Meter");
  }
  url.searchParams.set("outFields", "lotnumber,planlabel");
  url.searchParams.set("returnGeometry", "true");
  url.searchParams.set("resultRecordCount", "8");
  url.searchParams.set("f", "json");
  const response = await fetch(url, { signal: AbortSignal.timeout(12000) });
  if (!response.ok) return [];
  const body = (await response.json()) as {
    features?: { attributes?: { lotnumber?: string | null; planlabel?: string | null }; geometry?: { rings?: number[][][] } }[];
  };
  return body.features ?? [];
}

async function fetchGeoscape(located: { lon: number; lat: number }): Promise<SatelliteParcel | null> {
  const key = process.env.GEOSCAPE_API_KEY;
  if (!key) return null;
  try {
    const url = `https://api.geoscape.com.au/v1/landParcels?latitude=${located.lat}&longitude=${located.lon}`;
    const response = await fetch(url, {
      headers: { Authorization: key, Accept: "application/json" },
      signal: AbortSignal.timeout(8000),
    });
    if (!response.ok) return null;
    const body = (await response.json()) as {
      features?: { geometry?: { coordinates?: number[][][] }; properties?: Record<string, unknown> }[];
    };
    const feature = body.features?.[0];
    const coords = feature?.geometry?.coordinates?.[0];
    if (!coords || coords.length < 4) return null;
    const ring = coords
      .map((pair) => ({ lon: Number(pair[0]), lat: Number(pair[1]) }))
      .filter((p) => Number.isFinite(p.lon) && Number.isFinite(p.lat));
    if (ring.length < 4) return null;
    const label = String(feature?.properties?.parcelId ?? feature?.properties?.cadastrePolygonPid ?? "Geoscape parcel");
    return { ring, label };
  } catch {
    return null;
  }
}

export async function fetchParcel(located: { lon: number; lat: number }): Promise<SatelliteParcel | null> {
  const geoscape = await fetchGeoscape(located);
  if (geoscape) return geoscape;
  const inNsw = located.lat < -28 && located.lat > -37.6 && located.lon > 140.9 && located.lon < 153.7;
  if (!inNsw) return null;
  const exact = await queryLots(located.lon, located.lat, 0);
  const features = exact.length ? exact : await queryLots(located.lon, located.lat, 30);
  const mLon = metresPerDegLon(located.lat);
  const origin = { lon: located.lon, lat: located.lat };
  const asPlan = (lon: number, lat: number): Pt => ({
    x: (lon - origin.lon) * mLon,
    y: (origin.lat - lat) * M_PER_DEG_LAT,
  });
  const here = { x: 0, y: 0 };
  let best: { parcel: SatelliteParcel; area: number; inside: boolean; dist: number } | null = null;
  for (const feature of features) {
    const ring = feature.geometry?.rings?.[0];
    if (!ring || ring.length < 4) continue;
    const lonLat = ring.map(([lon, lat]) => ({ lon, lat }));
    const poly = lonLat.map((p) => asPlan(p.lon, p.lat));
    const area = Math.abs(shoelace(poly));
    if (area < 20 || area > 20000) continue;
    const inside = pointInPoly(here, poly);
    const dist = distToPoly(here, poly);
    const label = [feature.attributes?.lotnumber, feature.attributes?.planlabel].filter(Boolean).join(" ").trim();
    const parcel = { ring: lonLat, label: label || "NSW lot" };
    const next = { parcel, area, inside, dist };
    if (!best) best = next;
    else if (next.inside !== best.inside) best = next.inside ? next : best;
    else if (next.inside && next.area < best.area) best = next;
    else if (!next.inside && next.dist < best.dist) best = next;
  }
  return best?.parcel ?? null;
}

async function fetchEsri(bbox: SatelliteImage["bbox"], width: number, height: number): Promise<Buffer> {
  const url = new URL("https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/export");
  url.searchParams.set("bbox", bbox.join(","));
  url.searchParams.set("bboxSR", "4326");
  url.searchParams.set("imageSR", "4326");
  url.searchParams.set("size", `${width},${height}`);
  url.searchParams.set("format", "jpg");
  url.searchParams.set("f", "image");
  const response = await fetch(url, { signal: AbortSignal.timeout(20000) });
  if (!response.ok) throw new PlanError("Satellite imagery didn't load. Upload a drone photo, or try again.");
  const jpeg = Buffer.from(await response.arrayBuffer());
  if (jpeg.length < 1000 || jpeg[0] !== 0xff || jpeg[1] !== 0xd8) {
    throw new PlanError("Satellite imagery didn't come back as a photo. Upload a drone photo, or try again.");
  }
  return jpeg;
}

async function fetchKeyedImagery(bbox: SatelliteImage["bbox"], width: number, height: number, center: LonLat): Promise<SatelliteImage | null> {
  const nearmap = process.env.NEARMAP_API_KEY;
  if (nearmap) {
    const radius = Math.max(20, Math.hypot((bbox[2] - bbox[0]) * metresPerDegLon(center.lat), (bbox[3] - bbox[1]) * M_PER_DEG_LAT) / 2);
    const url = `https://api.nearmap.com/staticmap/v2/surveys/latest/TrueOrtho.jpg?point=${center.lon},${center.lat}&radius=${Math.round(radius)}&size=${width}x${height}&apikey=${encodeURIComponent(nearmap)}`;
    const response = await fetch(url, { signal: AbortSignal.timeout(20000) }).catch(() => null);
    if (response?.ok) {
      const jpeg = Buffer.from(await response.arrayBuffer());
      if (jpeg[0] === 0xff && jpeg[1] === 0xd8) return { jpeg, bbox, width, height, provider: "nearmap" };
    }
  }
  const mapbox = process.env.MAPBOX_TOKEN || process.env.MAPBOX_ACCESS_TOKEN;
  if (mapbox) {
    const url = `https://api.mapbox.com/styles/v1/mapbox/satellite-v9/static/[${bbox.join(",")}]/${width}x${height}?access_token=${encodeURIComponent(mapbox)}`;
    const response = await fetch(url, { signal: AbortSignal.timeout(20000) }).catch(() => null);
    if (response?.ok) {
      const jpeg = Buffer.from(await response.arrayBuffer());
      if (jpeg[0] === 0xff && jpeg[1] === 0xd8) return { jpeg, bbox, width, height, provider: "mapbox" };
    }
  }
  const google = process.env.GOOGLE_MAPS_API_KEY;
  if (google) {
    const url = `https://maps.googleapis.com/maps/api/staticmap?center=${center.lat},${center.lon}&zoom=20&size=${Math.min(width, 640)}x${Math.min(height, 640)}&scale=2&maptype=satellite&key=${encodeURIComponent(google)}`;
    const response = await fetch(url, { signal: AbortSignal.timeout(20000) }).catch(() => null);
    if (response?.ok) {
      const jpeg = Buffer.from(await response.arrayBuffer());
      if (jpeg[0] === 0xff && jpeg[1] === 0xd8) return { jpeg, bbox, width, height, provider: "google" };
    }
  }
  return null;
}

function bboxFromRing(ring: LonLat[], padM: number): SatelliteImage["bbox"] {
  const lons = ring.map((p) => p.lon);
  const lats = ring.map((p) => p.lat);
  const lat = (Math.min(...lats) + Math.max(...lats)) / 2;
  const mLon = metresPerDegLon(lat);
  const padLon = padM / mLon;
  const padLat = padM / M_PER_DEG_LAT;
  return [Math.min(...lons) - padLon, Math.min(...lats) - padLat, Math.max(...lons) + padLon, Math.max(...lats) + padLat];
}

function bboxAround(located: { lon: number; lat: number }, footprint: { width: number; depth: number }): SatelliteImage["bbox"] {
  const reach = Math.max(footprint.width, footprint.depth) / 2 + 22;
  const mLon = metresPerDegLon(located.lat);
  return [
    located.lon - reach / mLon,
    located.lat - reach / M_PER_DEG_LAT,
    located.lon + reach / mLon,
    located.lat + reach / M_PER_DEG_LAT,
  ];
}

async function fetchImagery(
  located: { lon: number; lat: number },
  parcel: SatelliteParcel | null,
  footprint: { width: number; depth: number },
): Promise<SatelliteImage> {
  const bbox = parcel ? bboxFromRing(parcel.ring, 10) : bboxAround(located, footprint);
  const midLat = (bbox[1] + bbox[3]) / 2;
  const mLon = metresPerDegLon(midLat);
  const widthM = (bbox[2] - bbox[0]) * mLon;
  const heightM = (bbox[3] - bbox[1]) * M_PER_DEG_LAT;
  const target = 0.12;
  let width = Math.round(widthM / target);
  let height = Math.round(heightM / target);
  const scale = Math.min(1, 860 / Math.max(width, height));
  width = Math.max(240, Math.round(width * scale));
  height = Math.max(240, Math.round(height * scale));
  const keyed = await fetchKeyedImagery(bbox, width, height, { lon: located.lon, lat: located.lat });
  if (keyed) return keyed;
  const jpeg = await fetchEsri(bbox, width, height);
  return { jpeg, bbox, width, height, provider: "esri" };
}

const PROVIDER_LABEL: Record<string, string> = {
  esri: "Esri World Imagery",
  mapbox: "Mapbox satellite",
  google: "Google satellite",
  nearmap: "Nearmap aerial",
};

export async function buildSatelliteSite(input: SatelliteBuildInput): Promise<{ plan: SitePlan; jpeg: Buffer }> {
  if (!(input.footprint.width > 2) || !(input.footprint.depth > 2)) {
    throw new PlanError("The scan has no house footprint to check the satellite image against.");
  }
  const located = input.located ?? (await geocodeAddress(input.address));
  const parcel = input.parcel !== undefined ? input.parcel : await fetchParcel(located);
  const image = input.image ?? (await fetchImagery(located, parcel, input.footprint));
  const plan = await interpretSatellite({ ...input, located, parcel, image });
  return { plan, jpeg: image.jpeg };
}

async function interpretSatellite(
  input: SatelliteBuildInput & {
    located: { lon: number; lat: number; label: string };
    parcel: SatelliteParcel | null;
    image: SatelliteImage;
  },
): Promise<SitePlan> {
  const { image, located, parcel, footprint } = input;
  const midLat = (image.bbox[1] + image.bbox[3]) / 2;
  const mLon = metresPerDegLon(midLat);
  const mLat = M_PER_DEG_LAT;
  const widthM = (image.bbox[2] - image.bbox[0]) * mLon;
  const heightM = (image.bbox[3] - image.bbox[1]) * mLat;
  const decoded = await readImage(image.jpeg);
  const mppX = widthM / decoded.width;
  const mppY = heightM / decoded.height;
  const project = (lon: number, lat: number) => toPlan(lon, lat, image.bbox, mLon, mLat);

  const pin = project(located.lon, located.lat);
  const rotation = ((input.northClockwiseDeg ?? 0) * Math.PI) / 180;
  let lotPoly: Pt[];
  let lotLabel = "Lot";
  let lotEstimated = false;
  if (parcel && parcel.ring.length >= 4) {
    lotPoly = parcel.ring.map((p) => project(p.lon, p.lat));
    lotLabel = parcel.label;
  } else {
    lotEstimated = true;
    const center = pin;
    lotPoly = orientedRect(center.x, center.y, footprint.width + 8, footprint.depth + 16, rotation);
  }

  let houseCenter = pointInPoly(pin, lotPoly) ? pin : centroid(lotPoly);
  let house = orientedRect(houseCenter.x, houseCenter.y, footprint.width, footprint.depth, rotation);
  if (fractionInside(house, lotPoly) < 0.85) {
    houseCenter = centroid(lotPoly);
    house = orientedRect(houseCenter.x, houseCenter.y, footprint.width, footprint.depth, rotation);
  }
  const houseFit = fractionInside(house, lotPoly);
  const eaves = orientedRect(houseCenter.x, houseCenter.y, footprint.width + 0.8, footprint.depth + 0.8, rotation);

  const blobs = collectBlobs(decoded.rgb, decoded.width, decoded.height, mppX, mppY, lotPoly, house);

  let seq = 1;
  const fid = (prefix: string) => `${prefix}-${seq++}`;
  const flags: SiteFlag[] = [];
  const features: SiteFeature[] = [];

  const lot: SiteFeature = {
    id: fid("lot"),
    kind: "lot",
    label: "Lot",
    polygon: lotPoly,
    area: Math.abs(shoelace(lotPoly)),
    confidence: lotEstimated ? 0.35 : 0.9,
    flagged: lotEstimated || houseFit < 0.85,
  };
  features.push(lot);
  features.push({ ...lot, id: fid("fence"), kind: "fence", label: "Fence", confidence: lot.confidence, flagged: false });
  features.push({
    id: fid("garden"),
    kind: "garden",
    label: "Garden",
    polygon: lotPoly,
    area: Math.max(0, lot.area - footprint.width * footprint.depth),
    confidence: 0.7,
    flagged: false,
  });

  const houseFeature: SiteFeature = {
    id: fid("house"),
    kind: "house",
    label: "House",
    polygon: house,
    area: footprint.width * footprint.depth,
    confidence: 0.96,
    flagged: false,
  };
  features.push(houseFeature);
  features.push({
    id: fid("roof"),
    kind: "roof",
    label: "Eaves",
    polygon: eaves,
    area: (footprint.width + 0.8) * (footprint.depth + 0.8),
    confidence: 0.9,
    flagged: false,
  });

  const coverage = roofCoverage(decoded.rgb, decoded.width, decoded.height, mppX, mppY, house);
  if (lotEstimated) {
    flags.push({
      id: "flag-lot",
      kind: "feature",
      featureId: lot.id,
      title: "Lot boundary",
      detail: "No cadastre parcel came back for this address. This outline is only a margin around the scan. Confirm it, or upload a drone photo.",
      recommendation: "keep-feature",
      status: "pending",
    });
  } else if (houseFit < 0.85) {
    flags.push({
      id: "flag-lot",
      kind: "feature",
      featureId: lot.id,
      title: "Lot boundary",
      detail: `The scanned house crosses the lot (${lotLabel}). The plan keeps the scan. Confirm the boundary is the right one.`,
      recommendation: "keep-feature",
      status: "pending",
    });
  }
  if (coverage < 0.28) {
    flags.push({
      id: "flag-footprint",
      kind: "feature",
      featureId: houseFeature.id,
      title: "Scan footprint",
      detail: "The satellite roof doesn't cover the scanned house. Covered areas and shade do this. The plan keeps the scan size. Confirm it.",
      recommendation: "keep-feature",
      status: "pending",
    });
  }

  let granny: SiteFeature | null = null;
  for (const blob of blobs.slice(0, 4)) {
    const rect = minAreaRect(blob.pts);
    if (rect.w < 0.8 || rect.h < 0.8) continue;
    const polygon = rectPolygon(rect);
    const area = Math.abs(shoelace(polygon));
    let kind: SiteFeature["kind"];
    let label: string;
    let title: string;
    if (blob.klass === "water") {
      kind = "pool";
      label = "Pool";
      title = "Pool";
    } else if (blob.touchesHouse && area < 40) {
      kind = "deck";
      label = "Covered patio";
      title = "Covered patio";
    } else if (!blob.touchesHouse && area >= 28) {
      kind = "granny-flat";
      label = "Granny flat";
      title = "Granny flat";
    } else if (!blob.touchesHouse) {
      kind = "outbuilding";
      label = "Shed";
      title = "Shed";
    } else {
      continue;
    }
    const feature: SiteFeature = {
      id: fid(kind),
      kind,
      label,
      polygon,
      area,
      confidence: blob.klass === "water" ? 0.46 : 0.4,
      flagged: true,
    };
    features.push(feature);
    if (kind === "granny-flat") granny = feature;
    flags.push({
      id: `flag-${feature.id}`,
      kind: "feature",
      featureId: feature.id,
      title,
      detail:
        kind === "deck"
          ? "Satellite often mistakes a covered patio for roof or shadow. It's dashed until you confirm it."
          : kind === "outbuilding"
            ? "Satellite often drops a shed or draws it in the wrong place. It's dashed until you confirm it."
            : `${title} is a low-confidence read from the aerial photo. It's dashed until you confirm it.`,
      recommendation: "keep-feature",
      status: "pending",
    });
  }

  const lb = boundsOf(lot.polygon);
  const hb = boundsOf(house);
  const provider = PROVIDER_LABEL[image.provider] ?? image.provider;
  const notes = [
    `Imagery from ${provider}. House is the LiDAR scan, ${footprint.width.toFixed(1)} × ${footprint.depth.toFixed(1)} m.`,
    `Address pin: ${located.label}.`,
    parcel
      ? `Lot boundary from the cadastre${lotLabel && lotLabel !== "Lot" ? ` (${lotLabel})` : ""}, checked against the scan.`
      : "No lot parcel for this address. The boundary is estimated around the scan.",
    coverage < 0.28
      ? "The aerial roof and the scanned footprint don't agree. The scan wins."
      : "The aerial roof sits on the scanned footprint.",
  ];

  return {
    id: "site-plan",
    source: "satellite",
    features,
    trees: [],
    flags,
    northClockwiseDeg: input.northClockwiseDeg ?? 0,
    scaleSource: "satellite",
    metresPerPixel: (mppX + mppY) / 2,
    exifMetresPerPixel: null,
    scaleDisagreement: null,
    lotArea: lot.area,
    siteCoverage: lot.area > 0 ? (houseFeature.area + (granny?.area ?? 0)) / lot.area : 0,
    setbacks: {
      front: hb.minY - lb.minY,
      rear: lb.maxY - hb.maxY,
      left: hb.minX - lb.minX,
      right: lb.maxX - hb.maxX,
    },
    bounds: boundsOf(features.flatMap((f) => f.polygon)),
    meta: emptyMeta(input.meta, image.provider),
    footprint: { width: footprint.width, depth: footprint.depth },
    notes,
    ready: flags.every((flag) => flag.status !== "pending"),
  };
}
