import Foundation

// The scan video says which level the camera was on (the phone's height against each level's
// floor) and where the real stairs are (the phone climbing). The plan uses both: a clip for a
// room comes only from that room's level, and stairs go where the video shows them.

/// One climb of the stairs seen in the video, on the plan.
public struct VideoClimb: Equatable, Sendable {
    public var lower: Int
    public var upper: Int
    /// The camera's path while climbing, on the plan.
    public var path: [Point2]
    public var start: Point2 { path.first ?? .zero }
    public var end: Point2 { path.last ?? .zero }
}

extension RoomLocator {
    /// The room the phone was standing in: its level from the phone's height (when every level's
    /// floor height is known), then the room whose outline holds the spot on the plan. Nil in a
    /// doorway, on the stairs or outside every room, so the room before carries on.
    public static func roomStoodIn(at spot: Point2, height: Double?, floors: [Floor], floorHeights: [Double]) -> (floor: Floor, room: Room)? {
        let ordered = floors.sorted { $0.level < $1.level }
        var search = ordered
        if let height, floorHeights.count >= 2, floorHeights.count == ordered.count,
           let k = level(ofHeight: height, floorHeights: floorHeights.sorted()), ordered.indices.contains(k) {
            search = [ordered[k]]
        }
        for floor in search {
            if let room = floor.room(containing: spot) { return (floor, room) }
        }
        return nil
    }

    /// Which level a phone at `height` was on: the highest floor at least 40 cm below it.
    public static func level(ofHeight height: Double, floorHeights: [Double]) -> Int? {
        guard !floorHeights.isEmpty else { return nil }
        var best: Int?
        for (k, y) in floorHeights.enumerated() where y <= height - 0.4 {
            if best == nil || y > floorHeights[best!] { best = k }
        }
        if let best { return best }
        return floorHeights.indices.min { floorHeights[$0] < floorHeights[$1] }
    }

    /// When the camera first stood on `level`, or nil when no pose says so.
    public static func firstTime(onLevel level: Int, poses: [Pose], floorHeights: [Double]) -> Double? {
        guard floorHeights.count > 1 else { return nil }
        for pose in poses.sorted(by: { $0.time < $1.time }) {
            guard let h = pose.height, let l = Self.level(ofHeight: h, floorHeights: floorHeights) else { continue }
            if l == level { return pose.time }
        }
        return nil
    }

    /// Every climb of the stairs in the video: where the camera went while it rose or fell between levels.
    public static func climbs(poses: [Pose], floorHeights: [Double], scale: Double = 1) -> [VideoClimb] {
        guard floorHeights.count > 1 else { return [] }
        var sorted = poses.filter { $0.height != nil }.sorted { $0.time < $1.time }
        guard sorted.count >= 6 else { return [] }
        if sorted.count > 1200 {
            let step = Int((Double(sorted.count) / 1200).rounded(.up))
            sorted = sorted.enumerated().filter { $0.offset % step == 0 }.map(\.element)
        }
        let samples = sorted.map { (time: $0.time, height: $0.height ?? 0) }
        let flags = sorted.map { StairsDetector.onStairs(samples, at: $0.time) }
        var out: [VideoClimb] = []
        var i = 0
        while i < sorted.count {
            guard flags[i] else { i += 1; continue }
            var j = i
            while j + 1 < sorted.count, flags[j + 1] || (sorted[j + 1].time - sorted[j].time) <= 1.0 && j + 2 < sorted.count && flags[j + 2] { j += 1 }
            let from = max(i - 1, 0), to = min(j + 1, sorted.count - 1)
            let h0 = sorted[from].height ?? 0, h1 = sorted[to].height ?? 0
            if sorted[to].time - sorted[from].time >= 1.5, abs(h1 - h0) >= 1.2,
               let a = level(ofHeight: h0, floorHeights: floorHeights), let b = level(ofHeight: h1, floorHeights: floorHeights), a != b {
                let path = sorted[from...to].map { $0.point * scale }
                out.append(VideoClimb(lower: min(a, b), upper: max(a, b), path: path))
            }
            i = j + 1
        }
        return out
    }
}

extension Project {
    /// Puts stairs where the video shows the camera climbing: drawn going up on the lower level and coming
    /// down on the upper. A flight drawn somewhere the camera never climbed is taken away (not one inside a
    /// room already called Stairs), and none is invented in a bedroom, bathroom, kitchen or storage room.
    /// Returns short lines saying what changed.
    @discardableResult
    public mutating func placeStairsFromVideo(poses: [RoomLocator.Pose], floorHeights: [Double]) -> [String] {
        guard floors.count == floorHeights.count, floors.count > 1 else { return [] }
        let climbs = RoomLocator.climbs(poses: poses, floorHeights: floorHeights, scale: calibrationScale)
        guard !climbs.isEmpty else { return [] }
        var lines: [String] = []
        // Where each level has real stairs, by the video.
        struct Spot { var centre: Point2; var direction: Point2; var length: Double; var level: Int; var down: Bool }
        var spots: [Spot] = []
        for climb in climbs {
            let legs = StairShape.classify(climb.path)
            let centre: Point2, direction: Point2, length: Double
            if let leg = legs.legs.first {
                centre = leg.center; direction = leg.direction; length = leg.length
            } else {
                let run = climb.end - climb.start
                guard run.length >= 0.8 else { continue }
                centre = (climb.start + climb.end) / 2; direction = run.normalized; length = run.length
            }
            let depth = min(max(length, 2.2), 5.0)
            spots.append(Spot(centre: centre, direction: direction, length: depth, level: climb.lower, down: false))
            spots.append(Spot(centre: centre, direction: direction, length: depth, level: climb.upper, down: true))
        }
        let blocked: Set<RoomKind> = [.bedroom, .wir, .ensuite, .bathroom, .wc, .laundry, .storage, .kitchen]
        for fi in floors.indices {
            let here = spots.filter { $0.level == fi }
            guard !here.isEmpty else { continue }
            // Flights nowhere near a climb.
            let far = floors[fi].icons.filter { icon in
                guard icon.symbol.hasPrefix("stairs"), icon.symbol != "stairs.spiral" else { return false }
                if floors[fi].room(containing: icon.position)?.kind == .stairs { return false }
                return !here.contains { $0.centre.distance(to: icon.position) <= 2.5 }
            }
            if !far.isEmpty {
                let ids = Set(far.map(\.id))
                floors[fi].icons.removeAll { ids.contains($0.id) }
                lines.append("Removed \(far.count == 1 ? "stairs" : "\(far.count) flights") the video shows were not there (\(floors[fi].name))")
            }
            for spot in here {
                let near = floors[fi].icons.contains { $0.symbol.hasPrefix("stairs") && $0.position.distance(to: spot.centre) <= 2.0 }
                if near { continue }
                if let kind = floors[fi].room(containing: spot.centre)?.kind, blocked.contains(kind) { continue }
                var flight = PlacedIcon(symbol: spot.down ? "stairs.down" : "stairs", position: spot.centre, width: 1.0, depth: spot.length)
                flight.rotation = atan2(spot.direction.x, -spot.direction.y)
                floors[fi].icons.append(flight)
                lines.append("Put stairs where the video shows them (\(floors[fi].name))")
            }
            _ = floors[fi].straightenFixtures()
        }
        return lines
    }
}
