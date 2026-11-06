export type ChatTurn = { role: "user" | "assistant"; content: string };

export type EditTool =
  | { tool: "rename_room"; match: string; name: string }
  | { tool: "set_size"; match: string; width: number; depth: number }
  | { tool: "set_site_plan"; include: boolean };

export type RoomSnapshot = { id: string; name: string; width: number; depth: number };

export type HelpResult = {
  answer: string;
  solved: boolean;
  tools: EditTool[];
  preview: string | null;
};

const SUPPORT_TO = "caitlin.micallef@beleef.com.au";

/** Resend's shared sender. Used until a verified beleef.com.au domain replaces it. */
export const DEFAULT_EMAIL_FROM = "Beleef Capture <onboarding@resend.dev>";

export function emailFrom(): string {
  const set = process.env.BELEEF_EMAIL_FROM?.trim();
  return set ? set : DEFAULT_EMAIL_FROM;
}

const GUIDE: { test: RegExp; answer: string }[] = [
  { test: /rescan|missed|gap|open wall/i, answer: "On the review, an open wall is marked. Tap Rescan this area. Walk that spot again, then tap Complete scan. It merges into the same job." },
  { test: /scan|lidar|start/i, answer: "From Home, tap Scan. Walk slowly. White lines stay on what the phone has seen. Tap Complete scan when the home is covered." },
  { test: /site plan|satellite|drone/i, answer: "After the address you can add a site plan from a satellite view or a photo, or skip it. On the finished plan, the Site plan switch shows or hides it. Add site plan is there if you skipped it." },
  { test: /style|ausrealty|stone|test mode/i, answer: "Choose one plan: Ausrealty, Stone, or Stone 3D. Test mode, under Account, Developer, lets you make all three from one scan. Turn it off for a single plan." },
  { test: /edit|rename|measurement|wall|undo/i, answer: "Open the job, choose Floor plan, then Edit. You can rename a room, change its size, move it, split or merge, and add or remove a door or window. Undo and Redo are at the top. Save redraws the plan. You can also type a change in Help, check the preview, and tap Apply." },
  { test: /export|share|pdf|png|airdrop/i, answer: "On the finished plan, Share sends a PDF. PDF and PNG are beside it, including AirDrop from the share sheet." },
  { test: /address|gps/i, answer: "After Complete scan, the address is filled from the phone’s location. Correct it if needed, then tap Save my scan." },
];

export function answerHelp(message: string): { answer: string; solved: boolean } {
  const text = message.trim();
  if (!text) return { answer: "Ask about scanning, rescanning, site plans, styles, editing, or exporting.", solved: true };
  for (const item of GUIDE) {
    if (item.test.test(text)) return { answer: item.answer, solved: true };
  }
  return {
    answer: "I can’t answer that from the app guide. Tap Contact support and it will go to Caitlin with this chat.",
    solved: false,
  };
}

export function interpretEdit(message: string): EditTool[] {
  const text = message.trim();
  const rename = text.match(/^(?:change|rename)\s+(.+?)\s+to\s+(.+)$/i);
  if (rename) return [{ tool: "rename_room", match: tidy(rename[1]), name: tidy(rename[2]) }];
  const size = text.match(/^make\s+(.+?)\s+(\d+(?:\.\d+)?)\s*x\s*(\d+(?:\.\d+)?)/i);
  if (size) return [{ tool: "set_size", match: tidy(size[1]), width: round1(Number(size[2])), depth: round1(Number(size[3])) }];
  if (/remove the site plan/i.test(text)) return [{ tool: "set_site_plan", include: false }];
  if (/add the site plan|show the site plan/i.test(text)) return [{ tool: "set_site_plan", include: true }];
  return [];
}

export function applyTools(rooms: RoomSnapshot[], includeSite: boolean, tools: EditTool[]): { rooms: RoomSnapshot[]; includeSite: boolean; preview: string } {
  const next = rooms.map((room) => ({ ...room }));
  let site = includeSite;
  const notes: string[] = [];
  for (const tool of tools) {
    if (tool.tool === "set_site_plan") {
      site = tool.include;
      notes.push(tool.include ? "Show the site plan." : "Hide the site plan.");
      continue
    }
    const index = next.findIndex((room) => room.name.toLowerCase() === tool.match.toLowerCase());
    if (index < 0) {
      notes.push(`No room named ${tool.match}.`);
      continue;
    }
    if (tool.tool === "rename_room") {
      notes.push(`${next[index].name} becomes ${tool.name}.`);
      next[index].name = tool.name;
    } else {
      notes.push(`${next[index].name} becomes ${tool.width.toFixed(1)} x ${tool.depth.toFixed(1)} m.`);
      next[index].width = tool.width;
      next[index].depth = tool.depth;
    }
  }
  return { rooms: next, includeSite: site, preview: notes.join(" ") || "No change." };
}

