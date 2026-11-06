import { deliverSupportEmail, replyWithModel, type ChatTurn, type RoomSnapshot } from "../../../../processor/src/help.js";
import { NextResponse } from "next/server";

export const dynamic = "force-dynamic";

type Body = {
  message?: string;
  history?: ChatTurn[];
  rooms?: RoomSnapshot[];
  includeSite?: boolean;
  escalate?: boolean;
  jobId?: string;
  appVersion?: string;
  device?: string;
  screenshot?: string | null;
};

export async function POST(request: Request) {
  const body = (await request.json()) as Body;
  const message = body.message?.trim() ?? "";
  if (body.escalate) {
    const delivery = await deliverSupportEmail({
      question: message,
      history: body.history ?? [],
      jobId: body.jobId ?? "",
      appVersion: body.appVersion ?? "",
      device: body.device ?? "",
      screenshot: body.screenshot,
    });
    return NextResponse.json(delivery);
  }
  const result = await replyWithModel(message, body.rooms ?? [], body.includeSite !== false);
  return NextResponse.json(result);
}
