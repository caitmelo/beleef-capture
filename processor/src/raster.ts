import { existsSync } from "node:fs";
import { createRequire } from "node:module";
import { Resvg } from "@resvg/resvg-js";
import type { Floorplan, SitePlan } from "./types.js";
import { renderFloorplanSvg, type FloorplanRenderOptions } from "./render-floorplan.js";
import { renderSiteSvg } from "./site-render.js";

const require = createRequire(import.meta.url);
const PDFDocument = require("pdfkit") as new (opts: { size: [number, number]; margin: number }) => {
  on(event: "data", cb: (chunk: Buffer) => void): void;
  on(event: "end", cb: () => void): void;
  on(event: "error", cb: (err: Error) => void): void;
  image(src: Buffer, x: number, y: number, opts: { width: number; height: number }): void;
  end(): void;
};

const FONT_CANDIDATES = [
  "/usr/share/fonts/truetype/macos/Inter-Regular.ttf",
  "/usr/share/fonts/truetype/macos/Inter-Medium.ttf",
  "/usr/share/fonts/truetype/macos/Inter-SemiBold.ttf",
  "/usr/share/fonts/truetype/macos/Inter-Bold.ttf",
  "/usr/share/fonts/truetype/noto/NotoSerif-Regular.ttf",
];

export function svgToPng(svg: string, widthPx = 2200): Buffer {
  const fontFiles = FONT_CANDIDATES.filter((file) => existsSync(file));
  const resvg = new Resvg(svg, {
    fitTo: { mode: "width", value: widthPx },
    font: {
      fontFiles,
      loadSystemFonts: fontFiles.length === 0,
      defaultFontFamily: "Inter",
    },
    background: "white",
  });
  return resvg.render().asPng();
}

export function pngToPdf(png: Buffer, orientation: "landscape" | "portrait"): Promise<Buffer> {
  const widthMm = orientation === "landscape" ? 420 : 297;
  const heightMm = orientation === "landscape" ? 297 : 420;
  const pt = (mm: number) => (mm * 72) / 25.4;
  const doc = new PDFDocument({ size: [pt(widthMm), pt(heightMm)], margin: 0 });
  const chunks: Buffer[] = [];
  const done = new Promise<Buffer>((resolve, reject) => {
    doc.on("data", (chunk) => chunks.push(chunk));
    doc.on("end", () => resolve(Buffer.concat(chunks)));
    doc.on("error", reject);
  });
  doc.image(png, 0, 0, { width: pt(widthMm), height: pt(heightMm) });
  doc.end();
  return done;
}

export function renderPlanPng(plan: Floorplan, widthPx = 2400, options: FloorplanRenderOptions = {}): Buffer {
  return svgToPng(renderFloorplanSvg(plan, { showFixtures: "fixed", ...options, mode: "sheet" }), widthPx);
}

export async function renderPlanPdf(plan: Floorplan, options: FloorplanRenderOptions = {}): Promise<Buffer> {
  const svg = renderFloorplanSvg(plan, { showFixtures: "fixed", ...options, mode: "sheet" });
  const aspect = svg.includes('data-aspect="portrait"') ? "portrait" : "landscape";
  return pngToPdf(svgToPng(svg, 2800), aspect);
}

export function renderSitePng(plan: SitePlan, widthPx = 1800): Buffer {
  return svgToPng(renderSiteSvg(plan), widthPx);
}

export async function renderSitePdf(plan: SitePlan): Promise<Buffer> {
  return pngToPdf(renderSitePng(plan, 2000), "portrait");
}
