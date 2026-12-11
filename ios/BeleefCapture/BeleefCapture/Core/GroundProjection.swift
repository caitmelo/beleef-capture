import Foundation

/// What the phone recorded while it was outside during a scan. Everything is in the scan's own
/// coordinates (x and z seen from above, y up) until it is placed on the plan.
public struct OutdoorTrack: Codable, Equatable, Sendable {
    /// Where the camera was, about twice a second.
    public struct Pose: Codable, Equatable, Sendable {
        public var time: Double
        public var x: Double
        public var y: Double
        public var z: Double

        public init(time: Double, x: Double, y: Double, z: Double) {
            self.time = time; self.x = x; self.y = y; self.z = z
        }
    }

    /// One still kept for the overhead picture, with where the camera was and how it sees.
    public struct Key: Codable, Equatable, Sendable {
        public var file: String
        public var camera: GroundCamera
        /// Height of the ground under this view.
        public var groundY: Double

        public init(file: String, camera: GroundCamera, groundY: Double) {
            self.file = file; self.camera = camera; self.groundY = groundY
        }
    }

    /// Something the user named as they passed it, or the app named by itself.
    public struct Mark: Codable, Equatable, Sendable {
        public var kind: String
        public var x: Double
        public var z: Double
        /// The outdoor sighting it came from, so a later answer can change or remove it. Nil for a + mark.
        public var id: String?
        /// "ai" when the app named it by itself, "ai-asked" when the user answered the app's card; nil for +.
        public var source: String?
        /// Seen but never confirmed: drawn with a "?" and asked about on the site plan.
        public var unsure: Bool?

        public init(kind: String, x: Double, z: Double, id: String? = nil, source: String? = nil, unsure: Bool? = nil) {
            self.kind = kind; self.x = x; self.z = z
            self.id = id; self.source = source; self.unsure = unsure
        }
    }

    /// A straight thing the laser saw nearby: an upright surface (fence, wall, shed side) or a step
    /// in the ground (pool edge, retaining wall).
    public struct Line: Codable, Equatable, Sendable {
        public var ax: Double
        public var az: Double
        public var bx: Double
        public var bz: Double
        /// "upright" or "step".
        public var kind: String
        /// How tall the upright is, or how high the step, in metres.
        public var height: Double

        public init(ax: Double, az: Double, bx: Double, bz: Double, kind: String, height: Double) {
            self.ax = ax; self.az = az; self.bx = bx; self.bz = bz; self.kind = kind; self.height = height
        }
    }

    public var poses: [Pose] = []
    public var keys: [Key] = []
    public var marks: [Mark] = []
    public var lines: [Line] = []
    /// True once the phone came back to where the scan began.
    public var backAtStart: Bool?

    public init() {}

    public var isEmpty: Bool { poses.count < 4 && keys.isEmpty && marks.isEmpty }

    /// Metres walked outside.
    public var distance: Double {
        guard poses.count > 1 else { return 0 }
        var d = 0.0
        for i in 1..<poses.count {
            let a = poses[i - 1], b = poses[i]
            let step = ((a.x - b.x) * (a.x - b.x) + (a.z - b.z) * (a.z - b.z)).squareRoot()
            if step < 3 { d += step } // a jump is a gap between two outdoor stretches, not walking
        }
        return d
    }
}

/// A camera at one moment: where it was, which way it faced and how it projects.
/// `right`, `up` and `back` are the camera's own axes in the world (it looks along −back).
/// The image is `width` × `height` pixels with the focal lengths and centre in pixels.
public struct GroundCamera: Codable, Equatable, Sendable {
    public var position: Vec3
    public var right: Vec3
    public var up: Vec3
    public var back: Vec3
    public var fx: Double
    public var fy: Double
    public var cx: Double
    public var cy: Double
    public var width: Double
    public var height: Double

    public init(position: Vec3, right: Vec3, up: Vec3, back: Vec3, fx: Double, fy: Double, cx: Double, cy: Double,
                width: Double, height: Double) {
        self.position = position; self.right = right; self.up = up; self.back = back
        self.fx = fx; self.fy = fy; self.cx = cx; self.cy = cy; self.width = width; self.height = height
    }

