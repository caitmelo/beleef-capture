import { describe, expect, it } from "vitest";
import { COACH, coachPhrase, type CoachReading } from "../src/scan-coach.js";

const quiet: CoachReading = {
  speedMps: 0.2,
  hasMoved: true,
  wallCount: 4,
  maxWallHeightM: 2.4,
  openEndpoints: 0,
  elapsedSec: 12,
  cameraRiseM: 0,
  sawStairs: false,
  instructionSlowDown: false,
};

describe("scan coach", () => {
  it("waits for a move and a wall", () => {
    expect(coachPhrase({ ...quiet, hasMoved: false, wallCount: 0, elapsedSec: 1 }, null, 0).phrase).toBe(COACH.move);
    expect(coachPhrase({ ...quiet, hasMoved: true, wallCount: 0 }, null, 1).phrase).toBe(COACH.move);
  });

  it("interrupts with slow down", () => {
    const held = { phrase: COACH.edge, sinceSec: 0 };
    expect(coachPhrase({ ...quiet, speedMps: 0.9 }, held, 1).phrase).toBe(COACH.slow);
    expect(coachPhrase({ ...quiet, instructionSlowDown: true }, held, 1).phrase).toBe(COACH.slow);
  });

  it("guides stairs, then a missed wall, then the ceiling", () => {
    expect(coachPhrase({ ...quiet, sawStairs: true }, null, 3).phrase).toBe(COACH.stairs);
    expect(coachPhrase({ ...quiet, cameraRiseM: 0.6 }, null, 3).phrase).toBe(COACH.stairs);
    expect(coachPhrase({ ...quiet, openEndpoints: 2 }, null, 9).phrase).toBe(COACH.missed);
    expect(coachPhrase({ ...quiet, maxWallHeightM: 1.8 }, null, 4).phrase).toBe(COACH.ceiling);
    expect(coachPhrase(quiet, null, 4).phrase).toBe(COACH.edge);
  });

  it("holds a prompt for two and a half seconds", () => {
    const held = { phrase: COACH.edge, sinceSec: 10 };
    const missed = { ...quiet, openEndpoints: 1 };
    expect(coachPhrase(missed, held, 12).phrase).toBe(COACH.edge);
    expect(coachPhrase(missed, held, 12.5).phrase).toBe(COACH.missed);
  });
});
