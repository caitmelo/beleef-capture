import { bearingWords, roadBearingDeg, streetRuns } from "@beleef/processor";
import { errorResponse } from "@/lib/http";
import { loadProcessorNode } from "@/lib/processor-node";
import { getScan } from "@/lib/store";
import { NextResponse } from "next/server";

export const dynamic = "force-dynamic";

type Way = { tags?: { name?: string }; geometry?: { lon: number; lat: number }[] };

export async function GET(_request: Request, context: { params: Promise<{ id: string }> }) {
  try {
    const { id } = await context.params;
    const scan = await getScan(id);
    if (!scan) return NextResponse.json({ error: "That scan isn't on file." }, { status: 404 });
    const address = [scan.floorplan.meta.addressLine1, scan.floorplan.meta.addressLine2].filter(Boolean).join(", ");
    const node = await loadProcessorNode();
    const located = await node.geocodeAddress(address);
    const query = `[out:json][timeout:12];way(around:80,${located.lat},${located.lon})["highway"];out geom;`;
    let best: { name: string; bearing: number; dist: number } | null = null;
    try {
      const response = await fetch("https://overpass-api.de/api/interpreter", {
        method: "POST",
        body: query,
        headers: { "content-type": "text/plain", "user-agent": "BeleefFloorplans/1.0" },
        signal: AbortSignal.timeout(14000),
      });
      if (response.ok) {
        const body = (await response.json()) as { elements?: Way[] };
        for (const way of body.elements ?? []) {
          const pts = way.geometry ?? [];
          for (let i = 0; i < pts.length - 1; i++) {
            const a = pts[i];
            const b = pts[i + 1];
            const midLat = (a.lat + b.lat) / 2;
            const midLon = (a.lon + b.lon) / 2;
            const dist = Math.hypot(midLat - located.lat, (midLon - located.lon) * Math.cos((located.lat * Math.PI) / 180));
            if (best && dist >= best.dist) continue;
            best = { name: way.tags?.name || "The nearest street", bearing: roadBearingDeg(a, b), dist };
          }
        }
      }
    } catch {
      best = null;
    }
    return NextResponse.json({
      name: best?.name ?? null,
      bearingDeg: best ? Math.round(best.bearing) : null,
      runs: best ? streetRuns(best.bearing) : null,
      compass: best ? bearingWords(best.bearing) : null,
      label: located.label,
      lat: located.lat,
      lon: located.lon,
    });
  } catch (error) {
    return errorResponse(error);
  }
}
