import Foundation

// Where the camera was during a scan, and the maths that keeps a bubble on the thing it was put on
// while the video plays. Everything here works in "plan 3D": x and z are the plan's x and y in
// metres as scanned (before any laser calibration), and y is height.

public struct Vec3: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }

    public func dot(_ o: Vec3) -> Double { x * o.x + y * o.y + z * o.z }
    public func cross(_ o: Vec3) -> Vec3 { Vec3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x) }
    public var length: Double { (x * x + y * y + z * z).squareRoot() }
    public var normalized: Vec3 {
        let l = length
        return l > 1e-12 ? Vec3(x / l, y / l, z / l) : self
    }
}

/// The camera at one moment: where it was, and which way its right, up and back pointed.
/// (The camera looks along the opposite of `back`.)
public struct CameraSample: Codable, Hashable, Sendable {
    public var time: Double
    public var position: Vec3
    public var right: Vec3
    public var up: Vec3
    public var back: Vec3

    public init(time: Double, position: Vec3, right: Vec3, up: Vec3, back: Vec3) {
        self.time = time
        self.position = position
        self.right = right
        self.up = up
        self.back = back
    }
}

/// The lens, in pixels of the picture as the sensor took it (wider than tall).
public struct CameraIntrinsics: Codable, Hashable, Sendable {
    public var fx: Double
    public var fy: Double
    public var cx: Double
    public var cy: Double
    public var width: Double
    public var height: Double

    public init(fx: Double, fy: Double, cx: Double, cy: Double, width: Double, height: Double) {
        self.fx = fx
        self.fy = fy
        self.cx = cx
        self.cy = cy
        self.width = width
        self.height = height
    }
}

/// A wall as a standing rectangle: from (ax, az) to (bx, bz) on the plan, between two heights.
public struct TrackWall: Codable, Hashable, Sendable {
    public var ax: Double
    public var az: Double
    public var bx: Double
    public var bz: Double
    public var bottom: Double
    public var top: Double

    public init(ax: Double, az: Double, bx: Double, bz: Double, bottom: Double, top: Double) {
        self.ax = ax
        self.az = az
        self.bx = bx
        self.bz = bz
        self.bottom = bottom
        self.top = top
    }
}

/// Everything a walk-through needs to hold its bubbles in place. Saved beside the report's video.
public struct WalkTrack: Codable, Hashable, Sendable {
    public var cameras: [CameraSample]
    public var intrinsics: CameraIntrinsics?
    public var walls: [TrackWall]
    /// Height of each level's floor.
    public var floors: [Double]

    public init(cameras: [CameraSample] = [], intrinsics: CameraIntrinsics? = nil, walls: [TrackWall] = [], floors: [Double] = []) {
        self.cameras = cameras
        self.intrinsics = intrinsics
        self.walls = walls
        self.floors = floors
    }

    /// True when bubbles can follow the picture.
    public var canTrack: Bool { intrinsics != nil && cameras.count >= 2 }
}

public enum PinGeometry {
    /// Further than this from the camera, a tap is taken to mean "about here" instead.
    public static let reach = 8.0
    /// Where a tap that hits nothing is put, along its line of sight.
    public static let fallbackDepth = 2.0
    /// How far from a recorded moment the camera's position is still trusted, in seconds.
    public static let maxGap = 1.0