    /// The pixel that shows the ground point (x, groundY, z). Nil when the point is behind the camera,
    /// outside the picture, or seen at too shallow an angle to be worth using.
    public func pixel(x: Double, z: Double, groundY: Double, maxRange: Double = 6) -> (u: Double, v: Double, range: Double)? {
        let dx = x - position.x, dy = groundY - position.y, dz = z - position.z
        let range = (dx * dx + dz * dz).squareRoot()
        guard range <= maxRange else { return nil }
        let xc = dx * right.x + dy * right.y + dz * right.z
        let yc = dx * up.x + dy * up.y + dz * up.z
        let zc = dx * back.x + dy * back.y + dz * back.z
        guard zc < -0.15 else { return nil }
        let depth = -zc
        // The ray must come down onto the ground at 8° or steeper, or one pixel covers metres.
        let full = (dx * dx + dy * dy + dz * dz).squareRoot()
        guard full > 1e-6, -dy / full > 0.14 else { return nil }
        let u = cx + fx * xc / depth
        let v = cy - fy * yc / depth
        guard u >= 0, v >= 0, u <= width - 1, v <= height - 1 else { return nil }
        return (u, v, range)
    }

    /// Where the ray through a pixel meets the ground. Nil when it points at or above the horizon.
    public func ground(u: Double, v: Double, groundY: Double, maxRange: Double = 12) -> (x: Double, z: Double)? {
        let dxc = (u - cx) / fx, dyc = -(v - cy) / fy
        let wx = right.x * dxc + up.x * dyc - back.x
        let wy = right.y * dxc + up.y * dyc - back.y
        let wz = right.z * dxc + up.z * dyc - back.z
        guard wy < -1e-6 else { return nil }
        let t = (groundY - position.y) / wy
        guard t > 0 else { return nil }
        let x = position.x + wx * t, z = position.z + wz * t
        let range = ((x - position.x) * (x - position.x) + (z - position.z) * (z - position.z)).squareRoot()
        return range <= maxRange ? (x, z) : nil
    }

    /// Compass-style direction the camera faces on the ground, in radians (atan2 of z over x).
    public var facing: Double { atan2(-back.z, -back.x) }
}

/// The overhead picture's grid: square cells laid over the plan.
public struct MosaicGrid: Codable, Equatable, Sendable {
    /// Plan position of the top-left corner.
    public var origin: Point2
    /// Metres per cell.
    public var scale: Double
    public var width: Int
    public var height: Int

    public init(origin: Point2, scale: Double, width: Int, height: Int) {
        self.origin = origin; self.scale = scale; self.width = width; self.height = height
    }

    /// A grid that covers everything within `reach` metres of the path, at `scale` metres a cell,
    /// made coarser if it would be more than `maxSide` cells across. Nil for an empty path.
    public static func fit(path: [Point2], reach: Double = 4, scale: Double = 0.025, maxSide: Int = 3000) -> MosaicGrid? {
        guard let lx = path.map(\.x).min(), let hx = path.map(\.x).max(),
              let ly = path.map(\.y).min(), let hy = path.map(\.y).max() else { return nil }
        let w = hx - lx + 2 * reach, h = hy - ly + 2 * reach
        var s = scale
        let longest = max(w, h)
        if longest / s > Double(maxSide) { s = longest / Double(maxSide) }
        return MosaicGrid(origin: Point2(lx - reach, ly - reach), scale: s,
                          width: max(1, Int((w / s).rounded(.up))), height: max(1, Int((h / s).rounded(.up))))
    }

    /// Plan position of the middle of a cell.
    public func point(col: Int, row: Int) -> Point2 {
        Point2(origin.x + (Double(col) + 0.5) * scale, origin.y + (Double(row) + 0.5) * scale)
    }

    /// The cell holding a plan position, or nil outside the grid.
    public func cell(_ p: Point2) -> (col: Int, row: Int)? {
        let c = Int(((p.x - origin.x) / scale).rounded(.down)), r = Int(((p.y - origin.y) / scale).rounded(.down))
        return c >= 0 && r >= 0 && c < width && r < height ? (c, r) : nil
    }

