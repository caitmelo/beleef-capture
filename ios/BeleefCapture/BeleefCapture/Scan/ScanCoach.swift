import Foundation

/// Keep these words in step with processor/src/scan-coach.ts.
enum CoachCopy {
    static let move = "Move iPhone to start"
    static let brief = "Walk slowly. White lines stay on what you have scanned."
    static let slow = "Slow down"
    static let ceiling = "Point at the ceiling corner"
    static let edge = "Walk the edge of the room"
    static let missed = "You missed this wall"
    static let stairs = "Walk up the stairs, then scan the landing"
    static let slower = "Move slower"
    static let relocalize = "Point at where you stopped"
    static let dark = "It's quite dark. Turn on a light."
    static let battery = "Battery is low. Plug in if you can."
    static let hot = "The iPhone is very hot. Your scan is saved: resume when it cools."
    static let onStairs = "On the stairs: point the phone up the stairs, keep the steps in view, go slowly."
    static let plain = "Plain dark walls are hard to track. Keep the floor and furniture in view."
}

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
