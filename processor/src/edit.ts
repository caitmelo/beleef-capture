import { dist } from "./geometry.js";
import { applyPreset, recomputeGeometry } from "./process.js";
import type { Edit, Floorplan } from "./types.js";
import { PlanError } from "./types.js";

export const NUDGE_LIMIT_M = 0.3;

export function applyEdit(plan: Floorplan, edit: Edit): Floorplan {
  const next = structuredClone(plan) as Floorplan;
  switch (edit.type) {
    case "rename-room": {
      const room = next.rooms.find((r) => r.id === edit.roomId);
      if (!room) throw new PlanError("That room isn't on this plan.");
      const label = edit.label.trim().replace(/\s+/g, " ");
      if (label.length < 1 || label.length > 32) throw new PlanError("A room label needs 1–32 characters.");
      room.labels = [label];
      room.labelLocked = true;
      room.inferred = false;
      break;
    }
    case "nudge-wall":
      nudgeWall(next, edit.wallId, edit.deltaM);
      break;
    case "move-opening": {
      const opening = next.openings.find((o) => o.id === edit.openingId);
      if (!opening) throw new PlanError("That opening isn't on this plan.");
      const wall = next.walls.find((w) => w.id === opening.wallId);
      if (!wall) throw new PlanError("That opening isn't on a wall.");
      const max = Math.max(0.04, wall.length - opening.width - 0.04);
      opening.offset = Math.max(0.04, Math.min(max, edit.offsetM));
      break;
    }
    case "flip-opening": {
      const opening = next.openings.find((o) => o.id === edit.openingId);
      if (!opening) throw new PlanError("That opening isn't on this plan.");
      if (opening.kind === "window") {
        opening.side = opening.side === 1 ? -1 : 1;
      } else if (opening.hinge === 0 && opening.side === 1) opening.hinge = 1;
      else if (opening.hinge === 1 && opening.side === 1) {
        opening.hinge = 0;
        opening.side = -1;
      } else if (opening.hinge === 0 && opening.side === -1) opening.hinge = 1;
      else {
        opening.hinge = 0;
        opening.side = 1;
      }
      break;
    }
    case "delete-fixture": {
      const before = next.fixtures.length;
      next.fixtures = next.fixtures.filter((f) => f.id !== edit.fixtureId);
      if (next.fixtures.length === before) throw new PlanError("That object isn't on this plan.");
      break;
    }
    case "apply-preset":
      applyPreset(next, edit.presetId);
      return next;
    default:
      throw new PlanError("Review can rename, nudge, flip, slide, or remove. It can't draw a plan.");
  }
  recomputeGeometry(next);
  return next;
}

function nudgeWall(plan: Floorplan, wallId: string, deltaM: number) {
  if (!Number.isFinite(deltaM) || Math.abs(deltaM) < 1e-6) return;
  if (Math.abs(deltaM) > NUDGE_LIMIT_M) {
    throw new PlanError("A nudge can move a wall by at most 300 mm.");
  }
  const wall = plan.walls.find((w) => w.id === wallId);
  if (!wall) throw new PlanError("That wall isn't on this plan.");
  const a = plan.corners.find((c) => c.id === wall.a);
  const b = plan.corners.find((c) => c.id === wall.b);
  if (!a || !b) throw new PlanError("That wall isn't on this plan.");
  const horizontal = Math.abs(a.y - b.y) < 0.02;
  const vertical = Math.abs(a.x - b.x) < 0.02;
  if (!horizontal && !vertical) throw new PlanError("Only a straightened wall can be nudged.");
  const current = horizontal ? a.y : a.x;
  const base = horizontal ? a.baseY : a.baseX;
  if (Math.abs(current + deltaM - base) > NUDGE_LIMIT_M + 1e-4) {
    throw new PlanError("That's as far as a nudge can go. The scan still owns the plan.");
  }
  const line = current;
  for (const corner of plan.corners) {
    if (horizontal && Math.abs(corner.y - line) < 0.015) corner.y = line + deltaM;
    if (vertical && Math.abs(corner.x - line) < 0.015) corner.x = line + deltaM;
  }
  for (const room of plan.rooms) {
    const pts = room.cornerIds.map((id) => plan.corners.find((c) => c.id === id)!).filter(Boolean);
    const xs = pts.map((p) => p.x);
    const ys = pts.map((p) => p.y);
    if (Math.max(...xs) - Math.min(...xs) < 0.85 || Math.max(...ys) - Math.min(...ys) < 0.85) {
      throw new PlanError("That nudge would collapse a room.");
    }
  }
  wall.nudgedM = (horizontal ? a.y : a.x) - base;
  // Touch length so a no-op solver isn't required; recomputeGeometry refreshes it.
  wall.length = dist(a, b);
}
