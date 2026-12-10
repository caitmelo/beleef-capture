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
        /// The phone went outside, or came back in: outdoor captures are kept apart from the house.
        case outdoors
    }

    /// The longest one capture runs before it is saved and the next starts.
    public static let maxSeconds: Double = 180
    /// The widest one capture's walk may spread, in metres, before it is cut. The room scanner
    /// stops itself on spaces much over about 9 m across.
    public static let maxSpan: Double = 8
    /// The widest the walls of one capture may spread before it is cut: Apple documents one room scan for
    /// spaces up to about 30 × 30 ft (9 m).
    public static let maxRoomSide: Double = 9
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
        if let room, max(room.max.x - room.min.x, room.max.y - room.min.y) >= Self.maxRoomSide { return .big }
        // Through the door and clear of the room: past the door by a metre, and outside the room's walls.
        // A room is only left once enough of it is known: a box under 1.5 m a side is a scrap of wall.
        if let door = doorway, door.distance(to: camera) > 1.2, let room,
           room.max.x - room.min.x >= 1.5, room.max.y - room.min.y >= 1.5 {
            let inside = camera.x > room.min.x + 0.3 && camera.x < room.max.x - 0.3
                && camera.y > room.min.y + 0.3 && camera.y < room.max.y - 0.3
            if !inside { return .leftThroughDoor }
        }
        return .keepGoing
    }
}

/// A door or opening the room scanner found: where it is seen from above, the height of its bottom
/// edge and how tall it is.
public struct DoorwayCandidate: Equatable, Sendable {
    public var centre: Point2
    public var bottom: Double
    public var height: Double

    public init(centre: Point2, bottom: Double, height: Double) {
        self.centre = centre
        self.bottom = bottom
        self.height = height
    }
}

extension StretchWatch {
    /// The doorways a person can walk through, from what the room scanner calls doors and openings.
    /// A window is never one: anything starting more than 35 cm above the floor, shorter than 1.7 m,
    /// or within half a metre of a window the scanner found is left out. `floor` is the height of the
    /// room's floor (the lowest wall bottom), when known.
    public static func doorways(_ found: [DoorwayCandidate], windows: [Point2], floor: Double?) -> [Point2] {
        found.filter { d in
            if d.height < 1.7 { return false }
            if let floor, d.bottom - floor > 0.35 { return false }
            return !windows.contains { $0.distance(to: d.centre) < 0.5 }
        }.map(\.centre)
    }
}

/// Whether an automatic room cut may happen: never within a minute of the last one, and never twice
/// in the same room (the room being captured is the one the last cut ended in, or the phone is still
/// standing in it). Keeps "Room saved" from firing again and again while the user stays put.
public struct CutGate: Equatable, Sendable {
    /// Seconds after one automatic cut before another may happen.
    public static let minGap: Double = 60

    private var lastAt: Double?
    private var lastBox: [Double]?
    public private(set) var cuts = 0

    public init() {}

    static func inside(_ p: Point2, _ box: [Double], margin: Double) -> Bool {
        p.x > box[0] + margin && p.x < box[2] - margin && p.y > box[1] + margin && p.y < box[3] - margin
    }

    /// How much of the smaller of two boxes lies in the other, 0 to 1.
    static func overlap(_ a: [Double], _ b: [Double]) -> Double {
        let w = min(a[2], b[2]) - max(a[0], b[0]), h = min(a[3], b[3]) - max(a[1], b[1])
        guard w > 0, h > 0 else { return 0 }
        let smaller = min((a[2] - a[0]) * (a[3] - a[1]), (b[2] - b[0]) * (b[3] - b[1]))
        return smaller > 0 ? w * h / smaller : 0
    }

    /// `room` is the box around the walls of the room being captured; `camera` where the phone is.
    public func allows(now: Double, room: (min: Point2, max: Point2)?, camera: Point2) -> Bool {
        if let lastAt, now - lastAt < Self.minGap { return false }
        guard let last = lastBox else { return true }
        if Self.inside(camera, last, margin: 0.3) { return false }
        if let room, Self.overlap([room.min.x, room.min.y, room.max.x, room.max.y], last) > 0.6 { return false }
        return true
    }

    public mutating func record(now: Double, room: (min: Point2, max: Point2)?) {
        lastAt = now
        lastBox = room.map { [$0.min.x, $0.min.y, $0.max.x, $0.max.y] }
        cuts += 1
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
