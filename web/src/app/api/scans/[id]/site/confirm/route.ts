import { errorResponse } from "@/lib/http";
import { confirmSite } from "@/lib/store";
import { NextResponse } from "next/server";

export async function POST(request: Request, context: { params: Promise<{ id: string }> }) {
  try {
    const { id } = await context.params;
    const body = (await request.json()) as { flagId?: string; choice?: "primary" | "secondary" };
    if (!body.flagId || (body.choice !== "primary" && body.choice !== "secondary")) {
      return NextResponse.json({ error: "Choose one of the two confirmations." }, { status: 400 });
    }
    return NextResponse.json(await confirmSite(id, body.flagId, body.choice));
  } catch (error) {
    return errorResponse(error);
  }
}
