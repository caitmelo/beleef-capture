import Foundation

/// When in the scan video a thing on the plan was filmed, so tapping it can play that moment.
///
/// The scan's notes say when RoomPlan first and last saw each thing (`beleef.seenAt`: identifier to
/// [first, last] seconds of the video). A thing on the plan is matched to RoomPlan's item by where it
/// is. Scans made before those notes existed use the camera's recorded path instead: the moment the
/// camera was nearest to the thing while facing it.
public struct ElementWatch: Sendable {
    public enum Kind: String, Sendable { case wall, door, window, opening, object }

    /// One of RoomPlan's items, placed on the plan (before any calibration scale).
    public struct Item: Equatable, Sendable {
        public var id: UUID
        public var kind: Kind
        public var point: Point2
        /// Which level it is on, when the scan's levels line up with the plan's.
        public var level: Int?

        public init(id: UUID, kind: Kind, point: Point2, level: Int? = nil) {
            self.id = id
            self.kind = kind
            self.point = point
            self.level = level
        }
    }

    /// What was tapped, on the plan.
    public enum Target: Sendable {
        /// A wall, from one end to the other.
        case wall(Point2, Point2)
        /// A door, window, opening, fixture or piece of furniture.
        case point(Point2, Kind)
        /// A room: its outline and id (for the camera's visits).
        case room(UUID, [Point2])
    }

    public var items: [Item]
    /// Identifier to [first, last] seconds of the video.
    public var seenAt: [UUID: [Double]]
    /// Where the camera was, on the plan.
    public var poses: [RoomLocator.Pose]
    /// Height of each level's floor, in the poses' axes.
    public var floorHeights: [Double]?

    public init(items: [Item] = [], seenAt: [UUID: [Double]] = [:], poses: [RoomLocator.Pose] = [], floorHeights: [Double]? = nil) {
        self.items = items
        self.seenAt = seenAt
        self.poses = poses.sorted { $0.time < $1.time }
        self.floorHeights = floorHeights
    }

    /// The video starts this long before the moment, so there is something to see coming up to it.
    public static let lead = 2.0

    public static func start(at moment: Double) -> Double { max(0, moment - lead) }

    // MARK: Reading the scan

    /// `beleef.seenAt` from the scan's notes. Entries that aren't an identifier and one or two times are skipped.
    public static func seenAt(fromNotes meta: [String: Any]) -> [UUID: [Double]] {
        guard let raw = meta["seenAt"] as? [String: Any] else { return [:] }
        var out: [UUID: [Double]] = [:]
        for (key, value) in raw {
            guard let id = UUID(uuidString: key) else { continue }
            let times = (value as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }.filter(\.isFinite)
            guard let first = times.first else { continue }
            out[id] = [first, times.count > 1 ? max(first, times[1]) : first]
        }
        return out
    }