    /// The camera at `time`, blended between the two recorded moments either side of it.
    /// Nil when nothing was recorded within a second.
    public static func camera(at time: Double, in samples: [CameraSample]) -> CameraSample? {
        guard let first = samples.first, let last = samples.last else { return nil }
        if time <= first.time { return first.time - time <= maxGap ? first : nil }
        if time >= last.time { return time - last.time <= maxGap ? last : nil }
        // First sample at or after `time`.
        var lo = 0, hi = samples.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if samples[mid].time < time { lo = mid + 1 } else { hi = mid }
        }
        let b = samples[lo]
        let a = samples[max(lo - 1, 0)]
        let span = b.time - a.time
        if span <= 1e-9 { return b }
        if span > 2 * maxGap {
            // A hole in the record: use the nearer side if it is close enough.
            let near = time - a.time < b.time - time ? a : b
            return abs(near.time - time) <= maxGap ? near : nil
        }
        let f = (time - a.time) / span
        func mix(_ p: Vec3, _ q: Vec3) -> Vec3 { p + (q - p) * f }
        // Blend the axes, then square them up again.
        var back = mix(a.back, b.back).normalized
        if back.length < 0.5 { back = a.back }
        var right = mix(a.right, b.right)
        right = (right - back * right.dot(back)).normalized
        if right.length < 0.5 { right = a.right }
        let up = back.cross(right).normalized
        return CameraSample(time: time, position: mix(a.position, b.position), right: right, up: up, back: back)
    }

    /// The line of sight through a point of the upright video. `screen` runs 0…1 across and down.
    public static func ray(through screen: Point2, camera: CameraSample, intrinsics k: CameraIntrinsics) -> (origin: Vec3, direction: Vec3) {
        // The video is the sensor's picture turned a quarter turn clockwise.
        let u = screen.y * k.width
        let v = (1 - screen.x) * k.height
        let x = (u - k.cx) / k.fx
        let y = -(v - k.cy) / k.fy
        let direction = (camera.right * x + camera.up * y - camera.back).normalized
        return (camera.position, direction)
    }

    /// Where a point in the home appears in the upright video, 0…1 across and down.
    /// Nil when it is behind the camera or outside the picture.
    public static func project(_ world: Vec3, camera: CameraSample, intrinsics k: CameraIntrinsics, margin: Double = 0) -> Point2? {
        let d = world - camera.position
        let depth = -d.dot(camera.back)
        guard depth > 0.05 else { return nil }
        let u = k.cx + k.fx * d.dot(camera.right) / depth
        let v = k.cy - k.fy * d.dot(camera.up) / depth
        let p = Point2(1 - v / k.height, u / k.width)
        guard p.x >= -margin, p.x <= 1 + margin, p.y >= -margin, p.y <= 1 + margin else { return nil }
        return p
    }

    /// How far along the ray it meets this wall, if it does.
    public static func distance(origin o: Vec3, direction d: Vec3, to wall: TrackWall) -> Double? {
        let ex = wall.bx - wall.ax, ez = wall.bz - wall.az
        // Solve o + t·d = a + s·e on the plan.
        let denom = d.x * ez - d.z * ex
        guard abs(denom) > 1e-9 else { return nil }
        let wx = wall.ax - o.x, wz = wall.az - o.z
        let t = (wx * ez - wz * ex) / denom
        let s = (wx * d.z - wz * d.x) / denom
        guard t > 0.05, s >= 0, s <= 1 else { return nil }
        let y = o.y + t * d.y
        guard y >= wall.bottom - 0.05, y <= wall.top + 0.05 else { return nil }
        return t
    }

    /// The floor the camera is standing on: the highest one below it.
    public static func floor(below y: Double, floors: [Double]) -> Double? {
        floors.filter { $0 < y - 0.3 }.max()
    }

    /// The point in the home a tap landed on: the nearest wall or the floor, or two metres out
    /// if there is nothing within reach.
    public static func hit(origin: Vec3, direction: Vec3, walls: [TrackWall], floors: [Double]) -> Vec3 {
        var best = Double.infinity
        for wall in walls {
            if let t = distance(origin: origin, direction: direction, to: wall), t < best { best = t }
        }
        // With no floor height on record, assume the phone is held at chest height.
        let ground = floor(below: origin.y, floors: floors) ?? (origin.y - 1.4)
        if direction.y < -1e-6 {
            let t = (ground - origin.y) / direction.y
            if t > 0.05, t < best { best = t }
        }
        let t = best <= reach ? best : fallbackDepth
        return origin + direction * t
    }

    /// The point in the home under a tap on the video at `time`. Nil when the camera wasn't recorded then.
    public static func place(tap screen: Point2, at time: Double, in track: WalkTrack) -> Vec3? {
        guard let k = track.intrinsics, let cam = camera(at: time, in: track.cameras) else { return nil }
        let r = ray(through: screen, camera: cam, intrinsics: k)
        return hit(origin: r.origin, direction: r.direction, walls: track.walls, floors: track.floors)
    }

    /// Where a point in the home shows in the video at `time`, if it is in the picture.
    public static func locate(_ world: Vec3, at time: Double, in track: WalkTrack) -> Point2? {
        guard let k = track.intrinsics, let cam = camera(at: time, in: track.cameras) else { return nil }
        return project(world, camera: cam, intrinsics: k)
    }
}

