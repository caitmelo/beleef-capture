import { boundsOf } from "./geometry.js";
import type { Pt, SitePlan } from "./types.js";

function esc(s: string) {
  return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
}

function poly(pts: Pt[]) {
  return pts.map((p) => `${p.x.toFixed(3)},${p.y.toFixed(3)}`).join(" ");
}

function fmt(n: number) {
  return n.toFixed(1);
}

export function renderSiteSvg(plan: SitePlan): string {
  const lot = plan.features.find((f) => f.kind === "lot");
  const focus = lot?.polygon ?? plan.features.flatMap((f) => f.polygon);
  const b = boundsOf(focus);
  const padX = 4.2;
  const padTop = 3.2;
  const padBottom = 7.4;
  const minX = b.minX - padX;
  const minY = b.minY - padTop;
  const width = b.maxX - b.minX + padX * 2;
  const height = b.maxY - b.minY + padTop + padBottom;
  const parts: string[] = [];
  parts.push(`<rect x="${minX.toFixed(2)}" y="${minY.toFixed(2)}" width="${width.toFixed(2)}" height="${height.toFixed(2)}" fill="#fff"/>`);
  parts.push(defs());

  const draw = (kind: string, attrs: string) => {
    for (const feature of plan.features.filter((f) => f.kind === kind)) {
      const dashed = feature.flagged ? ` stroke-dasharray="0.24 0.14"` : "";
      parts.push(
        `<polygon data-kind="${kind}" data-id="${feature.id}" data-flagged="${feature.flagged ? "true" : "false"}" points="${poly(feature.polygon)}" ${attrs}${dashed}/>`,
      );
    }
  };

  draw("garden", `fill="url(#garden)" stroke="#111" stroke-width="0.04"`);
  draw("driveway", `fill="url(#drive)" stroke="#111" stroke-width="0.05"`);
  draw("deck", `fill="url(#deck)" stroke="#111" stroke-width="0.05"`);
  draw("pool", `fill="#fff" stroke="#111" stroke-width="0.08"`);
  draw("roof", `fill="none" stroke="#111" stroke-width="0.045" stroke-dasharray="0.28 0.16"`);
  draw("granny-flat", `fill="#f3f3f3" stroke="#111" stroke-width="0.07"`);
  draw("outbuilding", `fill="#f7f7f7" stroke="#111" stroke-width="0.07"`);
  draw("house", `fill="#fff" stroke="#111" stroke-width="0.1"`);
  for (const tree of plan.trees) {
    parts.push(
      `<g data-kind="tree" data-id="${tree.id}" data-flagged="${tree.flagged ? "true" : "false"}">
        <circle cx="${tree.x.toFixed(3)}" cy="${tree.y.toFixed(3)}" r="${tree.r.toFixed(3)}" fill="#fff" stroke="#111" stroke-width="${tree.flagged ? "0.07" : "0.045"}"${tree.flagged ? ` stroke-dasharray="0.18 0.12"` : ""}/>
        <line x1="${tree.x.toFixed(3)}" y1="${(tree.y - tree.r * 0.72).toFixed(3)}" x2="${tree.x.toFixed(3)}" y2="${(tree.y + tree.r * 0.72).toFixed(3)}" stroke="#111" stroke-width="0.03"/>
        <line x1="${(tree.x - tree.r * 0.72).toFixed(3)}" y1="${tree.y.toFixed(3)}" x2="${(tree.x + tree.r * 0.72).toFixed(3)}" y2="${tree.y.toFixed(3)}" stroke="#111" stroke-width="0.03"/>
      </g>`,
    );
  }
  if (lot) {
    parts.push(`<polygon data-kind="boundary" points="${poly(lot.polygon)}" fill="none" stroke="#111" stroke-width="0.12"/>`);
  }

  label(parts, plan, "house", "HOUSE");
  label(parts, plan, "granny-flat", "GRANNY FLAT");
  label(parts, plan, "outbuilding", "SHED");
  label(parts, plan, "pool", "POOL");
  label(parts, plan, "deck", "PATIO");
  label(parts, plan, "driveway", "DRIVE");
  label(parts, plan, "garden", "GARDEN");

  if (plan.setbacks && lot) {
    const hb = boundsOf(plan.features.find((f) => f.kind === "house")?.polygon ?? []);
    const lb = boundsOf(lot.polygon);
    dimH(parts, lb.minX, hb.minX, lb.minY - 0.7, plan.setbacks.left);
    dimH(parts, hb.maxX, lb.maxX, lb.minY - 0.7, plan.setbacks.right);
    dimV(parts, lb.minX - 0.85, lb.minY, hb.minY, plan.setbacks.front);
    dimV(parts, lb.minX - 0.85, hb.maxY, lb.maxY, plan.setbacks.rear);
  }

  const northX = b.maxX + 1.5;
  const northY = b.minY + 1.3;
  parts.push(`<g data-kind="north" transform="translate(${northX.toFixed(2)} ${northY.toFixed(2)}) rotate(${plan.northClockwiseDeg.toFixed(2)})">
    <circle r="0.55" fill="#fff" stroke="#111" stroke-width="0.04"/>
    <polygon points="0,-0.78 0.14,-0.08 0,0.12 -0.14,-0.08" fill="#111"/>
    <text y="-0.92" text-anchor="middle" font-size="0.32" font-family="Inter, Helvetica, sans-serif" fill="#111">N</text>
  </g>`);

  const scaleY = b.maxY + 1.15;
  parts.push(`<g data-kind="scale" font-family="Inter, Helvetica, sans-serif" fill="#111">
    <rect x="${b.minX.toFixed(2)}" y="${scaleY.toFixed(2)}" width="5" height="0.18" fill="#111"/>
    <rect x="${(b.minX + 5).toFixed(2)}" y="${scaleY.toFixed(2)}" width="5" height="0.18" fill="#fff" stroke="#111" stroke-width="0.03"/>
    <text x="${b.minX.toFixed(2)}" y="${(scaleY + 0.55).toFixed(2)}" font-size="0.28">0</text>
    <text x="${(b.minX + 5).toFixed(2)}" y="${(scaleY + 0.55).toFixed(2)}" font-size="0.28" text-anchor="middle">5</text>
    <text x="${(b.minX + 10).toFixed(2)}" y="${(scaleY + 0.55).toFixed(2)}" font-size="0.28" text-anchor="end">10 m</text>
  </g>`);

  const legendX = b.minX + 12.2;
  const legend = [
    ["Lot / fence", "solid"],
    ["House", "solid"],
    ["Eaves", "dash"],
    ["Driveway", "hatch"],
    ["Pool", "solid"],
    ["Tree", "circle"],
  ];
  legend.forEach((entry, i) => {
    const y = scaleY + i * 0.02;
    parts.push(`<text x="${legendX.toFixed(2)}" y="${(scaleY + 0.28 + i * 0.42).toFixed(2)}" font-size="0.26" font-family="Inter, Helvetica, sans-serif" fill="#111">${entry[0]}</text>`);
    void y;
  });

  const titleY = b.maxY + 3.5;
  const coverage = Math.round(plan.siteCoverage * 100);
  const scaleNote =
    plan.scaleSource === "lidar-footprint"
      ? "Scale: scanned house"
      : plan.scaleSource === "drone-gps"
        ? "Scale: drone GPS"
        : plan.scaleSource === "satellite"
          ? "Scale: scan on satellite"
          : "Scale: known dimension";
  parts.push(`<g data-slot="branding" font-family="Inter, Helvetica, sans-serif" fill="#111">
    <rect x="${b.minX.toFixed(2)}" y="${titleY.toFixed(2)}" width="4.6" height="1.7" fill="none" stroke="#111" stroke-width="0.04"/>
    <text x="${(b.minX + 2.3).toFixed(2)}" y="${(titleY + 1.08).toFixed(2)}" text-anchor="middle" font-family="Noto Serif, Times New Roman, serif" font-size="0.52" letter-spacing="0.08">${esc((plan.meta.logoText || "Beleef").toUpperCase())}</text>
    <text x="${(b.minX + 5).toFixed(2)}" y="${(titleY + 0.48).toFixed(2)}" font-size="0.36" font-weight="600">${esc(plan.meta.addressLine1)}</text>
    <text x="${(b.minX + 5).toFixed(2)}" y="${(titleY + 0.92).toFixed(2)}" font-size="0.28">${esc(plan.meta.addressLine2)}</text>
    <text x="${(b.minX + 5).toFixed(2)}" y="${(titleY + 1.36).toFixed(2)}" font-size="0.26">Lot ${fmt(plan.lotArea)} m² · site coverage ${coverage}% · ${esc(scaleNote)}</text>
    <text x="${(b.maxX).toFixed(2)}" y="${(titleY + 0.48).toFixed(2)}" text-anchor="end" font-size="0.28" letter-spacing="0.12">SITE PLAN</text>
    <text x="${(b.maxX).toFixed(2)}" y="${(titleY + 0.92).toFixed(2)}" text-anchor="end" font-size="0.22">${esc(plan.meta.disclaimer ?? "")}</text>
  </g>`);

  const viewBox = `${minX.toFixed(2)} ${minY.toFixed(2)} ${width.toFixed(2)} ${height.toFixed(2)}`;
  return `<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" viewBox="${viewBox}" data-template="beleef-site" data-source="${plan.source}" font-family="Inter, Helvetica, sans-serif">
${parts.join("\n")}
</svg>`;
}

