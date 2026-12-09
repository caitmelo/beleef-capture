import Foundation

// The words themselves are in Core/CoachVoice.swift (CoachCopy), shared with the spoken coach.

struct CoachReading {
    var speedMps: Double
    var hasMoved: Bool
    var wallCount: Int
    var maxWallHeightM: Double
    var openEndpoints: Int
    var elapsedSec: Double
    var cameraRiseM: Double
    var sawStairs: Bool
    var instructionSlowDown: Bool
}

struct CoachHold {
    var phrase: String
    var since: Date
}

func nextCoach(reading: CoachReading, held: CoachHold?, now: Date) -> CoachHold {
    if reading.speedMps > 0.7 || reading.instructionSlowDown {
        return CoachHold(phrase: CoachCopy.slow, since: now)
    }
    var next = CoachCopy.edge
    if !reading.hasMoved || reading.wallCount == 0 {
        next = CoachCopy.move
    } else if reading.sawStairs || reading.cameraRiseM > 0.45 {
        next = CoachCopy.stairs
    } else if reading.openEndpoints > 0 && reading.elapsedSec > 8 {
        next = CoachCopy.missed
    } else if reading.maxWallHeightM > 0 && reading.maxWallHeightM < 2.05 {
        next = CoachCopy.ceiling
    }
    if let held, held.phrase != next, now.timeIntervalSince(held.since) < 2.5 {
        return held
    }
    if let held, held.phrase == next {
        return held
    }
    return CoachHold(phrase: next, since: now)
}