// MARK: - Time in each room

public struct RoomVisit: Codable, Hashable, Sendable {
    public var start: Double
    public var end: Double
    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }
    public var length: Double { end - start }
}

extension RoomLocator {
    /// The stretches of video during which the camera was in the room, longest first.
    /// `inRoom[i]` says whether the camera was in the room at `times[i]`. Visits separated by
    /// less than `mergeGap` seconds count as one.
    public static func visits(times: [Double], inRoom: [Bool], mergeGap: Double = 1.5, sampleLength: Double = 0.5) -> [RoomVisit] {
        var runs: [RoomVisit] = []
        for (i, t) in times.enumerated() where i < inRoom.count && inRoom[i] {
            // A sample stands for the time until the next one.
            let next = i + 1 < times.count ? min(times[i + 1], t + 2 * sampleLength) : t + sampleLength
            if let last = runs.last, t - last.end < mergeGap {
                runs[runs.count - 1].end = max(last.end, next)
            } else {
                runs.append(RoomVisit(start: t, end: next))
            }
        }
        return runs.sorted { $0.length > $1.length }
    }

    /// When the camera was in this room of the plan, longest visit first. `scale` is the plan's
    /// calibration scale: poses are stored as scanned.
    public static func visits(to roomID: UUID, poses: [Pose], floors: [Floor], scale: Double = 1, mergeGap: Double = 1.5,
                              floorHeights: [Double]? = nil) -> [RoomVisit] {
        let sorted = poses.sorted { $0.time < $1.time }
        // Footage shot while climbing belongs to the stairs, whatever room is drawn under it.
        var stairsPoly: [Point2]?
        for floor in floors {
            if let room = floor.rooms.first(where: { $0.id == roomID }), room.kind == .stairs { stairsPoly = floor.polygon(of: room) }
        }
        let heights = sorted.contains { $0.height != nil }
        // Footage for a room comes only from the level the room is on: the first floor never plays the ground floor.
        var roomLevel: Int?
        var searchFloors = floors
        if let floorHeights, floorHeights.count == floors.count, floors.count > 1,
           let index = floors.firstIndex(where: { $0.rooms.contains { $0.id == roomID } }) {
            roomLevel = index
            searchFloors = [floors[index]]
        }
        let inside = sorted.map { pose -> Bool in
            if let roomLevel, let floorHeights, let h = pose.height,
               let seen = RoomLocator.level(ofHeight: h, floorHeights: floorHeights), seen != roomLevel { return false }
            if heights, onStairs(at: pose.time, in: sorted) {
                guard let stairsPoly else { return false }
                return Geometry.contains(stairsPoly, pose.point * scale)
                    || Geometry.distance(from: pose.point * scale, toPolygon: stairsPoly) <= 3
            }
            guard let hit = planRoom(at: pose.point * scale, floors: searchFloors) else { return false }
            return hit.room.id == roomID
        }
        return visits(times: sorted.map(\.time), inRoom: inside, mergeGap: mergeGap)
    }
}
