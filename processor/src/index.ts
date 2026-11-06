export {
  PlanError,
} from "./types.js";
export type {
  Bounds,
  ConfidenceLabel,
  Corner,
  Edit,
  Fixture,
  Flag,
  Floorplan,
  FloorplanSummary,
  Opening,
  PlanMeta,
  Pt,
  Room,
  SiteFeature,
  SiteFeatureKind,
  SiteFlag,
  SitePlan,
  Wall,
} from "./types.js";

export {
  boundsOf,
  centroid,
  northClockwiseFromPageUp,
  pointInPoly,
  shoelace,
  wrap180,
} from "./geometry.js";

export { parseRoomPlan, surfaceFromJson } from "./parse.js";
export { applyPreset, processParsed, processScan, recomputeGeometry, roomPoints } from "./process.js";
export { NUDGE_LIMIT_M, applyEdit } from "./edit.js";
export { ROOM_SUGGESTIONS, beleefAu, beleefFull, getPreset, listPresets } from "./presets.js";
export { bearingWords, roadBearingDeg, streetRuns } from "./street.js";
export { COACH, coachPhrase } from "./scan-coach.js";
export type { CoachHold, CoachReading } from "./scan-coach.js";
export { renderFloorplanSvg, sheetAspect } from "./render-floorplan.js";
export type { FloorplanRenderOptions, PlanTemplate } from "./render-floorplan.js";
export { meshesFromPlan } from "./meshes.js";
export type { MeshBuffer } from "./meshes.js";
export { buildSample, sampleMeta } from "./sample.js";
export type { SampleBundle, TruthRoom } from "./sample.js";
export { renderSiteSvg } from "./site-render.js";
export { applyTools, replyTo, replyWithModel, deliverSupportEmail, supportEmail, emailFrom, DEFAULT_EMAIL_FROM } from "./help.js";
export type { EditTool, HelpResult, RoomSnapshot, ChatTurn, SupportRequest } from "./help.js";
export { kindForObjects, roomConfidence, round1, squareRooms, squareWalls, validatePlan } from "./plan-geometry.js";
export type { GeoRoom, GeoWall, PlanIssue } from "./plan-geometry.js";
export { confirmSiteFlag } from "./site-edit.js";