export function replyTo(message: string, rooms: RoomSnapshot[] = [], includeSite = true): HelpResult {
  const tools = interpretEdit(message);
  if (tools.length) {
    const applied = applyTools(rooms, includeSite, tools);
    return { answer: applied.preview, solved: true, tools, preview: applied.preview };
  }
  const guide = answerHelp(message);
  return { answer: guide.answer, solved: guide.solved, tools: [], preview: null };
}

export type SupportRequest = {
  question: string;
  history: ChatTurn[];
  jobId: string;
  appVersion: string;
  device: string;
  screenshot?: string | null;
};

export function supportEmail(request: SupportRequest) {
  const lines = [
    `To: ${SUPPORT_TO}`,
    "Subject: Beleef Capture help",
    "",
    `Question: ${request.question}`,
    `Job: ${request.jobId || "none"}`,
    `App: ${request.appVersion}`,
    `Device: ${request.device}`,
    `Screenshot: ${request.screenshot ? "attached" : "none"}`,
    "",
    "Chat:",
    ...request.history.map((turn) => `${turn.role}: ${turn.content}`),
  ];
  return { to: SUPPORT_TO, subject: "Beleef Capture help", body: lines.join("\n") };
}

export function llmConfigured() {
  return Boolean(process.env.BELEEF_LLM_API_KEY);
}

export function emailConfigured() {
  return Boolean(process.env.BELEEF_EMAIL_API_KEY);
}

/** Sends only when BELEEF_EMAIL_API_KEY is set. Otherwise the message is queued, not dropped. */
export async function deliverSupportEmail(request: SupportRequest): Promise<{ to: string; mode: "sent" | "queued"; body: string }> {
  const email = supportEmail(request);
  const key = process.env.BELEEF_EMAIL_API_KEY;
  if (!key) return { to: email.to, mode: "queued", body: email.body };
  const from = emailFrom();
  const response = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
    body: JSON.stringify({ from, to: [email.to], subject: email.subject, text: email.body }),
  });
  if (!response.ok) return { to: email.to, mode: "queued", body: email.body };
  return { to: email.to, mode: "sent", body: email.body };
}

export async function replyWithModel(message: string, rooms: RoomSnapshot[], includeSite: boolean): Promise<HelpResult> {
  const key = process.env.BELEEF_LLM_API_KEY;
  if (!key) return replyTo(message, rooms, includeSite);
  const base = process.env.BELEEF_LLM_BASE_URL || "https://api.openai.com/v1";
  const model = process.env.BELEEF_LLM_MODEL || "gpt-4o-mini";
  try {
    const response = await fetch(`${base.replace(/\/$/, "")}/chat/completions`, {
      method: "POST",
      headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        model,
        messages: [
          { role: "system", content: "You edit Beleef floor plans. Call a tool when the user asks for a change. Otherwise answer briefly about scanning, rescanning, site plans, styles, editing, or exporting." },
          { role: "user", content: message },
        ],
        tools: [
          { type: "function", function: { name: "rename_room", parameters: { type: "object", properties: { match: { type: "string" }, name: { type: "string" } }, required: ["match", "name"] } } },
          { type: "function", function: { name: "set_size", parameters: { type: "object", properties: { match: { type: "string" }, width: { type: "number" }, depth: { type: "number" } }, required: ["match", "width", "depth"] } } },
          { type: "function", function: { name: "set_site_plan", parameters: { type: "object", properties: { include: { type: "boolean" } }, required: ["include"] } } },
        ],
      }),
    });
    if (!response.ok) return replyTo(message, rooms, includeSite);
    const payload = (await response.json()) as { choices?: { message?: { content?: string; tool_calls?: { function: { name: string; arguments: string } }[] } }[] };
    const calls = payload.choices?.[0]?.message?.tool_calls ?? [];
    const tools: EditTool[] = [];
    for (const call of calls) {
      const args = JSON.parse(call.function.arguments) as Record<string, unknown>;
      if (call.function.name === "rename_room") tools.push({ tool: "rename_room", match: String(args.match), name: String(args.name) });
      if (call.function.name === "set_size") tools.push({ tool: "set_size", match: String(args.match), width: round1(Number(args.width)), depth: round1(Number(args.depth)) });
      if (call.function.name === "set_site_plan") tools.push({ tool: "set_site_plan", include: Boolean(args.include) });
    }
    if (!tools.length) {
      const text = payload.choices?.[0]?.message?.content || answerHelp(message).answer;
      return { answer: text, solved: true, tools: [], preview: null };
    }
    const applied = applyTools(rooms, includeSite, tools);
    return { answer: applied.preview, solved: true, tools, preview: applied.preview };
  } catch {
    return replyTo(message, rooms, includeSite);
  }
}

function tidy(value: string) {
  return value.trim().replace(/[.?!]$/, "");
}

function round1(value: number) {
  return Math.round(value * 10) / 10;
}
