import Foundation

// Guidance while filming an inspection, and what is kept about how each area was filmed: a tip
// when an area starts, "Move closer" and "Hold still" from the camera's own readings, which parts
// of the area were seen (floor, walls, ceiling, windows, doors), how long the phone was held still
// and how close it was, and how often the automatic area guess agreed with the area picked.
// Pure Foundation, tested with `swift test`.

/// Everything kept about how the inspection was captured. Optional on the report, so older reports load.
public struct CaptureRecord: Codable, Equatable, Sendable {
    /// The layout the areas were built from.
    public var layout: PropertyLayout?
    /// How each area was filmed.
    public var areas: [AreaCaptureStats]?
    /// How often the automatic guess agreed with the area picked.
    public var selection: AreaSelectionLog?
    /// Ids of rows the AI was unsure about: shown quietly as "check".
    public var checkItems: [String]?
    /// Row id → the kinds of defect the AI named (scratch, stain, ...).
    public var defects: [String: [String]]?
    /// Row id → the Keys column (Y or N), for doors, windows, gates and the letterbox.
    public var keys: [String: Tri]?
    public var leaseStart: String?

    public init() {}
}

/// A part of an area the camera should see before moving on.
public enum CoveragePart: String, Codable, CaseIterable, Sendable {
    case floor, walls, ceiling, windows, doors

    public var title: String {
        switch self {
        case .floor: return "floor"
        case .walls: return "walls"
        case .ceiling: return "ceiling"
        case .windows: return "windows"
        case .doors: return "doors"
        }
    }

    /// Where the back camera points, from gravity in the phone's frame (z is out of the screen):
    /// lying screen up it points at the floor, screen down at the ceiling, upright at a wall.
    public static func aim(gravityZ z: Double) -> CoveragePart {
        if z < -0.6 { return .floor }
        if z > 0.6 { return .ceiling }
        return .walls
    }

    /// What an image classifier's labels say is in the picture ("window", "door").
    public static func parts(fromLabels labels: [String]) -> Set<CoveragePart> {
        var out = Set<CoveragePart>()
        for label in labels.map({ $0.lowercased() }) {
            if label.contains("window") || label.contains("blind") || label.contains("curtain") { out.insert(.windows) }
            if label.contains("door") { out.insert(.doors) }
            if label.contains("ceiling") || label.contains("chandelier") || label.contains("lamp") { out.insert(.ceiling) }
            if label.contains("floor") || label.contains("carpet") || label.contains("rug") || label.contains("tile") { out.insert(.floor) }
            if label.contains("wall") { out.insert(.walls) }
        }
        return out
    }

    /// What the AI's photo labels say a still shows: "ceiling", "floor", "wall", "wide".
    public static func parts(fromView view: String?) -> Set<CoveragePart> {
        switch view ?? "" {
        case "ceiling": return [.ceiling]
        case "floor": return [.floor]
        case "wall": return [.walls]
        case "wide": return [.walls, .floor]
        default: return []
        }
    }
}

/// How one area was filmed.
public struct AreaCaptureStats: Codable, Equatable, Sendable {
    public var area: String
    public var seconds: Double
    /// Seconds the phone was held still (turning slowly, the picture barely changing).
    public var steadySeconds: Double
    /// Seconds the camera was focused close (an arm's length or so).
    public var closeSeconds: Double
    /// Seconds the picture was smeared by movement.
    public var blurrySeconds: Double
    /// Sum and count of the lens position (0 close, 1 far), for the average.
    public var focusSum: Double
    public var focusCount: Int
    /// Parts of the area seen, as CoveragePart raw values.
    public var seen: [String]

    public init(area: String) {
        self.area = area
        seconds = 0
        steadySeconds = 0
        closeSeconds = 0
        blurrySeconds = 0
        focusSum = 0
        focusCount = 0
        seen = []
    }

    public var seenParts: Set<CoveragePart> { Set(seen.compactMap { CoveragePart(rawValue: $0) }) }

    public var missing: [CoveragePart] { CoveragePart.allCases.filter { !seenParts.contains($0) } }

    /// Average lens position, 0 (close) to 1 (far); nil when the camera didn't report it.
    public var meanFocus: Double? { focusCount > 0 ? focusSum / Double(focusCount) : nil }

