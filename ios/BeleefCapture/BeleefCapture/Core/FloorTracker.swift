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

    /// Settles on a height at once, without waiting for it to hold still. Used when the camera has
    /// lost its place and the barometer says where the phone is now: the floor is decided there and
    /// then, so what is scanned next is tagged with the right floor. Returns what changed, if anything.
    @discardableResult
    public mutating func jump(toHeight h: Double) -> Event? {
        samples.removeAll()
        guard heights[current] != nil else {
            heights[current] = h
            return nil
        }
        var nearest = current
        var gap = Double.infinity
        for (level, height) in heights where abs(h - height) < gap {
            nearest = level
            gap = abs(h - height)
        }
        for item in merged where heights[item.level] != nil && abs(h - item.height) < gap {
            nearest = item.level
            gap = abs(h - item.height)
        }
        let was = current
        let wasOnStairs = onStairs
        onStairs = false
        if gap > FloorTracker.storey {
            let all = heights.values
            let level: Int
            if h < (all.min() ?? h) {
                level = (heights.keys.min() ?? 0) - 1
            } else {
                level = (heights.keys.max() ?? 0) + 1
            }
            heights[level] = h
            current = level
            return .newLevel(level)
        }
        // Within a storey of a floor already known: that floor (a landing, a sunken room, or the same floor).
        current = nearest
        return (nearest != was || wasOnStairs) ? .backOn(nearest) : nil
    }

    /// Starts a floor the phone has been carried to with nothing to measure the climb by: one up
    /// from the highest known floor (or one down from the lowest).
    @discardableResult
    public mutating func startFloor(above: Bool = true) -> Int {
        samples.removeAll()
        onStairs = false
        let top = heights.keys.max() ?? 0, bottom = heights.keys.min() ?? 0
        let level = above ? top + 1 : bottom - 1
        let base = above ? (heights[top] ?? 0) + 3.0 : (heights[bottom] ?? 0) - 3.0
        heights[level] = base
        current = level
        return level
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

/// Keeps the phone's floor height meaningful when the camera loses its place.
///
/// The camera's own height is exact while it is tracking, and worthless across a loss: after one,
/// its heights can start again from nothing, or simply miss a climb. The barometer is rough (a few
/// tenths of a metre) but never loses its place, so the change it saw during the loss is used to
/// carry the height across, and the camera's heights are re-anchored to it.
public struct HeightFusion: Sendable {
    public enum Verdict: Equatable, Sendable {
        case steady
        /// Tracking came back and the heights agree with the barometer (or there is none to ask).
        case reanchored
        /// Tracking came back, but the camera's height is this far from where the barometer puts it:
        /// what the camera thinks it knows about where it is can't be trusted.
        case disagree(Double)
    }

    /// The fused floor height: the camera's, carried across losses by the barometer.
    public private(set) var height: Double?
    private var offset = 0.0
    private var lastBaro: Double?
    private var lostSince: Double?
    /// A height to take on at the next re-anchor, when something else knows better (a floor the user said they went to).
    public var assumed: Double?

    public init() {}

    /// The height the barometer puts the phone at right now, going by its change since tracking was last good.
    public func expected(baro: Double?) -> Double? {
        guard let height else { return nil }
        if let assumed { return assumed }
        if let baro, let lastBaro { return height + (baro - lastBaro) }
        return height
    }

    /// One reading. `ar` is the camera's floor height in its current axes; `tracking` whether the
    /// camera knows where it is; `baro` the barometer's relative altitude if there is one; `newAxes`
    /// true on the first reading after the camera's axes were started afresh.
    public mutating func feed(ar: Double, tracking: Bool, baro: Double?, time: Double, newAxes: Bool = false) -> Verdict {
        guard tracking else {
            if lostSince == nil { lostSince = time }
            return .steady
        }
        guard let last = height else {
            height = ar
            offset = 0
            lastBaro = baro
            lostSince = nil
            return .steady
        }
        let wasLost = lostSince.map { time - $0 > 1.0 } ?? false
        lostSince = nil
        guard wasLost || newAxes || assumed != nil else {
            height = ar + offset
            lastBaro = baro
            return .steady
        }
        var target = last
        var known = false
        if let assumed {
            target = assumed
            known = true
        } else if let baro, let lastBaro {
            target = last + (baro - lastBaro)
            known = true
        }
        let cameraSays = ar + offset
        // Without a barometer and in the same axes, the camera is all there is: believe it.
        if !known, !newAxes { target = cameraSays }
        let off = newAxes ? 0 : abs(cameraSays - target)
        offset = target - ar
        height = target
        lastBaro = baro
        assumed = nil
        return off > 1.0 ? .disagree(off) : .reanchored
    }
}

/// Whether the phone is outdoors. Indoors is the default: a black or very high ceiling gives the
/// laser nothing back, which alone looks just like open sky.
public enum OutsideRule {
    /// - openSkySeconds: how long the mesh has shown floor with nothing overhead.
    /// - quietSeconds: how long the room scanner has found no new wall.
    /// - brightness: the camera's light estimate (about 1000 in a well-lit room; daylight is well above).
    /// - blocked: a tracking problem in the last few seconds, on the stairs, or the user said "I'm inside".
    public static func isOutside(openSkySeconds: Double, quietSeconds: Double, brightness: Double?,
                                 blocked: Bool, wasOutside: Bool) -> Bool {
        if blocked { return false }
        guard let brightness else { return false }
        if wasOutside {
            // Staying out: the sky is still open, or it only just closed over.
            return openSkySeconds > 0 && brightness >= 900
        }
        return openSkySeconds >= 3 && quietSeconds >= 3 && brightness >= 1300
    }
}