function label(parts: string[], plan: SitePlan, kind: string, text: string) {
  const feature = plan.features.find((f) => f.kind === kind);
  if (!feature) return;
  const drawn = (feature.label || text).toUpperCase();
  const b = boundsOf(feature.polygon);
  const x = (b.minX + b.maxX) / 2;
  const y = (b.minY + b.maxY) / 2;
  parts.push(
    `<text data-kind="label" x="${x.toFixed(2)}" y="${y.toFixed(2)}" text-anchor="middle" font-size="0.38" letter-spacing="0.08" font-family="Inter, Helvetica, sans-serif" fill="#111">${esc(drawn)}</text>`,
  );
}

function dimH(parts: string[], x0: number, x1: number, y: number, metres: number) {
  if (x1 - x0 < 0.4) return;
  parts.push(`<g data-kind="setback" stroke="#111" fill="#111" stroke-width="0.03" font-family="Inter, Helvetica, sans-serif">
    <line x1="${x0.toFixed(2)}" y1="${y.toFixed(2)}" x2="${x1.toFixed(2)}" y2="${y.toFixed(2)}"/>
    <text x="${((x0 + x1) / 2).toFixed(2)}" y="${(y - 0.12).toFixed(2)}" stroke="none" font-size="0.28" text-anchor="middle">${fmt(metres)}</text>
  </g>`);
}

