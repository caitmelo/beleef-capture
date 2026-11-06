import { createScan, listScans } from "@/lib/store";
import { errorResponse } from "@/lib/http";
import { NextResponse } from "next/server";

export const dynamic = "force-dynamic";

export async function GET() {
  const scans = await listScans();
  return NextResponse.json({ scans });
}

export async function POST(request: Request) {
  try {
    const type = request.headers.get("content-type") || "";
    if (type.includes("multipart/form-data")) {
      const form = await request.formData();
      const capturePart = form.get("capture");
      const usdz = form.get("usdz");
      const text = capturePart instanceof File ? await capturePart.text() : String(capturePart || "");
      const capture = JSON.parse(text) as unknown;
      const scan = await createScan(capture, {
        addressLine1: String(form.get("addressLine1") || ""),
        addressLine2: String(form.get("addressLine2") || ""),
      });
      if (usdz instanceof File) {
        const { writeFile, mkdir } = await import("node:fs/promises");
        const path = await import("node:path");
        const dir = path.join(process.cwd(), "data", "scans", scan.id);
        await mkdir(dir, { recursive: true });
        await writeFile(path.join(dir, "model.usdz"), Buffer.from(await usdz.arrayBuffer()));
      }
      return NextResponse.json(scan);
    }
    const body = (await request.json()) as {
      capture?: unknown;
      addressLine1?: string;
      addressLine2?: string;
    };
    if (!body.capture) {
      return NextResponse.json({ error: "Attach a RoomPlan JSON export." }, { status: 400 });
    }
    const scan = await createScan(body.capture, {
      addressLine1: body.addressLine1,
      addressLine2: body.addressLine2,
    });
    return NextResponse.json(scan);
  } catch (error) {
    return errorResponse(error);
  }
}
