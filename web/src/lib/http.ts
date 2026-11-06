import { PlanError } from "@beleef/processor";
import { NextResponse } from "next/server";

export function errorResponse(error: unknown) {
  const named = error instanceof Error ? error : null;
  const isPlan = error instanceof PlanError || named?.name === "PlanError";
  const message = isPlan ? named?.message ?? "That edit isn't allowed." : "The plan couldn't be processed.";
  return NextResponse.json({ error: message }, { status: isPlan ? 400 : 500 });
}
