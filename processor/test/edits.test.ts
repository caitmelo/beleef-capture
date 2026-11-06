import { describe, expect, it } from "vitest";
import { applyEdit } from "../src/edit.js";
import { processScan } from "../src/process.js";
import { buildSample } from "../src/sample.js";
import { PlanError } from "../src/types.js";

describe("minimal review edits", () => {
  const plan = processScan(buildSample(42).structure, buildSample(42).meta);

  it("renames, nudges 20 mm, flips, slides, and deletes", () => {
    const room = plan.rooms.find((r) => r.labels.includes("Kitchen"));
    expect(room).toBeTruthy();
    const renamed = applyEdit(plan, { type: "rename-room", roomId: room!.id, label: "Kitchenette" });
    expect(renamed.rooms.find((r) => r.id === room!.id)?.labels).toEqual(["Kitchenette"]);
    expect(renamed.rooms.find((r) => r.id === room!.id)?.labelLocked).toBe(true);

    const wall = plan.walls.find((w) => w.exterior && w.length > 2);
    expect(wall).toBeTruthy();
    const nudged = applyEdit(plan, { type: "nudge-wall", wallId: wall!.id, deltaM: 0.02 });
    const moved = nudged.walls.find((w) => w.id === wall!.id);
    expect(moved?.nudgedM).toBeCloseTo(0.02, 3);

    const door = plan.openings.find((o) => o.kind === "door");
    expect(door).toBeTruthy();
    const flipped = applyEdit(plan, { type: "flip-opening", openingId: door!.id });
    const after = flipped.openings.find((o) => o.id === door!.id);
    expect(after?.hinge !== door!.hinge || after?.side !== door!.side).toBe(true);
    const slid = applyEdit(plan, { type: "move-opening", openingId: door!.id, offsetM: door!.offset + 0.15 });
    expect(slid.openings.find((o) => o.id === door!.id)?.offset).toBeGreaterThan(door!.offset);

    const stray = plan.fixtures.find((f) => f.stray);
    expect(stray).toBeTruthy();
    const cleaned = applyEdit(plan, { type: "delete-fixture", fixtureId: stray!.id });
    expect(cleaned.fixtures.find((f) => f.id === stray!.id)).toBeUndefined();
  });

  it("rejects a 1 m nudge and any drawing edit", () => {
    const wall = plan.walls[0];
    expect(() => applyEdit(plan, { type: "nudge-wall", wallId: wall.id, deltaM: 1 })).toThrow(PlanError);
    expect(() => applyEdit(plan, { type: "add-wall" } as never)).toThrow(/can't draw/i);
  });
});
