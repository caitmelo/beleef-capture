import { errorResponse } from "@/lib/http";
import { undoScan } from "@/lib/store";
import { NextResponse } from "next/server";

export async function POST(_request: Request, context: { params: Promise<{ id: string }> }) {
  try {
    const { id } = await context.params;
    return NextResponse.json(await undoScan(id));
  } catch (error) {
    return errorResponse(error);
  }
}
