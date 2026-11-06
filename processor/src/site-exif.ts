import { createRequire } from "node:module";
import { PlanError } from "./types.js";

const require = createRequire(import.meta.url);
const piexif = require("piexifjs") as {
  dump: (obj: unknown) => string;
  load: (jpeg: string) => {
    "0th": Record<number, unknown>;
    Exif: Record<number, unknown>;
    GPS: Record<number, unknown>;
  };
  ImageIFD: Record<string, number>;
  ExifIFD: Record<string, number>;
  GPSIFD: Record<string, number>;
};

export type DroneMeta = {
  width: number;
  height: number;
  focalLengthMm: number | null;
  sensorWidthMm: number | null;
  altitudeM: number | null;
  relativeAltitudeM: number | null;
  gimbalPitchDeg: number | null;
  flightYawDeg: number | null;
  lat: number | null;
  lon: number | null;
  /** Metres per original pixel, from altitude and intrinsics. */
  metresPerPixel: number | null;
};

type Rational = [number, number];

function rational(value: unknown): number | null {
  if (Array.isArray(value) && value.length === 2 && typeof value[0] === "number") {
    const den = Number(value[1]) || 1;
    return Number(value[0]) / den;
  }
  if (typeof value === "number" && Number.isFinite(value)) return value;
  return null;
}

function dms(value: unknown): number | null {
  if (!Array.isArray(value) || value.length < 3) return null;
  const d = rational(value[0]);
  const m = rational(value[1]);
  const s = rational(value[2]);
  if (d == null || m == null || s == null) return null;
  return d + m / 60 + s / 3600;
}

export function gsdFromIntrinsics(altitudeM: number, focalLengthMm: number, sensorWidthMm: number, widthPx: number): number {
  if (altitudeM <= 0 || focalLengthMm <= 0 || sensorWidthMm <= 0 || widthPx <= 0) {
    throw new PlanError("Drone altitude or camera intrinsics are missing, so the photo can't be scaled.");
  }
  return (altitudeM * (sensorWidthMm / 1000)) / ((focalLengthMm / 1000) * widthPx);
}

function readXmp(jpeg: Buffer): string {
  const marker = Buffer.from("http://ns.adobe.com/xap/1.0/\0", "latin1");
  const idx = jpeg.indexOf(marker);
  if (idx < 0) return "";
  const start = idx + marker.length;
  const end = jpeg.indexOf("</x:xmpmeta>", start);
  if (end < 0) return jpeg.subarray(start, Math.min(jpeg.length, start + 8000)).toString("utf8");
  return jpeg.subarray(start, end + "</x:xmpmeta>".length).toString("utf8");
}

function xmpNumber(xmp: string, name: string): number | null {
  const re = new RegExp(`(?:drone-dji:|tiff:)${name}="([^"]+)"`);
  const m = xmp.match(re);
  if (!m) return null;
  const n = Number(m[1]);
  return Number.isFinite(n) ? n : null;
}

export function readDroneMeta(jpeg: Buffer, width: number, height: number): DroneMeta {
  let focalLengthMm: number | null = null;
  let sensorWidthMm: number | null = null;
  let altitudeM: number | null = null;
  let lat: number | null = null;
  let lon: number | null = null;
  try {
    const loaded = piexif.load(jpeg.toString("binary"));
    focalLengthMm = rational(loaded.Exif[piexif.ExifIFD.FocalLength]);
    const fpx = rational(loaded.Exif[piexif.ExifIFD.FocalPlaneXResolution]);
    const unit = Number(loaded.Exif[piexif.ExifIFD.FocalPlaneResolutionUnit]);
    if (fpx && fpx > 0) {
      const pxPerUnit = fpx;
      if (unit === 2) sensorWidthMm = (width / pxPerUnit) * 25.4;
      else if (unit === 3) sensorWidthMm = (width / pxPerUnit) * 10;
    }
    altitudeM = rational(loaded.GPS[piexif.GPSIFD.GPSAltitude]);
    const latAbs = dms(loaded.GPS[piexif.GPSIFD.GPSLatitude]);
    const lonAbs = dms(loaded.GPS[piexif.GPSIFD.GPSLongitude]);
    const latRef = String(loaded.GPS[piexif.GPSIFD.GPSLatitudeRef] ?? "N");
    const lonRef = String(loaded.GPS[piexif.GPSIFD.GPSLongitudeRef] ?? "E");
    if (latAbs != null) lat = latRef === "S" ? -latAbs : latAbs;
    if (lonAbs != null) lon = lonRef === "W" ? -lonAbs : lonAbs;
  } catch {
    // A photo with no EXIF still runs when the scan footprint can scale it.
  }
  const xmp = readXmp(jpeg);
  const relativeAltitudeM = xmpNumber(xmp, "RelativeAltitude");
  const gimbalPitchDeg = xmpNumber(xmp, "GimbalPitchDegree");
  const flightYawDeg = xmpNumber(xmp, "FlightYawDegree") ?? xmpNumber(xmp, "GPSImgDirection");
  const alt = relativeAltitudeM ?? altitudeM;
  let metresPerPixel: number | null = null;
  if (alt && focalLengthMm && sensorWidthMm) {
    metresPerPixel = gsdFromIntrinsics(alt, focalLengthMm, sensorWidthMm, width);
  }
  return {
    width,
    height,
    focalLengthMm,
    sensorWidthMm,
    altitudeM,
    relativeAltitudeM,
    gimbalPitchDeg,
    flightYawDeg,
    lat,
    lon,
    metresPerPixel,
  };
}

