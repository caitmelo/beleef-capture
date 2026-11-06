import { errorResponse } from "@/lib/http";
import { editScan } from "@/lib/store";
import type { Edit } from "@beleef/processor";
import { NextResponse } from "next/server";

export async function POST(request: Request, context: { params: Promise<{ id: string }> }) {
  try {
    const { id } = await context.params;
    const body = (await request.json()) as { edit?: Edit };
    if (!body.edit?.type) return NextResponse.json({ error: "Missing edit." }, { status: 400 });
    const scan = await editScan(id, body.edit);
    return NextResponse.json(scan);
  } catch (error) {
    return errorResponse(error);
  }
}
