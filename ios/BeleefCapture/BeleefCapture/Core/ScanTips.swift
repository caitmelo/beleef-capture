import Foundation

// Short tips on the coach pill for things that quietly spoil a scan (93 Clarke St: matte black walls and joinery,
// the room scanner losing its place, and a phone in Low Power Mode). Each is one line, shown for a few seconds.

/// "Dark walls": LiDAR reads matte black poorly. When the middle of the camera picture is dark while the room
/// itself is lit (so it is the surfaces, not the light) and the scanner is finding few walls, for a few seconds
/// running, the tip shows once a stretch.
public struct DarkWallWatch: Equatable, Sendable {
    public static let line = "Dark walls: go slower and stay 1–2 m away"
    /// Mean brightness (0–1) of the middle of the camera picture below which the surfaces look dark.
    public static let darkBelow = 0.22
    /// ARKit's ambient intensity at or above which the room is lit (the dark is the walls, not the light).
    public static let litFrom = 300.0
    /// Fewer walls than this in the stretch is few; so is no new wall for `stuckSeconds`.
    public static let fewWalls = 3
    public static let stuckSeconds = 8.0
    /// How long it must hold before the tip shows.
    public static let holdSeconds = 4.0

    private var since: Double?
    private var walls = -1
    private var wallsAt: Double?
    public private(set) var shown = false

    public init() {}

    /// A new reading. `luma`: the picture's middle brightness (0–1), `ambient`: ARKit's light estimate, `walls`:
    /// walls the scanner has in this stretch. Returns true once, when the tip should show.
    public mutating func note(luma: Double?, ambient: Double?, walls count: Int, now: Double) -> Bool {
        if count != walls {
            walls = count
            wallsAt = now
        }
        let stuck = now - (wallsAt ?? now) >= Self.stuckSeconds
        guard let l = luma, let a = ambient, l < Self.darkBelow, a >= Self.litFrom, count < Self.fewWalls || stuck else {
            since = nil
            return false
        }
        let start = since ?? now
        since = start
        guard !shown, now - start >= Self.holdSeconds else { return false }
        shown = true
        return true
    }

    /// A new stretch of the scan: the tip may show again.
    public mutating func newStretch() {
        shown = false
        since = nil
        walls = -1
        wallsAt = nil
    }
}

public enum ScanTips {
    /// After the room scanner stopped because the camera lost its place, and started again.
    public static let lostPlace = "Lost its place — walk back to a room already outlined"
    /// At the start of a scan when iOS Low Power Mode is on.
    public static let lowPower = "Low Power Mode slows scanning — turn it off"
    /// How long a tip stays on the pill.
    public static let showSeconds = 5.0

    /// The tip for a room scanner error it carried on after, if any.
    public static func afterStop(kind: String) -> String? {
        kind == "worldTrackingFailure" ? lostPlace : nil
    }

    /// The same, knowing whether the camera still knows where it is. The room scanner can stop with a tracking
    /// failure while the camera itself keeps its place: the next capture then carries on in the same place, and
    /// telling the user to walk back (offices, Dec 2026: "it kept asking me to go back where I scanned") only
    /// stops them for nothing. When the camera has really lost its place, its own card says so.
    public static func afterStop(kind: String, tracking: Bool) -> String? {
        tracking ? nil : afterStop(kind: kind)
    }

    /// The short line for a room scanner error it carried on after: with the camera still tracking, a tracking
    /// failure is only a restart.
    public static let restartedLine = "Saved — carrying on."
    public static func stopLine(kind: String, line: String, tracking: Bool) -> String {
        kind == "worldTrackingFailure" && tracking ? restartedLine : line
    }

    /// The tip at the start of a scan, if any.
    public static func atStart(lowPowerMode: Bool) -> String? {
        lowPowerMode ? lowPower : nil
    }
}

/// One tip on the pill until a moment: a newer one replaces it.
public struct TipTimer: Equatable, Sendable {
    public private(set) var line: String?
    private var until = 0.0

    public init() {}

    public mutating func show(_ text: String, now: Double, seconds: Double = ScanTips.showSeconds) {
        line = text
        until = now + seconds
    }

    /// The tip showing at `now`, if any.
    public func current(_ now: Double) -> String? {
        guard let line, now < until else { return nil }
        return line
    }
}