    /// The cells within `reach` metres of a plan position, clamped to the grid: column and row ranges.
    public func window(around p: Point2, reach: Double) -> (cols: ClosedRange<Int>, rows: ClosedRange<Int>)? {
        let c0 = Int(((p.x - reach - origin.x) / scale).rounded(.down)), c1 = Int(((p.x + reach - origin.x) / scale).rounded(.up))
        let r0 = Int(((p.y - reach - origin.y) / scale).rounded(.down)), r1 = Int(((p.y + reach - origin.y) / scale).rounded(.up))
        let a = max(0, c0), b = min(width - 1, c1), c = max(0, r0), d = min(height - 1, r1)
        return a <= b && c <= d ? (a...b, c...d) : nil
    }

    /// A position in the picture, in pixels, as a plan position.
    public func plan(px: Double, py: Double) -> Point2 { Point2(origin.x + px * scale, origin.y + py * scale) }

    /// A plan position as a position in the picture, in pixels.
    public func pixel(_ p: Point2) -> Point2 { Point2((p.x - origin.x) / scale, (p.y - origin.y) / scale) }
}

/// The small decisions made while recording outside.
public enum OutdoorRules {
    /// Whether the phone counts as outside. `ceiling` is true when something is overhead within a few
    /// metres, false when there is open sky, nil when the laser can't tell. `secondsWithoutWalls` is how
    /// long the room scanner has reported nothing new while the phone kept moving.
    public static func isOutside(ceiling: Bool?, secondsWithoutWalls: Double, wasOutside: Bool) -> Bool {
        if let ceiling {
            if ceiling { return false }
            // Open sky. Coming out needs a moment of it; staying out needs nothing more.
            return wasOutside || secondsWithoutWalls > 1.5
        }
        // The laser can't tell (bright sun, nothing in range): go by the room scanner going quiet.
        return wasOutside ? secondsWithoutWalls > 2 : secondsWithoutWalls > 6
    }

    /// Whether to keep a new still: after half a metre of travel or a 20° turn since the last one.
    public static func needsKey(last: GroundCamera?, now: GroundCamera) -> Bool {
        guard let last else { return true }
        let dx = now.position.x - last.position.x, dz = now.position.z - last.position.z
        if (dx * dx + dz * dz).squareRoot() >= 0.5 { return true }
        var turn = abs(now.facing - last.facing)
        if turn > .pi { turn = 2 * .pi - turn }
        return turn >= 20 * .pi / 180
    }

    /// Whether the phone has come back to where the scan began: within 1.5 m of the start, on the same
    /// level, after going at least 6 m away from it at some point.
    public static func backAtStart(start: Vec3, here: Vec3, farthest: Double) -> Bool {
        let dx = here.x - start.x, dz = here.z - start.z
        return farthest >= 6 && abs(here.y - start.y) < 1.0 && (dx * dx + dz * dz).squareRoot() <= 1.5
    }

    /// The ground's height from depths sampled in the lower part of the view: the level most samples
    /// agree on among those below the camera. Falls back to 1.4 m under the phone.
    public static func groundHeight(samples: [Double], cameraY: Double) -> Double {
        let below = samples.filter { $0 < cameraY - 0.6 && $0 > cameraY - 3 }.sorted()
        guard below.count >= 8 else { return cameraY - 1.4 }
        // The densest 10 cm band.
        var best = (count: 0, value: below[below.count / 2])
        var j = 0
        for i in below.indices {
            while below[i] - below[j] > 0.1 { j += 1 }
            if i - j + 1 > best.count { best = (i - j + 1, (below[i] + below[j]) / 2) }
        }
        return best.value
    }
}

