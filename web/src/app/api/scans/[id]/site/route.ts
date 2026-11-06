import { errorResponse } from "@/lib/http";
import { attachSatellite, attachSite } from "@/lib/store";
import { NextResponse } from "next/server";

export async function POST(request: Request, context: { params: Promise<{ id: string }> }) {
  try {
    const { id } = await context.params;
    const type = request.headers.get("content-type") || "";
    if (type.includes("application/json")) {
      const body = (await request.json()) as { source?: string };
      if (body.source !== "satellite") {
        return NextResponse.json({ error: "Choose a drone photo or satellite." }, { status: 400 });
      }
      return NextResponse.json(await attachSatellite(id));
    }
    const form = await request.formData();
    if (String(form.get("source") || "") === "satellite") {
      return NextResponse.json(await attachSatellite(id));
    }
    const file = form.get("photo");
    if (!(file instanceof File)) {
      return NextResponse.json({ error: "Choose a top-down drone photo." }, { status: 400 });
    }
    const jpeg = Buffer.from(await file.arrayBuffer());
    return NextResponse.json(await attachSite(id, jpeg));
  } catch (error) {
    return errorResponse(error);
  }
}
