import Foundation

/// Works out which floor the phone is on from its height, with no buttons to press.
///
/// Fed the height of the floor under the phone a couple of times a second. A change of under
/// 1.2 m (a sunken lounge, a few steps) stays on the same floor. Settling more than 1.2 m above or
/// below every known floor starts a new one; coming back to within 0.6 m of a known floor carries
/// on with that floor.
public struct FloorTracker: Sendable {
    public enum Event: Equatable, Sendable {
        /// The height is changing steadily: the phone is on a staircase.
        case stairs
        /// Settled on a floor not seen before.
        case newLevel(Int)
        /// Settled on a floor already known (also sent when a climb ends back where it began).
        case backOn(Int)
    }

    /// Floor height of each known level. Level 0 is where the scan started.
    public private(set) var heights: [Int: Double] = [:]
    public private(set) var current = 0
    public private(set) var onStairs = false
    /// Names the user typed over the automatic ones.
    public var customNames: [Int: String] = [:]

    private var samples: [(time: Double, height: Double)] = []
    /// Heights of floors that were merged into another, so they are not found again as new.
    private var merged: [(height: Double, level: Int)] = []

    /// A storey apart: more than this from every known floor is a new floor.
    public static let storey = 1.2
    /// Close enough to a known floor to be that floor again.
    public static let same = 0.6

    public init() {}

    public var levels: [Int] { heights.keys.sorted() }

    public func name(_ level: Int) -> String {
        if let typed = customNames[level], !typed.isEmpty { return typed }
        return FloorTracker.defaultName(level)
    }

    public static func defaultName(_ level: Int) -> String {
        switch level {
        case 0: return "Ground floor"
        case 1: return "First floor"
        case 2: return "Second floor"
        case 3: return "Third floor"
        case -1: return "Lower ground"
        default: return level > 0 ? "Level \(level)" : "Basement \(-level)"
        }
    }

    /// Takes one reading and says what changed, if anything.
    public mutating func feed(floorHeight h: Double, time t: Double) -> [Event] {
        samples.append((t, h))
        samples.removeAll { t - $0.time > 3 }
        guard let base = heights[current] else {
            heights[current] = h
            return []
        }
        var events: [Event] = []
        let recent = samples.filter { t - $0.time <= 1.5 }
        let spanned = (recent.last?.time ?? t) - (recent.first?.time ?? t)
        let lo = recent.map(\.height).min() ?? h, hi = recent.map(\.height).max() ?? h
        let settled = spanned >= 1.0 && hi - lo < 0.15
        let moving = hi - lo > 0.25

        if !onStairs, moving, abs(h - base) > FloorTracker.same {
            onStairs = true
            events.append(.stairs)
        }
        guard settled else { return events }

        // The known floor nearest this height.
        var nearest = current
        var gap = abs(h - base)
        for (level, height) in heights where abs(h - height) < gap {
            nearest = level
            gap = abs(h - height)
        }
        for item in merged where heights[item.level] != nil && abs(h - item.height) < gap {
            nearest = item.level
            gap = abs(h - item.height)
        }
        if gap <= FloorTracker.same {
            if nearest != current || onStairs {
                current = nearest
                onStairs = false
                events.append(.backOn(nearest))
            }
        } else if gap > FloorTracker.storey {
            let all = heights.values
            let level: Int
            if h > (all.max() ?? h) {
                level = (heights.keys.max() ?? 0) + 1
            } else if h < (all.min() ?? h) {
                level = (heights.keys.min() ?? 0) - 1
            } else {
                level = (heights.keys.max() ?? 0) + 1
            }
            heights[level] = h
            current = level
            onStairs = false
            events.append(.newLevel(level))
        } else if onStairs {
            // Between the two: a split of a few steps. Same floor as the nearest one.
            current = nearest
            onStairs = false
            events.append(.backOn(nearest))
        }
        return events
    }

    /// Treats one floor as part of another (the tracker guessed a floor that isn't one).
    public mutating func merge(_ level: Int, into other: Int) {
        guard level != other, let was = heights[level], heights[other] != nil else { return }
        merged.append((was, other))
        for i in merged.indices where merged[i].level == level { merged[i].level = other }
        heights[level] = nil
        customNames[level] = nil
        if current == level { current = other }
    }
}