    public mutating func mark(_ parts: Set<CoveragePart>) {
        for p in CoveragePart.allCases where parts.contains(p) && !seen.contains(p.rawValue) { seen.append(p.rawValue) }
    }

    /// "Bedroom 2: filmed 1:12, held still 34 s, close up 22 s, focus 0.62. Not seen: doors."
    public var line: String {
        let s = Int(seconds.rounded())
        var parts = ["filmed \(s / 60):" + String(format: "%02d", s % 60), "held still \(Int(steadySeconds.rounded())) s",
                     "close up \(Int(closeSeconds.rounded())) s"]
        if let f = meanFocus { parts.append("focus " + String(format: "%.2f", f)) }
        if blurrySeconds >= 1 { parts.append("blurred \(Int(blurrySeconds.rounded())) s") }
        let gap = missing
        return "\(area): " + parts.joined(separator: ", ") + "." + (gap.isEmpty ? " Floor, walls, ceiling, windows and doors seen." : " Not seen: \(gap.map(\.title).joined(separator: ", ")).")
    }
}

/// One half-second reading while filming.
public struct CaptureSample: Sendable {
    public var rotation: Double
    public var change: Double
    public var sharpness: Double
    /// The lens position, 0 (focused close) to 1 (focused far); nil when unknown.
    public var lensPosition: Double?
    public var aim: CoveragePart?
    public var labels: Set<CoveragePart>

    public init(rotation: Double, change: Double, sharpness: Double, lensPosition: Double? = nil,
                aim: CoveragePart? = nil, labels: Set<CoveragePart> = []) {
        self.rotation = rotation
        self.change = change
        self.sharpness = sharpness
        self.lensPosition = lensPosition
        self.aim = aim
        self.labels = labels
    }

    public var isSteady: Bool { rotation < 0.35 && change < 0.08 }
    public var isMovingBlur: Bool { (rotation > 0.6 || change > 0.18) && sharpness < CaptureCoach.blurBelow }
    public var isClose: Bool { (lensPosition ?? 1) < CaptureCoach.closeBelow }
}

/// Keeps every area's stats as readings come in.
public struct AreaStatsTracker: Sendable {
    public private(set) var stats: [AreaCaptureStats] = []

    public init() {}

    public mutating func add(_ sample: CaptureSample, area: String, seconds dt: Double) {
        guard !area.isEmpty else { return }
        var i = stats.firstIndex { $0.area == area } ?? -1
        if i < 0 {
            stats.append(AreaCaptureStats(area: area))
            i = stats.count - 1
        }
        stats[i].seconds += dt
        if sample.isSteady { stats[i].steadySeconds += dt }
        if sample.isMovingBlur { stats[i].blurrySeconds += dt }
        if let lens = sample.lensPosition {
            stats[i].focusSum += lens
            stats[i].focusCount += 1
            if sample.isClose { stats[i].closeSeconds += dt }
        }
        var parts = sample.labels
        // A part counts as seen only when the picture is usable: held still enough to be sharp.
        if let aim = sample.aim, !sample.isMovingBlur { parts.insert(aim) }
        stats[i].mark(parts)
    }

    public func stats(for area: String) -> AreaCaptureStats? { stats.first { $0.area == area } }
}

public enum CoachPrompt: String, Sendable {
    case none, moveCloser, holdStill, getClose

    public var text: String {
        switch self {
        case .none: return ""
        case .moveCloser: return "Move closer"
        // Smeared by moving: the camera is going too fast for the picture.
        case .holdStill: return "Slow down"
        case .getClose: return "Get close to benchtops and marks"
        }
    }
}

/// "Move closer" and "Hold still", from the camera's readings. Each shows for a few seconds and then
/// keeps quiet for a while, and neither ever stops filming: a user who ignores them carries on.
public struct CaptureCoach: Sendable {
    /// Shown as each area starts.
    public static let areaTip = "Move closer to walls, floors and ceilings and hold for a moment"
    /// Sharpness (variance of the Laplacian) below which a moving picture is smeared.
    public static let blurBelow = 0.0012
    /// Lens position below which the camera is focused close, about an arm's length.
    public static let closeBelow = 0.55
    /// Lens position above which it is focused across the room.
    public static let farAbove = 0.82