/// Fits straight pieces to a scatter of points that lie along lines (cells of a fence seen from above).
public enum LineFit {
    /// Splits the points into runs that are each straight to within `slack` metres and returns each
    /// run's two ends. Runs shorter than `minLength` are dropped.
    public static func segments(_ points: [Point2], slack: Double = 0.3, minLength: Double = 1.0, depth: Int = 0) -> [(a: Point2, b: Point2)] {
        guard points.count >= 3 else { return [] }
        let n = Double(points.count)
        let mean = Point2(points.map(\.x).reduce(0, +) / n, points.map(\.y).reduce(0, +) / n)
        var sxx = 0.0, sxy = 0.0, syy = 0.0
        for p in points {
            let d = p - mean
            sxx += d.x * d.x; sxy += d.x * d.y; syy += d.y * d.y
        }
        // Direction of greatest spread, and the points in order along it.
        let theta = 0.5 * atan2(2 * sxy, sxx - syy)
        let axis = Point2(cos(theta), sin(theta))
        let ordered = points.sorted { ($0 - mean).dot(axis) < ($1 - mean).dot(axis) }
        let first = ordered[0], last = ordered[ordered.count - 1]
        // How far the run strays from the straight line between its two ends, and where.
        var worst = 0.0, at = 0
        for (i, p) in ordered.enumerated() {
            let d = Geometry.distance(from: p, toSegment: first, last)
            if d > worst { worst = d; at = i }
        }
        if worst <= slack || depth >= 4 || at == 0 || at == ordered.count - 1 {
            let lo = (first - mean).dot(axis), hi = (last - mean).dot(axis)
            return hi - lo >= minLength ? [(mean + axis * lo, mean + axis * hi)] : []
        }
        // Bent: cut at the corner and fit each side.
        return segments(Array(ordered[...at]), slack: slack, minLength: minLength, depth: depth + 1)
            + segments(Array(ordered[at...]), slack: slack, minLength: minLength, depth: depth + 1)
    }

    /// Groups grid cells that touch (including corner to corner). Cells are (column, row) pairs.
    public static func groups(_ cells: [(Int, Int)]) -> [[(Int, Int)]] {
        var left = Set(cells.map { Key(c: $0.0, r: $0.1) })
        var out: [[(Int, Int)]] = []
        while let seed = left.first {
            left.remove(seed)
            var group = [seed], queue = [seed]
            while let k = queue.popLast() {
                for dc in -1...1 {
                    for dr in -1...1 where dc != 0 || dr != 0 {
                        let n = Key(c: k.c + dc, r: k.r + dr)
                        if left.remove(n) != nil { group.append(n); queue.append(n) }
                    }
                }
            }
            out.append(group.map { ($0.c, $0.r) })
        }
        return out
    }

    struct Key: Hashable {
        var c: Int
        var r: Int
    }
}

/// Each floor's own start point. The first floor's is where the scan began; every other floor's is
/// where the phone was when that floor was confirmed. "Back where you started" and any closing of the
/// loop on a floor only ever compare against that floor's own start, never another floor's, so
/// finishing upstairs is fine and nobody is sent back down.
public struct FloorStarts: Sendable {
    public private(set) var starts: [Int: Vec3] = [:]
    private var farthest: [Int: Double] = [:]
    /// Further than this from the floor's start counts as "away" when Finish is tapped.
    public static let awayMetres = 3.0

    public init() {}

    /// Records `here` as the floor's start if it has none yet. Returns true when a start was recorded.
    @discardableResult
    public mutating func note(level: Int, here: Vec3) -> Bool {
        guard let start = starts[level] else {
            starts[level] = here
            farthest[level] = 0
            return true
        }
        farthest[level] = max(farthest[level] ?? 0, Self.flat(start, here))
        return false
    }

    /// The floor was confirmed again (a new part started on it): its start is taken afresh.
    public mutating func reset(level: Int) {
        starts[level] = nil
        farthest[level] = nil
    }

    /// Back within 1.5 m of this floor's start, after going at least 6 m from it.
    public func isBack(level: Int, here: Vec3) -> Bool {
        guard let start = starts[level] else { return false }
        return OutdoorRules.backAtStart(start: start, here: here, farthest: farthest[level] ?? 0)
    }

    /// More than `awayMetres` from this floor's start, measured across the floor.
    public func isAway(level: Int, here: Vec3) -> Bool {
        guard let start = starts[level] else { return false }
        return Self.flat(start, here) > Self.awayMetres
    }

    /// Puts back the pins saved before the app closed. Each counts as walked away from already.
    public mutating func restore(_ saved: [Int: Vec3]) {
        for (level, start) in saved {
            starts[level] = start
            farthest[level] = max(farthest[level] ?? 0, 10)
        }
    }

