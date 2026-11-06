export type ConfidenceLabel = "high" | "medium" | "low";

export type Pt = { x: number; y: number };

export type Bounds = { minX: number; minY: number; maxX: number; maxY: number };

export type Flag = {
  id: string;
  kind: "wall" | "opening" | "fixture" | "room";
  targetId: string;
  message: string;
};

export type Corner = {
  id: string;
  x: number;
  y: number;
  baseX: number;
  baseY: number;
};

export type Wall = {
  id: string;
  a: string;
  b: string;
  thickness: number;
  exterior: boolean;
  height: number;
  confidence: number;
  flags: string[];
  sources: { id: string; length: number }[];
  /** Solved length in metres. */
  length: number;
  nudgedM: number;
};

export type OpeningKind = "door" | "window" | "opening";

export type Opening = {
  id: string;
  wallId: string;
  kind: OpeningKind;
  /** Metres from corner a along the wall. */
  offset: number;
  width: number;
  height: number;
  sill: number;
  /** +1 = left of a→b, -1 = right. */
  side: 1 | -1;
  /** 0 = hinge at the start of the opening, 1 = hinge at the end. */
  hinge: 0 | 1;
  confidence: number;
  flags: string[];
  sourceId: string;
};

export type Fixture = {
  id: string;
  category: string;
  x: number;
  y: number;
  width: number;
  depth: number;
  /** Radians, local +X in plan space. */
  rotation: number;
  height: number;
  confidence: number;
  stray: boolean;
  fixed: boolean;
  flags: string[];
  sourceId: string;
};

export type Room = {
  id: string;
  cornerIds: string[];
  /** RoomPlan section categories whose centres fall in this room. */
  categories: string[];
  /** Lines drawn in the room, top to bottom. */
  labels: string[];
  labelLocked: boolean;
  inferred: boolean;
  area: number;
  width: number;
  depth: number;
  confidence: number;
  flags: string[];
};

export type FloorplanSummary = {
  beds: number;
  baths: number;
  internalArea: number;
  confidence: number;
  maxWallLengthError: number;
  meanWallLengthError: number;
  dimensionCheck: "pass" | "review";
};

export type Floorplan = {
  id: string;
  corners: Corner[];
  walls: Wall[];
  openings: Opening[];
  rooms: Room[];
  fixtures: Fixture[];
  /** Clockwise degrees from plan-up to true north. */
  northClockwiseDeg: number;
  bounds: Bounds;
  presetId: string;
  summary: FloorplanSummary;
  flags: Flag[];
  meta: PlanMeta;
  processing: {
    droppedWallIds: string[];
    alignmentCcwDeg: number;
    notes: string[];
  };
};

export type PlanMeta = {
  addressLine1: string;
  addressLine2: string;
  agencyName: string;
  logoText: string;
  capturedAt?: string;
  captureMethod?: string;
  deviceModel?: string;
  level?: string;
  /** Used as-is. The arrow is not rotated again. */
  trueNorthClockwiseFromPlanUpDeg?: number;
  /** Compass bearing of the initial camera look direction. */
  cameraFacingHeadingDeg?: number;
  disclaimer?: string;
};

export type Edit =
  | { type: "rename-room"; roomId: string; label: string }
  | { type: "nudge-wall"; wallId: string; deltaM: number }
  | { type: "move-opening"; openingId: string; offsetM: number }
  | { type: "flip-opening"; openingId: string }
  | { type: "delete-fixture"; fixtureId: string }
  | { type: "apply-preset"; presetId: string };

export type SiteFeatureKind =
  | "lot"
  | "house"
  | "roof"
  | "granny-flat"
  | "outbuilding"
  | "driveway"
  | "pool"
  | "deck"
  | "garden"
  | "tree"
  | "fence";

export type SiteFeature = {
  id: string;
  kind: SiteFeatureKind;
  label: string;
  /** Closed ring, metres, y increases south. */
  polygon: Pt[];
  area: number;
  confidence: number;
  flagged: boolean;
};

export type SiteFlag = {
  id: string;
  kind: "scale" | "vegetation" | "feature";
  featureId?: string;
  title: string;
  detail: string;
  /** What the primary tap does. */
  recommendation: "keep-scan-scale" | "keep-feature" | "drop-feature";
  status: "pending" | "confirmed" | "rejected";
};

export type SitePlan = {
  id: string;
  /** Where the lot drawing came from. The house is always the scan. */
  source: "drone" | "satellite";
  features: SiteFeature[];
  trees: { id: string; x: number; y: number; r: number; flagged: boolean; confidence: number }[];
  flags: SiteFlag[];
  northClockwiseDeg: number;
  scaleSource: "lidar-footprint" | "drone-gps" | "known-dimension" | "satellite";
  metresPerPixel: number;
  exifMetresPerPixel: number | null;
  scaleDisagreement: number | null;
  lotArea: number;
  siteCoverage: number;
  setbacks: { front: number; rear: number; left: number; right: number } | null;
  bounds: Bounds;
  meta: PlanMeta;
  footprint: { width: number; depth: number } | null;
  notes: string[];
  ready: boolean;
};

export class PlanError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "PlanError";
  }
}