    /// "Get close to benchtops and marks" once in a kitchen, bathroom or laundry filmed this long
    /// with nothing close up.
    public static let closeTipAfter = 12.0

    /// A kitchen, bathroom or laundry filmed for a while without the camera ever focusing close: the
    /// benchtops, tiles and marks need a close look.
    public static func wantsCloseUp(area: String, stats: AreaCaptureStats?) -> Bool {
        guard let s = stats, s.seconds >= closeTipAfter, s.focusCount > 0, s.closeSeconds < 0.5 else { return false }
        return ["kitchen", "bathroom", "ensuite", "laundry", "toilet"].contains(RoomMatcher.family(of: area) ?? "")
    }

    public private(set) var current: CoachPrompt = .none
    private var shownAt: Double = -100
    private var blurSince: Double?
    /// Times of recent smeared readings: blur on and off (walking and turning) adds up too.
    private var blurTimes: [Double] = []
    private var farSince: Double?
    private var quietUntil: [CoachPrompt: Double] = [:]
    public var showFor: Double = 2.5
    public var quietFor: Double = 12

    public init() {}

    /// Called every half second with the time since filming started.
    /// `askClose`: the area wants "Get close to benchtops and marks" (see `wantsCloseUp`); the caller
    /// asks once an area.
    public mutating func update(_ s: CaptureSample, time: Double, askClose: Bool = false) -> CoachPrompt {
        blurSince = s.isMovingBlur ? (blurSince ?? time) : nil
        if s.isMovingBlur { blurTimes.append(time) }
        blurTimes.removeAll { time - $0 > 3 }
        let far = s.isSteady && (s.lensPosition ?? 0) > CaptureCoach.farAbove
        farSince = far ? (farSince ?? time) : nil
        var wanted = CoachPrompt.none
        if let b = blurSince, time - b >= 1 { wanted = .holdStill }
        // Smeared in half the readings of the last three seconds: moving too fast.
        if wanted == .none, blurTimes.count >= 3 { wanted = .holdStill }
        if wanted == .none, let f = farSince, time - f >= 4 { wanted = .moveCloser }
        if wanted == .none, askClose { wanted = .getClose }
        if current != .none {
            if time - shownAt < showFor { return current }
            quietUntil[current] = time + quietFor
            current = .none
        }
        if wanted != .none, time >= (quietUntil[wanted] ?? -1) {
            current = wanted
            shownAt = time
            if wanted == .moveCloser { farSince = nil }
            if wanted == .holdStill { blurTimes = [] }
        }
        return current
    }

    /// Back to nothing, for a new area or after a pause.
    public mutating func reset() {
        current = .none
        blurSince = nil
        farSince = nil
        blurTimes = []
    }
}

/// What is said, without stopping anything, when the user leaves an area.
public enum AreaCoverage {
    /// "Kitchen: floor, walls and ceiling seen. Not seen yet: windows, doors." Nil when nothing was filmed.
    public static func leavingText(_ given: AreaCaptureStats?) -> String? {
        guard let stats = given, stats.seconds >= 1 else { return nil }
        let seen = CoveragePart.allCases.filter { stats.seenParts.contains($0) }.map(\.title)
        let missing = stats.missing.map(\.title)
        if missing.isEmpty { return "\(stats.area): floor, walls, ceiling, windows and doors seen." }
        let seenText = seen.isEmpty ? "nothing clearly seen yet" : list(seen) + " seen"
        return "\(stats.area): \(seenText). Not seen yet: \(missing.joined(separator: ", "))."
    }

    static func list(_ words: [String]) -> String {
        guard words.count > 1, let last = words.last else { return words.first ?? "" }
        return words.dropLast().joined(separator: ", ") + " and " + last
    }
}

/// How often the automatic area guess agreed with the area the user picked, still by still.
public struct AreaSelectionLog: Codable, Equatable, Sendable {
    /// Stills with an area picked by the user.
    public var chosen: Int
    /// Of those, stills the automatic guess also named an area for.
    public var guessed: Int
    /// Of those, stills where the guess was the same area (or the same kind of area).
    public var agreed: Int
    /// "Kitchen→Laundry" style pairs where the guess was wrong, with how many stills.
    public var misses: [String: Int]

