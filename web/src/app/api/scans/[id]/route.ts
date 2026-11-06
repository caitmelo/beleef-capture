import { errorResponse } from "@/lib/http";
import { getScan } from "@/lib/store";
import { NextResponse } from "next/server";

export const dynamic = "force-dynamic";

export async function GET(_request: Request, context: { params: Promise<{ id: string }> }) {
  try {
    const { id } = await context.params;
    const scan = await getScan(id);
    if (!scan) return NextResponse.json({ error: "That scan isn't on file." }, { status: 404 });
    return NextResponse.json(scan);
  } catch (error) {
    return errorResponse(error);
  }
}
