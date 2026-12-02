import { NextResponse } from "next/server";

export const dynamic = "force-dynamic";
export const maxDuration = 300;

// The iPhone app posts stills from an inspection video here. A vision model reads them and
// answers with rows for the condition report. The model key stays on this server.
//
// Request (whole video):
//   { kind: "ingoing" | "outgoing" | "periodic", address: string,
//     rooms: [{ name, items: string[], frames: [{ index, time, marked, jpegBase64 }] }] }
// Reply:
//   { findings: [{ room, item, clean?, undamaged?, working?, comment?, frameIndex?, box? }] }
//
// Request (one frame while filming):  { live: true, room: string, jpegBase64: string }
// Reply:                              { damage: boolean, box?: [x, y, width, height] }  (0 to 1)

type Frame = { index: number; time: number; marked?: boolean; jpegBase64: string };
type Room = { name: string; items: string[]; frames: Frame[] };
type Body = { kind?: string; address?: string; rooms?: Room[]; live?: boolean; room?: string; jpegBase64?: string };
type Finding = {
  room: string;
  item: string;
  clean?: boolean;
  undamaged?: boolean;
  working?: boolean;
  comment?: string;
  frameIndex?: number;
  box?: number[];
};

const key = () => process.env.BELEEF_LLM_API_KEY ?? "";
const baseURL = () => (process.env.BELEEF_LLM_BASE_URL ?? "https://api.openai.com/v1").replace(/\/$/, "");
const model = () => process.env.BELEEF_LLM_VISION_MODEL ?? process.env.BELEEF_LLM_MODEL ?? "gpt-4o-mini";

async function ask(system: string, text: string, images: string[]): Promise<unknown> {
  const response = await fetch(`${baseURL()}/chat/completions`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${key()}` },
    body: JSON.stringify({
      model: model(),
      temperature: 0,
      response_format: { type: "json_object" },
      messages: [
        { role: "system", content: system },
        {
          role: "user",
          content: [
            { type: "text", text },
            ...images.map((b64) => ({ type: "image_url", image_url: { url: `data:image/jpeg;base64,${b64}` } })),
          ],
        },
      ],
    }),
  });
  if (!response.ok) throw new Error(`The vision model answered ${response.status}`);
  const data = (await response.json()) as { choices?: { message?: { content?: string } }[] };
  return JSON.parse(data.choices?.[0]?.message?.content ?? "{}");
}

const SYSTEM =
  "You help a property manager fill in a NSW residential tenancy condition report from stills of a video walk-through. " +
  "Only report what is clearly visible. Never guess. If an item is not visible in any still, leave it out. " +
  "Answer with JSON only.";

async function analyseRoom(room: Room): Promise<Finding[]> {
  const frames = room.frames.slice(0, 16);
  if (frames.length === 0) return [];
  const text =
    `Room: ${room.name}\n` +
    `Items on the form for this room: ${room.items.join("; ")}\n` +
    `The stills are numbered in order: ${frames.map((f, i) => `image ${i + 1} is frame ${f.index}${f.marked ? " (marked by the agent)" : ""}`).join(", ")}.\n` +
    `For each item you can clearly see, give: item (exactly as written above), clean (true/false), undamaged (true/false), ` +
    `working (true/false, only if you can tell), comment (a short factual note, e.g. "carpet stain near window"; empty if nothing to note), ` +
    `frameIndex (the frame number that shows it best) and, when there is damage or dirt, box as [x, y, width, height] from 0 to 1 in that frame.\n` +
    `Reply as {"findings":[...]}.`;
  const reply = (await ask(SYSTEM, text, frames.map((f) => f.jpegBase64))) as { findings?: Partial<Finding>[] };
  const allowed = new Set(room.items);
  const frameIds = new Set(frames.map((f) => f.index));
  return (reply.findings ?? [])
    .filter((f): f is Partial<Finding> & { item: string } => typeof f.item === "string" && allowed.has(f.item))
    .map((f) => ({
      room: room.name,
      item: f.item,
      clean: typeof f.clean === "boolean" ? f.clean : undefined,
      undamaged: typeof f.undamaged === "boolean" ? f.undamaged : undefined,
      working: typeof f.working === "boolean" ? f.working : undefined,
      comment: typeof f.comment === "string" ? f.comment.slice(0, 200) : undefined,
      frameIndex: typeof f.frameIndex === "number" && frameIds.has(f.frameIndex) ? f.frameIndex : undefined,
      box: Array.isArray(f.box) && f.box.length === 4 && f.box.every((n) => typeof n === "number") ? f.box : undefined,
    }));
}

export async function POST(request: Request) {
  if (!key()) {
    return NextResponse.json(
      { error: "Video analysis isn't set up on this server. Set BELEEF_LLM_API_KEY (and a vision-capable BELEEF_LLM_MODEL)." },
      { status: 501 },
    );
  }
  let body: Body;
  try {
    body = (await request.json()) as Body;
  } catch {
    return NextResponse.json({ error: "The request wasn't JSON." }, { status: 400 });
  }
  try {
    if (body.live) {
      if (!body.jpegBase64) return NextResponse.json({ damage: false });
      const reply = (await ask(
        SYSTEM,
        `This is one still from the ${body.room ?? "home"}. Is there clearly visible damage, a stain, mould, a crack, a hole or something broken? ` +
          `Reply as {"damage": true or false, "box": [x, y, width, height] from 0 to 1 when damage is true}. Say false unless you are confident.`,
        [body.jpegBase64],
      )) as { damage?: boolean; box?: number[] };
      const box = Array.isArray(reply.box) && reply.box.length === 4 ? reply.box : undefined;
      return NextResponse.json({ damage: reply.damage === true, box });
    }
    const rooms = (body.rooms ?? []).filter((r) => r && Array.isArray(r.frames) && Array.isArray(r.items));
    const findings: Finding[] = [];
    for (const room of rooms) {
      findings.push(...(await analyseRoom(room)));
    }
    return NextResponse.json({ findings });
  } catch (error) {
    return NextResponse.json({ error: error instanceof Error ? error.message : "The video couldn't be analysed." }, { status: 502 });
  }
}