    public init(chosen: Int = 0, guessed: Int = 0, agreed: Int = 0, misses: [String: Int] = [:]) {
        self.chosen = chosen
        self.guessed = guessed
        self.agreed = agreed
        self.misses = misses
    }

    /// From each still's picked area and the automatic guess (nil when there was none).
    public static func from(_ pairs: [(chosen: String, guess: String?)]) -> AreaSelectionLog {
        var log = AreaSelectionLog()
        for p in pairs {
            log.chosen += 1
            guard let g = p.guess, !RoomMatcher.isMeaningless(g) else { continue }
            log.guessed += 1
            let same = ConditionReport.normalise(g) == ConditionReport.normalise(p.chosen)
                || (AreaType.of(name: g) != nil && AreaType.of(name: g) == AreaType.of(name: p.chosen))
            if same { log.agreed += 1 } else { log.misses["\(p.chosen)→\(g)", default: 0] += 1 }
        }
        return log
    }

    /// "Auto suggestion matched the chosen area on 42 of 60 stills (70%)."
    public var line: String {
        guard guessed > 0 else { return "Areas were picked by hand; no automatic guess was made." }
        let pct = Int((Double(agreed) / Double(guessed) * 100).rounded())
        var text = "Areas picked by hand on \(chosen) stills. The automatic guess matched on \(agreed) of \(guessed) (\(pct)%)."
        // The commonest wrong guess, so the cause can be seen on the report.
        if let worst = misses.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }) {
            let pair = worst.key.components(separatedBy: "→")
            if pair.count == 2 { text += " Most often wrong: \(pair[0]) guessed as \(pair[1]) (\(worst.value))." }
        }
        return text
    }
}

extension ConditionReport {
    /// What an outgoing report started from this one keeps: the layout, and the lease start.
    public var captureCarriedOver: CaptureRecord? {
        guard let c = capture else { return nil }
        var out = CaptureRecord()
        out.layout = c.layout
        out.leaseStart = c.leaseStart
        return out
    }

    /// Lines for the report's notes: how each area was filmed, and how the automatic guess did.
    public var captureNoteLines: [String] {
        var out = (capture?.areas ?? []).filter { $0.seconds >= 1 }.map(\.line)
        if let s = capture?.selection, s.chosen > 0 { out.append(s.line) }
        return out
    }
}

extension ConditionReport {
    /// Keeps how each area was filmed and how the automatic guess did. A second go at filming adds
    /// to what the first one recorded.
    public mutating func recordCapture(areas: [AreaCaptureStats], picks: [(chosen: String, guess: String?)]) {
        captureEdit { c in
            var list = c.areas ?? []
            for a in areas {
                if let i = list.firstIndex(where: { $0.area == a.area }) {
                    list[i].seconds += a.seconds
                    list[i].steadySeconds += a.steadySeconds
                    list[i].closeSeconds += a.closeSeconds
                    list[i].blurrySeconds += a.blurrySeconds
                    list[i].focusSum += a.focusSum
                    list[i].focusCount += a.focusCount
                    list[i].mark(a.seenParts)
                } else {
                    list.append(a)
                }
            }
            c.areas = list.isEmpty ? nil : list
            let log = AreaSelectionLog.from(picks)
            if log.chosen > 0 {
                var old = c.selection ?? AreaSelectionLog()
                old.chosen += log.chosen
                old.guessed += log.guessed
                old.agreed += log.agreed
                for (k, v) in log.misses { old.misses[k, default: 0] += v }
                c.selection = old
            }
        }
    }

    /// Parts of an area the AI's photo labels say were seen (a still "mostly ceiling" saw the ceiling).
    public mutating func markCoverage(area: String, parts: Set<CoveragePart>) {
        guard !parts.isEmpty else { return }
        captureEdit { c in
            var list = c.areas ?? []
            if let i = list.firstIndex(where: { $0.area == area }) {
                list[i].mark(parts)
            } else {
                var a = AreaCaptureStats(area: area)
                a.mark(parts)
                list.append(a)
            }
            c.areas = list
        }
    }
}
