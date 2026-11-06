/** Phrases spoken on the capture screen. The iOS app uses the same words. */
export const COACH = {
  move: "Move iPhone to start",
  slow: "Slow down",
  ceiling: "Point at the ceiling corner",
  edge: "Walk the edge of the room",
  missed: "You missed this wall",
  stairs: "Walk up the stairs, then scan the landing",
} as const;

export type CoachReading = {
  speedMps: number;
  hasMoved: boolean;
  wallCount: number;
  maxWallHeightM: number;
  openEndpoints: number;
  elapsedSec: number;
  cameraRiseM: number;
  sawStairs: boolean;
  instructionSlowDown: boolean;
};

export type CoachHold = { phrase: string; sinceSec: number };

/**
 * Slow down wins immediately. Everything else waits 2.5 seconds so the
 * prompt does not flicker. Order after that: start, stairs, a missed wall,
 * the ceiling, then the edge of the room.
 */
export function coachPhrase(reading: CoachReading, held: CoachHold | null, nowSec: number): CoachHold {
  if (reading.speedMps > 0.7 || reading.instructionSlowDown) {
    return { phrase: COACH.slow, sinceSec: nowSec };
  }
  let next: string = COACH.edge;
  if (!reading.hasMoved || reading.wallCount === 0) next = COACH.move;
  else if (reading.sawStairs || reading.cameraRiseM > 0.45) next = COACH.stairs;
  else if (reading.openEndpoints > 0 && reading.elapsedSec > 8) next = COACH.missed;
  else if (reading.maxWallHeightM > 0 && reading.maxWallHeightM < 2.05) next = COACH.ceiling;
  if (held && held.phrase !== next && nowSec - held.sinceSec < 2.5) return held;
  if (held?.phrase === next) return held;
  return { phrase: next, sinceSec: nowSec };
}
