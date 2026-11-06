import { boundsOf, shoelace } from "./geometry.js";
import type { SitePlan } from "./types.js";
import { PlanError } from "./types.js";

export function confirmSiteFlag(plan: SitePlan, flagId: string, choice: "primary" | "secondary"): SitePlan {
  const next = structuredClone(plan) as SitePlan;
  const flag = next.flags.find((f) => f.id === flagId);
  if (!flag) throw new PlanError("That item isn't waiting for a tap.");
  if (flag.status !== "pending") throw new PlanError("That item is already confirmed.");
  if (choice === "primary") {
    flag.status = "confirmed";
    if (flag.kind === "feature" && flag.featureId) {
      const feature = next.features.find((item) => item.id === flag.featureId);
      if (feature) feature.flagged = false;
    }
  } else if (flag.kind === "feature") {
    if (flag.featureId) next.features = next.features.filter((item) => item.id !== flag.featureId);
    flag.status = "rejected";
  } else if (flag.kind === "scale") {
    applyGpsScale(next);
    flag.status = "rejected";
  } else if (flag.kind === "vegetation") {
    const id = flag.featureId;
    next.features = next.features.filter((f) => f.id !== id);
    next.trees = next.trees.filter((t) => t.id !== id);
    flag.status = "rejected";
  } else {
    throw new PlanError("Confirm the flagged item. There's nothing to draw.");
  }
  next.ready = next.flags.every((f) => f.status !== "pending");
  next.bounds = boundsOf(next.features.flatMap((f) => f.polygon));
  return next;
}

function applyGpsScale(plan: SitePlan) {
  if (plan.exifMetresPerPixel == null || plan.metresPerPixel <= 0) {
    throw new PlanError("This photo has no GPS scale to switch to.");
  }
  const ratio = plan.exifMetresPerPixel / plan.metresPerPixel;
  const scalePt = (p: { x: number; y: number }) => ({ x: p.x * ratio, y: p.y * ratio });
  for (const feature of plan.features) {
    feature.polygon = feature.polygon.map(scalePt);
    feature.area = Math.abs(shoelace(feature.polygon));
  }
  for (const tree of plan.trees) {
    tree.x *= ratio;
    tree.y *= ratio;
    tree.r *= ratio;
  }
  plan.metresPerPixel = plan.exifMetresPerPixel;
  plan.scaleSource = "drone-gps";
  plan.scaleDisagreement = 0;
  plan.lotArea = plan.features.find((f) => f.kind === "lot")?.area ?? plan.lotArea * ratio * ratio;
  const house = plan.features.find((f) => f.kind === "house");
  const granny = plan.features.find((f) => f.kind === "granny-flat");
  plan.siteCoverage = plan.lotArea > 0 ? ((house?.area ?? 0) + (granny?.area ?? 0)) / plan.lotArea : 0;
  if (plan.setbacks) {
    plan.setbacks = {
      front: plan.setbacks.front * ratio,
      rear: plan.setbacks.rear * ratio,
      left: plan.setbacks.left * ratio,
      right: plan.setbacks.right * ratio,
    };
  }
  if (plan.footprint) {
    plan.footprint = { width: plan.footprint.width * ratio, depth: plan.footprint.depth * ratio };
  }
  plan.notes = [...plan.notes, "Scale switched to drone GPS altitude."];
}