    /// `seenAt` from a whole scan file (`{"structure": …, "beleef": …}`).
    public static func seenAt(scanFile data: Data) -> [UUID: [Double]] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let meta = root["beleef"] as? [String: Any] else { return [:] }
        return seenAt(fromNotes: meta)
    }

    /// RoomPlan's items with identifiers, placed on the plan with the plan's turn and shift.
    public static func items(in scan: ScanData, transform: PlanTransform, levels: Int? = nil) -> [Item] {
        let stories = scan.stories
        let byLevel = levels != nil && levels == stories.count && stories.count > 1
        func level(_ story: Int) -> Int? { byLevel ? stories.firstIndex(of: story) : nil }
        var out: [Item] = []
        for s in scan.surfaces {
            guard let id = s.identifier else { continue }
            let kind: Kind
            switch s.kind {
            case .wall: kind = .wall
            case .door: kind = .door
            case .window: kind = .window
            case .opening: kind = .opening
            }
            out.append(Item(id: id, kind: kind, point: transform.apply(s.center), level: level(s.story)))
        }
        for o in scan.objects {
            guard let id = o.identifier else { continue }
            out.append(Item(id: id, kind: .object, point: transform.apply(o.center), level: level(o.story)))
        }
        return out
    }

    // MARK: Looking up a moment

    /// The moment to play for a thing on the plan: when RoomPlan first saw it, or failing that when the
    /// camera was nearest to it and facing it. Nil when neither is known. `scale` is the plan's
    /// calibration scale; `floors` and `level` keep the search on the thing's own level.
    public func moment(for target: Target, level: Int? = nil, scale: Double = 1, floors: [Floor] = []) -> Double? {
        if let seen = seenMoment(for: target, level: level, scale: scale) { return seen }
        return cameraMoment(for: target, level: level, scale: scale, floors: floors)
    }

    /// When RoomPlan first saw the thing, from the scan's notes.
    public func seenMoment(for target: Target, level: Int? = nil, scale: Double = 1) -> Double? {
        guard !seenAt.isEmpty else { return nil }
        let seen = items.filter { seenAt[$0.id] != nil && (level == nil || $0.level == nil || $0.level == level) }
        guard !seen.isEmpty else { return nil }
        switch target {
        case .room(_, let poly):
            guard poly.count >= 3 else { return nil }
            // The first thing seen inside the room.
            let inside = seen.filter { Geometry.contains(poly, $0.point * scale) }
            return inside.compactMap { seenAt[$0.id]?.first }.min()
        case .wall(let a, let b):
            let best = nearest(seen, kinds: [.wall], within: 0.6) { Geometry.distance(from: $0.point * scale, toSegment: a, b) }
            return best.flatMap { seenAt[$0.id]?.first }
        case .point(let p, let kind):
            let kinds: Set<Kind> = kind == .object ? [.object] : [.door, .window, .opening]
            let reach = kind == .object ? 1.0 : 0.8
            let best = nearest(seen, kinds: kinds, within: reach) { item in
                // The same kind wins over a door called a window.
                (item.point * scale).distance(to: p) + (item.kind == kind ? 0 : 0.25)
            }
            return best.flatMap { seenAt[$0.id]?.first }
        }
    }

    private func nearest(_ items: [Item], kinds: Set<Kind>, within reach: Double, distance: (Item) -> Double) -> Item? {
        var best: (Item, Double)?
        for item in items where kinds.contains(item.kind) {
            let d = distance(item)
            if d <= reach, best == nil || d < best!.1 { best = (item, d) }
        }
        return best?.0
    }

    /// When the camera was nearest to the thing while facing it (within 60° and 6 m). Rooms use the
    /// start of the camera's longest visit.
    public func cameraMoment(for target: Target, level: Int? = nil, scale: Double = 1, floors: [Floor] = []) -> Double? {
        guard !poses.isEmpty else { return nil }
        let spot: Point2
        switch target {
        case .room(let id, let poly):
            if !floors.isEmpty, let visit = RoomLocator.visits(to: id, poses: poses, floors: floors, scale: scale,
                                                                floorHeights: floorHeights).first {
                return visit.start
            }
            guard poly.count >= 3 else { return nil }
            spot = Geometry.centroid(poly)
        case .wall(let a, let b): spot = (a + b) / 2
        case .point(let p, _): spot = p
        }
        var best: (time: Double, cost: Double)?
        for pose in poses {
            if let level, let floorHeights, let h = pose.height,
               let on = RoomLocator.level(ofHeight: h, floorHeights: floorHeights), on != level { continue }
            let at = pose.point * scale
            let to = spot - at
            let d = to.length
            guard d <= 6 else { continue }
            let angle = d < 0.05 ? 0 : acos(min(1, max(-1, Self.forward(pose.heading).dot(to / d))))
            guard angle <= .pi / 3 else { continue }
            // A metre nearer is worth about 35° more square on.
            let cost = d + 1.6 * angle
            if best == nil || cost < best!.cost { best = (pose.time, cost) }
        }
        return best?.time
    }

    /// Which way a pose's heading points on the plan (clockwise from up the page, y down the page).
    public static func forward(_ heading: Double) -> Point2 { Point2(sin(heading), -cos(heading)) }
}
