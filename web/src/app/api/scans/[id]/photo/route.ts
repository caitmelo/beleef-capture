import { readPhoto } from "@/lib/store";
import { NextResponse } from "next/server";

export const dynamic = "force-dynamic";

export async function GET(_request: Request, context: { params: Promise<{ id: string }> }) {
  const { id } = await context.params;
  const jpeg = await readPhoto(id);
  if (!jpeg) return NextResponse.json({ error: "No drone photo on this scan." }, { status: 404 });
  return new NextResponse(new Uint8Array(jpeg), {
    headers: { "content-type": "image/jpeg", "cache-control": "no-store" },
  });
}
