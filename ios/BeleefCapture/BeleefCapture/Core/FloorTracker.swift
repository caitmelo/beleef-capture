import Foundation

/// Works out which floor the phone is on from its height, with no buttons to press.
///
/// Fed the height of the floor under the phone a couple of times a second. A change of under
/// 1.2 m (a sunken lounge, a few steps) stays on the same floor. A climb or descent of at least
/// `climb` (2.2 m) seen on the stairs, held at the new height, starts a new floor by itself; coming
/// back to within 0.6 m of a known floor carries on with that floor. The scan screen says so in a
/// banner with a one-tap Undo, and never asks first.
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

    // MARK: Ask first

    /// What the tracker thinks has happened, waiting for the user's yes. Nothing changes until then.
    public enum Suggestion: Equatable, Sendable {
        /// A floor not scanned yet, at this height.
        case newLevel(Int, Double)
        /// A floor already scanned.
        case backOn(Int)
    }

    /// When true (the scan screen), a new floor or a change of floor is only suggested: `pending` is
    /// set and nothing moves until `accept` is called. When false, the tracker decides by itself.
    public var askFirst = false
    /// The change waiting for a yes or no.
    public private(set) var pending: Suggestion?
    /// The height at which the user said "No": nothing is suggested again until the phone has been
    /// carried another storey from there.
    private var declinedAt: Double?

    private mutating func suggest(_ s: Suggestion, at height: Double) {
        if let d = declinedAt {
            if abs(height - d) < FloorTracker.climb { return }
            declinedAt = nil
        }
        if pending == nil { pending = s }
    }

    /// The user said yes: the suggested floor becomes the current one. Returns the event to act on.
    public mutating func accept(time t: Double) -> Event? {
        guard let s = pending else { return nil }
        pending = nil
        declinedAt = nil
        onStairs = false
        episodeBase = nil
        awaySince = nil
        otherSince = nil
        otherLevel = nil
        steadySince = nil
        nearSince = t
        switch s {
        case .newLevel(let level, let h):
            heights[level] = h
            current = level
            return .newLevel(level)
        case .backOn(let level):
            guard heights[level] != nil else { return nil }
            current = level
            return .backOn(level)
        }
    }

    /// The user said no: stay on this floor, and don't ask again until the phone moves another storey.
    public mutating func decline() {
        guard let s = pending else { return }
        switch s {
        case .newLevel(_, let h): declinedAt = h
        case .backOn(let level): declinedAt = heights[level]
        }
        pending = nil
        onStairs = false
        episodeBase = nil
        awaySince = nil
        otherSince = nil
        otherLevel = nil
    }

    /// "Next floor" / "Previous floor" from the pill: the floor above or below, a known one if there is one.
    public mutating func step(up: Bool) -> Event {
        pending = nil
        let ordered = levels
        if let i = ordered.firstIndex(of: current) {
            let j = up ? i + 1 : i - 1
            if ordered.indices.contains(j) {
                current = ordered[j]
                onStairs = false
                episodeBase = nil
                samples.removeAll()
                return .backOn(current)
            }
        }
        return .newLevel(startFloor(above: up))
    }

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

    /// A new floor needs a real climb or descent of at least this much, from the floor it started on.
    /// Real storeys are 2.6 m or more floor to floor; a mezzanine or split level of 2 m is not a floor.
    public static let climb = 2.2
    /// ...and then this many seconds of standing or walking level at the new height.
    public static let hold = 5.0
    /// After the camera loses its place, a height this close to a known floor is that floor.
    public static let snap = 1.4

    /// Height of the floor the current stairs started from.
    private var episodeBase: Double?
    /// When the readings last became steady.
    private var steadySince: Double?
    /// When the height was last close to the floor it is on.
    private var nearSince: Double?
    /// When the height first stayed a storey away from every known floor, this time round.
    private var awaySince: Double?
    /// A storey away for this long, having been on the floor within `recent` seconds, is a new floor
    /// even if the phone never held still: someone scanning upstairs keeps moving it.
    public static let awayHold = 8.0
    /// Back at a floor already known for this long counts as being on it, still or not.
    public static let returnHold = 4.0
    private var otherSince: Double?
    private var otherLevel: Int?
    public static let recent = 90.0

    /// Takes one reading and says what changed, if anything.
    ///
    /// A new floor is only ever started after a stairs episode: the height changes steadily (or jumps
    /// when the barometer carries it across a lost camera) by at least `climb` from the floor the
    /// episode began on, then holds level for `hold` seconds. Drift, the phone being raised and
    /// lowered, or a pause on a landing never make a floor.
    public mutating func feed(floorHeight h: Double, time t: Double) -> [Event] {
        let previous = samples.last
        samples.append((t, h))
        samples.removeAll { t - $0.time > 6 }
        guard let base = heights[current] else {
            heights[current] = h
            nearSince = t
            return []
        }
        var events: [Event] = []
        let recent = samples.filter { t - $0.time <= 1.5 }
        let spanned = (recent.last?.time ?? t) - (recent.first?.time ?? t)
        let lo = recent.map(\.height).min() ?? h, hi = recent.map(\.height).max() ?? h
        let settled = spanned >= 1.0 && hi - lo < 0.15
        let moving = hi - lo > 0.25
        // A sudden jump between two readings: the height was carried across a lost camera.
        let jumped = previous.map { abs(h - $0.height) > 1.0 } ?? false

        if !onStairs, (moving && abs(h - base) > FloorTracker.same) || jumped {
            onStairs = true
            episodeBase = base
            events.append(.stairs)
        }
        if abs(h - base) <= FloorTracker.same { nearSince = t }

        // A storey away from every known floor, and staying there, after being on this floor not long
        // ago: a new floor, whether or not the phone ever held still. Slow drift can't do this: it takes
        // minutes, not seconds, to wander a whole storey.
        let window = samples.filter { t - $0.time <= 3 }.map(\.height).sorted()
        let typical = window.isEmpty ? h : window[window.count / 2]
        // Back where the floor is: whatever was being asked no longer applies.
        if pending != nil, let own = heights[current], abs(typical - own) <= FloorTracker.same { pending = nil }
        let farFromAll = heights.values.allSatisfy { abs(typical - $0) >= FloorTracker.climb }
            && merged.allSatisfy { abs(typical - $0.height) >= FloorTracker.climb }
        if farFromAll, let near = nearSince, t - near <= FloorTracker.recent + FloorTracker.awayHold {
            if awaySince == nil { awaySince = t }
            if let since = awaySince, t - since >= FloorTracker.awayHold {
                let level = typical < (heights.values.min() ?? typical)
                    ? (heights.keys.min() ?? 0) - 1 : (heights.keys.max() ?? 0) + 1
                if askFirst {
                    suggest(.newLevel(level, typical), at: typical)
                    onStairs = false
                    episodeBase = nil
                    awaySince = nil
                    return events
                }
                heights[level] = typical
                current = level
                onStairs = false
                episodeBase = nil
                awaySince = nil
                nearSince = t
                events.append(.newLevel(level))
                return events
            }
        } else {
            awaySince = nil
        }
        // Walking around a floor already known (back downstairs): that floor, without holding still.
        let other = heights.filter { $0.key != current && abs(typical - $0.value) <= FloorTracker.same }
            .min { abs(typical - $0.value) < abs(typical - $1.value) }?.key
        if let other {
            if otherLevel != other { otherLevel = other; otherSince = t }
            if let since = otherSince, t - since >= FloorTracker.returnHold {
                if askFirst {
                    suggest(.backOn(other), at: heights[other] ?? typical)
                    otherSince = nil
                    otherLevel = nil
                    onStairs = false
                    episodeBase = nil
                    return events
                }
                current = other
                onStairs = false
                episodeBase = nil
                nearSince = t
                otherSince = nil
                otherLevel = nil
                events.append(.backOn(other))
                return events
            }
        } else {
            otherSince = nil
            otherLevel = nil
        }
        guard settled else {
            steadySince = nil
            return events
        }
        if steadySince == nil { steadySince = t }
        let steadyFor = t - (steadySince ?? t)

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
            if askFirst, nearest != current {
                suggest(.backOn(nearest), at: heights[nearest] ?? h)
                onStairs = false
                episodeBase = nil
            } else if nearest != current || onStairs {
                current = nearest
                nearSince = t
                onStairs = false
                episodeBase = nil
                events.append(.backOn(nearest))
            } else if let known = heights[current] {
                // Standing on this floor: follow slow drift so it never builds up into a "floor".
                heights[current] = known + (h - known) * 0.1
            }
        } else if onStairs {
            guard steadyFor >= FloorTracker.hold else { return events }
            let net = abs(h - (episodeBase ?? base))
            if net >= FloorTracker.climb && gap > FloorTracker.storey {
                let all = heights.values
                let level: Int
                if h < (all.min() ?? h) {
                    level = (heights.keys.min() ?? 0) - 1
                } else {
                    level = (heights.keys.max() ?? 0) + 1
                }
                if askFirst {
                    suggest(.newLevel(level, h), at: h)
                } else {
                    heights[level] = h
                    current = level
                    nearSince = t
                    events.append(.newLevel(level))
                }
            } else if askFirst, nearest != current {
                suggest(.backOn(nearest), at: heights[nearest] ?? h)
            } else {
                // A landing, a split of a few steps, or the phone held up high: the nearest floor.
                current = nearest
                events.append(.backOn(nearest))
            }
            onStairs = false
            episodeBase = nil
        }
        // Otherwise: off the stairs and more than a little away from the floor, with no climb to
        // explain it. Nothing changes.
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
        episodeBase = nil
        steadySince = nil
        if askFirst {
            // Only suggested: the scan carries on tagged with the floor it was on until a yes.
            if gap > FloorTracker.snap && gap >= FloorTracker.climb {
                let level = h < (heights.values.min() ?? h) ? (heights.keys.min() ?? 0) - 1 : (heights.keys.max() ?? 0) + 1
                suggest(.newLevel(level, h), at: h)
            } else if nearest != was {
                suggest(.backOn(nearest), at: heights[nearest] ?? h)
            }
            return wasOnStairs ? .backOn(was) : nil
        }
        if gap > FloorTracker.snap && gap >= FloorTracker.climb {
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
        episodeBase = nil
        steadySince = nil
        return level
    }

    // MARK: Kept through an app restart

    /// What the tracker knows, written with the scan's safety copy so a scan carried on after the
    /// app closed keeps its floors: which floor the phone was on, each floor's height and name, and
    /// the floors that were undone (so they are not started again).
    public struct Saved: Codable, Equatable, Sendable {
        public var current: Int
        public var heights: [Int: Double]
        public var names: [Int: String]
        public var undoneHeights: [Double]
        public var undoneInto: [Int]

        public init(current: Int, heights: [Int: Double], names: [Int: String], undoneHeights: [Double] = [], undoneInto: [Int] = []) {
            self.current = current
            self.heights = heights
            self.names = names
            self.undoneHeights = undoneHeights
            self.undoneInto = undoneInto
        }
    }

    public var saved: Saved {
        Saved(current: current, heights: heights, names: customNames,
              undoneHeights: merged.map(\.height), undoneInto: merged.map(\.level))
    }

    /// A tracker carrying on from what was saved. Readings start afresh; floors, names and undone
    /// floors are as they were.
    public init(restoring saved: Saved) {
        heights = saved.heights
        current = saved.heights[saved.current] != nil ? saved.current : (saved.heights.keys.min() ?? 0)
        customNames = saved.names
        for (h, level) in zip(saved.undoneHeights, saved.undoneInto) { merged.append((h, level)) }
        nearSince = nil
    }

    /// The scan carried on in new axes (the camera couldn't find its old place): every floor height
    /// moves by the same amount so the floor the phone is on stands at `height`. Floors keep their
    /// order and spacing.
    public mutating func rebase(currentFloorAt height: Double) {
        guard let was = heights[current] else {
            heights[current] = height
            return
        }
        let shift = height - was
        for key in Array(heights.keys) { heights[key] = (heights[key] ?? 0) + shift }
        for i in merged.indices { merged[i].height += shift }
        samples.removeAll()
        onStairs = false
        episodeBase = nil
        steadySince = nil
        awaySince = nil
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
