import { readPrivate } from "@/lib/store";
import { renderFloorplanSvg, renderSiteSvg, type PlanTemplate } from "@beleef/processor";
import { loadProcessorNode } from "@/lib/processor-node";
import { NextResponse } from "next/server";

export const dynamic = "force-dynamic";

const KINDS = ["plan.svg", "plan.png", "plan.pdf", "model.gltf", "site.svg", "site.png", "site.pdf"] as const;
type Kind = (typeof KINDS)[number];

export async function GET(request: Request, context: { params: Promise<{ id: string }> }) {
  const { id } = await context.params;
  const url = new URL(request.url);
  const kind = url.searchParams.get("kind") as Kind | null;
  const templateParam = url.searchParams.get("template");
  const template: PlanTemplate = templateParam === "ausrealty" || templateParam === "stone" || templateParam === "beleef" ? templateParam : "beleef";
  const northUp = url.searchParams.get("northUp") === "1";
  const draw = { template, northUp, showFixtures: "fixed" as const };
  if (!kind || !KINDS.includes(kind)) {
    return NextResponse.json({ error: "Unknown export." }, { status: 400 });
  }
  const record = await readPrivate(id);
  if (!record) return NextResponse.json({ error: "That scan isn't on file." }, { status: 404 });
  if (kind.startsWith("site") && !record.site) {
    return NextResponse.json({ error: "Upload a top-down photo before exporting a site plan." }, { status: 400 });
  }

  const filename = `${record.floorplan.meta.addressLine1.replace(/\s+/g, "-").toLowerCase()}-${kind}`;
  const node = await loadProcessorNode();
  if (kind === "plan.svg") {
    const svg = renderFloorplanSvg(record.floorplan, { ...draw, mode: "sheet" });
    return file(svg, "image/svg+xml", filename);
  }
  if (kind === "plan.png") return file(node.renderPlanPng(record.floorplan, 2400, draw), "image/png", filename);
  if (kind === "plan.pdf") return file(await node.renderPlanPdf(record.floorplan, draw), "application/pdf", filename);
  if (kind === "model.gltf") return file(node.gltfFromPlan(record.floorplan, { stone: template === "stone" }), "model/gltf+json", filename);
  if (kind === "site.svg") return file(renderSiteSvg(record.site!), "image/svg+xml", filename);
  if (kind === "site.png") return file(node.renderSitePng(record.site!), "image/png", filename);
  return file(await node.renderSitePdf(record.site!), "application/pdf", filename);
}

function file(body: string | Buffer, contentType: string, filename: string) {
  const bytes = typeof body === "string" ? body : new Uint8Array(body);
  return new NextResponse(bytes, {
    headers: {
      "content-type": contentType,
      "content-disposition": `attachment; filename="${filename}"`,
      "cache-control": "no-store",
    },
  });
}
