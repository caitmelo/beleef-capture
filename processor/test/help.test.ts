import { describe, expect, it } from "vitest";
import { applyTools, deliverSupportEmail, emailFrom, replyTo, supportEmail, DEFAULT_EMAIL_FROM, type RoomSnapshot } from "../src/help.js";

const rooms: RoomSnapshot[] = [
  { id: "living", name: "Living", width: 5.4, depth: 4.0 },
  { id: "bed2", name: "Bed 2", width: 3.6, depth: 3.1 },
  { id: "bed3", name: "Bed 3", width: 3.0, depth: 3.1 },
];

describe("help edits", () => {
  it("renames Living to Lounge Room", () => {
    const result = replyTo("change Living to Lounge Room", rooms, true);
    expect(result.tools).toEqual([{ tool: "rename_room", match: "Living", name: "Lounge Room" }]);
    const applied = applyTools(rooms, true, result.tools);
    expect(applied.rooms.find((room) => room.id === "living")?.name).toBe("Lounge Room");
    expect(result.preview).toContain("Lounge Room");
  });

  it("sets Bed 2 to 3.2 x 3.6", () => {
    const result = replyTo("make Bed 2 3.2 x 3.6", rooms, true);
    expect(result.tools[0]).toMatchObject({ tool: "set_size", match: "Bed 2", width: 3.2, depth: 3.6 });
    const applied = applyTools(rooms, true, result.tools);
    expect(applied.rooms.find((room) => room.id === "bed2")).toMatchObject({ width: 3.2, depth: 3.6 });
  });

  it("removes the site plan", () => {
    const result = replyTo("remove the site plan", rooms, true);
    expect(result.tools).toEqual([{ tool: "set_site_plan", include: false }]);
    expect(applyTools(rooms, true, result.tools).includeSite).toBe(false);
  });

  it("renames Bed 3 to Study", () => {
    const result = replyTo("rename Bed 3 to Study", rooms, true);
    const applied = applyTools(rooms, true, result.tools);
    expect(applied.rooms.find((room) => room.id === "bed3")?.name).toBe("Study");
  });

  it("answers a scanning question", () => {
    const result = replyTo("How do I rescan a missed wall?", rooms, true);
    expect(result.solved).toBe(true);
    expect(result.tools).toHaveLength(0);
    expect(result.answer.toLowerCase()).toContain("rescan");
  });

  it("escalates when it cannot answer", async () => {
    const result = replyTo("What is the capital of France?", rooms, true);
    expect(result.solved).toBe(false);
    const previous = process.env.BELEEF_EMAIL_API_KEY;
    delete process.env.BELEEF_EMAIL_API_KEY;
    const sent = await deliverSupportEmail({
      question: "What is the capital of France?",
      history: [
        { role: "user", content: "What is the capital of France?" },
        { role: "assistant", content: result.answer },
      ],
      jobId: "job-42",
      appVersion: "1.0",
      device: "iPhone",
      screenshot: null,
    });
    expect(sent.to).toBe("caitlin.micallef@beleef.com.au");
    expect(sent.mode).toBe("queued");
    expect(sent.body).toContain("job-42");
    expect(sent.body).toContain("What is the capital of France?");
    const email = supportEmail({
      question: "Contact support",
      history: [{ role: "user", content: "Contact support" }],
      jobId: "job-42",
      appVersion: "1.0 (202610290113)",
      device: "iPhone17,1",
    });
    expect(email.to).toBe("caitlin.micallef@beleef.com.au");
    expect(email.body).toContain("202610290113");
    if (previous) process.env.BELEEF_EMAIL_API_KEY = previous;
  });

  it("sends from Resend's onboarding address unless BELEEF_EMAIL_FROM is set", () => {
    const previous = process.env.BELEEF_EMAIL_FROM;
    delete process.env.BELEEF_EMAIL_FROM;
    expect(emailFrom()).toBe(DEFAULT_EMAIL_FROM);
    expect(emailFrom()).toBe("Beleef Capture <onboarding@resend.dev>");
    process.env.BELEEF_EMAIL_FROM = "Office <plans@example.com>";
    expect(emailFrom()).toBe("Office <plans@example.com>");
    if (previous) process.env.BELEEF_EMAIL_FROM = previous;
    else delete process.env.BELEEF_EMAIL_FROM;
  });
});
