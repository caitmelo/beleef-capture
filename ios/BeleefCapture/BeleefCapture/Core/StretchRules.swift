import Foundation

/// When one room's short capture ends and the next begins. A whole home is scanned as a string of
/// short room captures on one camera session, joined at the end, so no single capture grows big
/// enough for the room scanner to give up or drift.
public struct StretchWatch: Equatable, Sendable {
    public enum Cut: Equatable, Sendable {
        case keepGoing
        /// The phone walked out of the room through a door.
        case leftThroughDoor
        /// About three minutes in one capture.
        case long
        /// The capture is getting close to the room scanner's size limit.
        case big
    }

    /// The longest one capture runs before it is saved and the next starts.
    public static let maxSeconds: Double = 180
    /// The widest one capture's walk may spread, in metres, before it is cut. The room scanner
    /// stops itself on spaces much over about 9 m across.
    public static let maxSpan: Double = 8
    /// A capture this young is never cut: the first seconds only find the room.
    public static let minSeconds: Double = 20

    private var minX = Double.infinity, maxX = -Double.infinity
    private var minY = Double.infinity, maxY = -Double.infinity
    /// The door the phone last went through the middle of, and whether it has since moved away from it.
    private var doorway: Point2?

    public init() {}

    public mutating func reset() { self = StretchWatch() }

    /// How far the walk has spread so far, as the longer side of the box around it.
    public var span: Double {
        guard minX.isFinite, minY.isFinite else { return 0 }
        return max(maxX - minX, maxY - minY)
    }

    /// `camera` is the phone seen from above; `doors` the middles of the doors and openings the
    /// room scanner has found in this capture; `room` the box around this capture's walls.
    public mutating func check(camera: Point2, doors: [Point2], room: (min: Point2, max: Point2)?, seconds: Double) -> Cut {
        minX = min(minX, camera.x); maxX = max(maxX, camera.x)
        minY = min(minY, camera.y); maxY = max(maxY, camera.y)
        if let near = doors.min(by: { $0.distance(to: camera) < $1.distance(to: camera) }), near.distance(to: camera) < 0.6 {
            doorway = near
        }
        guard seconds >= Self.minSeconds else { return .keepGoing }
        if seconds >= Self.maxSeconds { return .long }
        if span >= Self.maxSpan { return .big }
        // Through the door and clear of the room: past the door by a metre, and outside the room's walls.
        if let door = doorway, door.distance(to: camera) > 1.2, let room {
            let inside = camera.x > room.min.x + 0.3 && camera.x < room.max.x - 0.3
                && camera.y > room.min.y + 0.3 && camera.y < room.max.y - 0.3
            if !inside { return .leftThroughDoor }
        }
        return .keepGoing
    }
}

/// The scan screen's cues: one at a time, each shown at most twice in a room.
public enum ScanCue: String, CaseIterable, Sendable {
    case stepBack = "Step back so the floor and furniture are in view"
    case glass = "Glass ahead — walk along it slowly"
    case dark = "Too dark — turn on the lights"
    case bigRoom = "Big room — walk the edges first"
}

public struct CueBudget: Equatable, Sendable {
    public static let perRoom = 2
    /// How long a cue stays up once shown.
    public static let holdSeconds: Double = 4

    private var shown: [ScanCue: Int] = [:]
    private var showing: ScanCue?
    private var until: Double = 0

    public init() {}

    /// A new room: every cue may be shown again.
    public mutating func newRoom() {
        shown = [:]
        showing = nil
        until = 0
    }

    /// The cue to show now, given the one the scan would like to show (nil when nothing is wrong).
    public mutating func next(wanted: ScanCue?, now: Double) -> ScanCue? {
        if let showing, now < until { return showing }
        showing = nil
        guard let wanted, shown[wanted, default: 0] < Self.perRoom else { return nil }
        shown[wanted, default: 0] += 1
        showing = wanted
        until = now + Self.holdSeconds
        return wanted
    }
}

/// Where the walls the scan has not closed are, for the map and the line before Finish.
public enum CoverageGaps {
    public struct Line: Equatable, Sendable {
        public var a: Point2
        public var b: Point2
    }

    /// Each open wall end joined to the nearest other open end within 6 m (the wall most likely
    /// missing between them); an end with no partner gets a short stub carrying its wall on.
    /// `walls` are the walls the loose ends belong to.
    public static func lines(loose: [Point2], walls: [(Point2, Point2)]) -> [Line] {
        var out: [Line] = []
        var left = loose
        while let p = left.first {
            left.removeFirst()
            if let j = left.indices.min(by: { left[$0].distance(to: p) < left[$1].distance(to: p) }), left[j].distance(to: p) <= 6 {
                out.append(Line(a: p, b: left[j]))
                left.remove(at: j)
                continue
            }
            // The wall this end belongs to, to carry it on by 80 cm.
            var direction = Point2(0, 0)
            for (a, b) in walls {
                if a.distance(to: p) < 0.02 { direction = (a - b).normalized; break }
                if b.distance(to: p) < 0.02 { direction = (b - a).normalized; break }
            }
            if direction.length > 0.5 { out.append(Line(a: p, b: p + direction * 0.8)) }
        }
        return out
    }

    /// The line before Finish, or nil when every wall closes.
    public static func finishLine(count: Int, near place: String?) -> String? {
        guard count > 0 else { return nil }
        let walls = count == 1 ? "1 wall" : "\(count) walls"
        let at = place.map { " near \($0)" } ?? ""
        return "\(walls) not scanned\(at) — scan them or finish anyway"
    }

    /// A place word for the room an object is in, for "near the kitchen".
    public static func place(forObject name: String) -> String? {
        switch name {
        case "stove", "oven", "refrigerator", "dishwasher": return "the kitchen"
        case "bed": return "a bedroom"
        case "toilet", "bathtub": return "the bathroom"
        case "sink": return "the sink"
        case "washerDryer": return "the laundry"
        case "sofa", "television", "fireplace": return "the living room"
        case "table": return "the table"
        case "stairs": return "the stairs"
        default: return nil
        }
    }
}