export function assertNadir(meta: DroneMeta) {
  if (meta.gimbalPitchDeg == null) return;
  if (Math.abs(meta.gimbalPitchDeg + 90) > 12) {
    throw new PlanError("This photo isn't straight down. Site plans need a nadir shot — gimbal pitch near −90°.");
  }
}

function insertXmp(jpeg: Buffer, xmp: string): Buffer {
  const packet = Buffer.from(xmp, "utf8");
  const header = Buffer.from("http://ns.adobe.com/xap/1.0/\0", "latin1");
  const payload = Buffer.concat([header, packet]);
  const app = Buffer.alloc(4 + payload.length);
  app[0] = 0xff;
  app[1] = 0xe1;
  app.writeUInt16BE(payload.length + 2, 2);
  payload.copy(app, 4);
  return Buffer.concat([jpeg.subarray(0, 2), app, jpeg.subarray(2)]);
}

export function writeDroneJpeg(jpeg: Buffer, opts: {
  width: number;
  altitudeM: number;
  focalMm: number;
  sensorMm: number;
  lat: number;
  lon: number;
  flightYawDeg: number;
  gimbalPitchDeg: number | null;
}): Buffer {
  const fpx = (opts.width * 25.4) / opts.sensorMm;
  const fpxRational: Rational = [Math.round(fpx * 100000), 100000];
  const latAbs = Math.abs(opts.lat);
  const lonAbs = Math.abs(opts.lon);
  const latDeg = Math.floor(latAbs);
  const latMinF = (latAbs - latDeg) * 60;
  const latMin = Math.floor(latMinF);
  const latSec = Math.round((latMinF - latMin) * 60 * 100);
  const lonDeg = Math.floor(lonAbs);
  const lonMinF = (lonAbs - lonDeg) * 60;
  const lonMin = Math.floor(lonMinF);
  const lonSec = Math.round((lonMinF - lonMin) * 60 * 100);
  const zeroth: Record<number, unknown> = {};
  const exif: Record<number, unknown> = {};
  const gps: Record<number, unknown> = {};
  zeroth[piexif.ImageIFD.Make] = "DJI";
  zeroth[piexif.ImageIFD.Model] = "FC3411";
  zeroth[piexif.ImageIFD.Software] = "Beleef site sample";
  exif[piexif.ExifIFD.FocalLength] = [Math.round(opts.focalMm * 100), 100];
  exif[piexif.ExifIFD.FocalPlaneXResolution] = fpxRational;
  exif[piexif.ExifIFD.FocalPlaneYResolution] = fpxRational;
  exif[piexif.ExifIFD.FocalPlaneResolutionUnit] = 2;
  gps[piexif.GPSIFD.GPSLatitudeRef] = opts.lat < 0 ? "S" : "N";
  gps[piexif.GPSIFD.GPSLatitude] = [[latDeg, 1], [latMin, 1], [latSec, 100]];
  gps[piexif.GPSIFD.GPSLongitudeRef] = opts.lon < 0 ? "W" : "E";
  gps[piexif.GPSIFD.GPSLongitude] = [[lonDeg, 1], [lonMin, 1], [lonSec, 100]];
  gps[piexif.GPSIFD.GPSAltitudeRef] = 0;
  gps[piexif.GPSIFD.GPSAltitude] = [Math.round(opts.altitudeM * 1000), 1000];
  const dumped = piexif.dump({ "0th": zeroth, Exif: exif, GPS: gps });
  const withExif = Buffer.from(piexifInsert(dumped, jpeg.toString("binary")), "binary");
  const pitch = opts.gimbalPitchDeg == null ? "" : ` drone-dji:GimbalPitchDegree="${opts.gimbalPitchDeg.toFixed(2)}"`;
  const xmp = `<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?><x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description rdf:about="" xmlns:drone-dji="http://www.dji.com/drone-dji/1.0/"${pitch} drone-dji:FlightYawDegree="${opts.flightYawDeg.toFixed(2)}" drone-dji:RelativeAltitude="+${opts.altitudeM.toFixed(3)}" drone-dji:GPSLatitude="${opts.lat}" drone-dji:GPSLongitude="${opts.lon}"/></rdf:RDF></x:xmpmeta><?xpacket end="w"?>`;
  return insertXmp(withExif, xmp);
}

function piexifInsert(exifBytes: string, jpegBinary: string): string {
  const piexifMod = piexif as unknown as { insert: (exif: string, jpeg: string) => string };
  return piexifMod.insert(exifBytes, jpegBinary);
}