function dimV(parts: string[], x: number, y0: number, y1: number, metres: number) {
  if (y1 - y0 < 0.4) return;
  const cy = (y0 + y1) / 2;
  parts.push(`<g data-kind="setback" stroke="#111" fill="#111" stroke-width="0.03">
    <line x1="${x.toFixed(2)}" y1="${y0.toFixed(2)}" x2="${x.toFixed(2)}" y2="${y1.toFixed(2)}"/>
    <text x="${(x - 0.12).toFixed(2)}" y="${cy.toFixed(2)}" stroke="none" fill="#111" font-size="0.28" text-anchor="middle" font-family="Inter, Helvetica, sans-serif" transform="rotate(-90 ${(x - 0.12).toFixed(2)} ${cy.toFixed(2)})">${fmt(metres)}</text>
  </g>`);
}

function defs() {
  return `<defs>
    <pattern id="drive" patternUnits="userSpaceOnUse" width="0.45" height="0.45" patternTransform="rotate(45)">
      <rect width="0.45" height="0.45" fill="#fff"/>
      <line x1="0" y1="0" x2="0" y2="0.45" stroke="#111" stroke-width="0.04"/>
    </pattern>
    <pattern id="deck" patternUnits="userSpaceOnUse" width="0.38" height="0.38">
      <rect width="0.38" height="0.38" fill="#fff"/>
      <line x1="0" y1="0.32" x2="0.38" y2="0.32" stroke="#111" stroke-width="0.03"/>
    </pattern>
    <pattern id="garden" patternUnits="userSpaceOnUse" width="0.7" height="0.7">
      <rect width="0.7" height="0.7" fill="#fff"/>
      <circle cx="0.2" cy="0.2" r="0.05" fill="#111"/>
      <circle cx="0.5" cy="0.5" r="0.05" fill="#111"/>
    </pattern>
  </defs>`;
}