    /// Metres across the floor from this floor's start (its pin on the map), or nil before it has one.
    public func distance(level: Int, here: Vec3) -> Double? {
        starts[level].map { Self.flat($0, here) }
    }

    private static func flat(_ a: Vec3, _ b: Vec3) -> Double {
        let dx = b.x - a.x, dz = b.z - a.z
        return (dx * dx + dz * dz).squareRoot()
    }
}

/// When a floor's walk is done: the phone is back at the floor's pin after covering the floor.
///
/// Each floor has a pin where it started. Once the floor has been walked for a while and more than
/// one room was scanned on it, coming back within a metre of the pin closes the loop: the scan screen
/// says "Floor done" once. Heading up the stairs before that says "Walk back to the pin first",
/// once per floor, and never blocks anything. Only the floor the phone is on is ever asked about, so
/// nobody is sent back downstairs.
public struct FloorLoop: Equatable, Sendable {
    public enum Prompt: Equatable, Sendable {
        /// Back at the pin with the floor covered.
        case floorDone
        /// Going up the stairs before the floor's loop was closed.
        case walkBackFirst
    }

    /// A floor is covered after this long on it...
    public static let minSeconds = 60.0
    /// ...and this many rooms (the one being scanned counts).
    public static let minRooms = 2
    /// Within this of the pin is back at it.
    public static let pinReach = 1.0

    private var began: [Int: Double] = [:]
    private var saved: [Int: Int] = [:]
    public private(set) var closed: Set<Int> = []
    private var warned: Set<Int> = []

    public init() {}

    /// The floor's pin was dropped at this time.
    public mutating func start(level: Int, at time: Double) {
        if began[level] == nil { began[level] = time }
    }

    /// A room on this floor was saved (walked out of through a door).
    public mutating func roomSaved(level: Int) {
        saved[level, default: 0] += 1
    }

    /// Rooms scanned on this floor so far, the one in progress included.
    public func rooms(on level: Int) -> Int { (saved[level] ?? 0) + 1 }

    /// Walked long enough, through enough rooms, to be done.
    public func covered(level: Int, time: Double) -> Bool {
        guard let start = began[level] else { return false }
        return time - start >= Self.minSeconds && rooms(on: level) >= Self.minRooms
    }

    /// One reading. `distance` is metres across the floor from the pin; `climbingUp` true while the
    /// phone is going up the stairs from this floor. Returns a prompt to show once, if any.
    public mutating func update(level: Int, time: Double, distance: Double?, climbingUp: Bool) -> Prompt? {
        guard let distance, !closed.contains(level) else { return nil }
        let done = covered(level: level, time: time)
        if done, distance <= Self.pinReach, !climbingUp {
            closed.insert(level)
            return .floorDone
        }
        let walked = began[level].map { time - $0 >= 20 } ?? false
        if climbingUp, walked, distance > Self.pinReach * 2, !warned.contains(level) {
            warned.insert(level)
            return .walkBackFirst
        }
        return nil
    }

    /// Floors whose loop was closed before the app closed: not said again.
    public mutating func restore(closed levels: [Int], at time: Double) {
        for level in levels {
            closed.insert(level)
            if began[level] == nil { began[level] = time }
        }
    }

    /// The floor was undone (it wasn't a floor after all): it starts again from nothing.
    public mutating func forget(level: Int) {
        began[level] = nil
        saved[level] = nil
        closed.remove(level)
        warned.remove(level)
    }
}

/// Everything about floors a scan needs to carry on after the app closed: the tracker, each floor's
/// pin and floor height, and which floors were already finished at their pin.
public struct ScanFloorsSaved: Codable, Equatable, Sendable {
    public var tracker: FloorTracker.Saved
    public var pins: [Int: Vec3]
    /// Floor height of each level in the scan's axes, for the map.
    public var floorYs: [Int: Double]
    public var finished: [Int]

    public init(tracker: FloorTracker.Saved, pins: [Int: Vec3] = [:], floorYs: [Int: Double] = [:], finished: [Int] = []) {
        self.tracker = tracker
        self.pins = pins
        self.floorYs = floorYs
        self.finished = finished
    }
}
