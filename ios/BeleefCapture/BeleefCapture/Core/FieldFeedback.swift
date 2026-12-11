import Foundation

// What a professional inspector's test of a filmed report asked for (1/258A Belmore Rd, Riverwood):
// a few small marks are not "dirty"; a still between two stretches of another area is that area;
// the phone's own guess of the area is not thrown by a door in view; an oven seen from the dining
// room is the kitchen's; and the sharpest still of a moment is the one read and printed.
// Pure Foundation, tested with `swift test`.

// MARK: - A few marks are not dirt

/// "Clean N" is for real dirt: grime, stains, rubbish or dust over an area, or fittings that are
/// clearly unclean (a greasy cooktop, a dirty toilet). Isolated small marks or scuffs on a wall, a
/// door or a floor are named in the comment ("Minor mark near the light switch") and the row stays
/// clean, as an inspector writes "Some marks" with Clean Y. The comment stays the record.
public enum MinorMarks {
    /// Words that say the marks are more than a few: then they are dirt.
    static let heavy = #"\b(?:heav(?:y|ily)|extensive(?:ly)?|widespread|throughout|covered|numerous|many|lots of|all over|significant(?:ly)?|large|water|smoke|soot|graffiti|texta|crayon|food|splatter\w*|grease|greasy|filthy|grubby)\b"#
    /// Fittings where marks are uncleanliness, not wear: cooking and washing fittings.
    static let fittings = #"\b(?:oven|stove|stovetop|cooktop|hotplates?|griller|grill|range ?hood|exhaust|sink|toilet|cistern|shower|bath|bathtub|basin|dishwasher|tub|fridge|refrigerator|microwave|grout)\b"#

    /// True when the only thing against "clean" is a few marks or scuffs that the comment names.
    public static func onlyMinorMarks(comment: String, defects: [String]?, item: String) -> Bool {
        let named = DefectReader.defects(in: comment)
        guard named.contains(.marks) || named.contains(.scuff) else { return false }
        let listed = Set((defects ?? []).compactMap { DefectType(word: $0) })
        let againstClean = named.union(listed).filter { $0.tick == .clean }
        guard againstClean.isSubset(of: [.marks]) else { return false }
        let lower = comment.lowercased()
        if lower.range(of: heavy, options: .regularExpression) != nil { return false }
        if item.lowercased().range(of: fittings, options: .regularExpression) != nil { return false }
        if TenantBelongings.mentionsRubbish(comment) { return false }
        return true
    }

    /// The row with "Clean" back to Y when it was N only for a few marks the comment names.
    public static func relax(_ f: InspectionFinding) -> InspectionFinding {
        guard f.clean == false, let c = f.comment, !c.isEmpty,
              onlyMinorMarks(comment: c, defects: f.defects, item: f.item) else { return f }
        var out = f
        out.clean = true
        if let d = out.defects { out.defects = d.filter { DefectType(word: $0) != .marks } }
        return out
    }
}

extension TickConsistency {
    /// The ticks made to agree with the comment, the tenant's things taken out, and a few marks not
    /// called dirt: what every reading of a row goes through.
    public static func settle(_ f: InspectionFinding, itemName: String? = nil) -> InspectionFinding {
        MinorMarks.relax(clutterIsNotDamage(apply(f, itemName: itemName)))
    }
}

// MARK: - A still between two stretches of another area

extension RoomSegments {
    /// A stretch of the video in one area this short (in stills) ...
    public static let shortRun = 3
    /// ... or this short (in seconds) is a glance, not a visit.
    public static let shortSeconds = 4.0

    /// A person films one area at a time, so the area changes only at a doorway. A short stretch
    /// (fewer than `shortRun` stills or under `shortSeconds`) with the same area on both sides is
    /// that area: similar floor tiles or paint don't make a hall a laundry. It keeps its own area
    /// only when it shows a fitting that can't be in the area around it (a toilet, a bath, a stove, a
    /// bed: `evidence`, the kind of room the things in each still settle) or is `keep` (a still
    /// placed by where the phone stood). `times` are the stills' times, in order.
    public static func joinSandwiched(_ names: [String], times: [Double], evidence: [String?], keep: [Bool] = []) -> [String] {
        guard names.count > 2, times.count == names.count, evidence.count == names.count else { return names }
        let kept = keep.count == names.count ? keep : Array(repeating: false, count: names.count)
        var out = names
        for _ in 0..<4 {
            var runs: [(name: String, start: Int, end: Int)] = []
            for (i, n) in out.enumerated() {
                if let last = runs.last, last.name == n { runs[runs.count - 1].end = i } else { runs.append((n, i, i)) }
            }
            guard runs.count > 2 else { break }
            var changed = false
            for k in 1..<(runs.count - 1) {
                let before = runs[k - 1], run = runs[k], after = runs[k + 1]
                guard before.name == after.name, run.name != before.name else { continue }
                let count = run.end - run.start + 1
                let seconds = times[run.end] - times[run.start]
                guard count < shortRun || seconds < shortSeconds else { continue }
                let around = RoomMatcher.family(of: before.name)
                let distinct = (run.start...run.end).contains { i in
                    if kept[i] { return true }
                    guard let e = evidence[i] else { return false }
                    return !RoomEvidence.compatible(e, around)
                }
                if distinct { continue }
                for i in run.start...run.end { out[i] = before.name }
                changed = true
            }
            if !changed { break }
        }
        return out
    }
}

// MARK: - The phone's own guess of the area

/// The kind of area an on-device image classifier's label means. A label is matched by whole word
/// ("bed" in "bed", never "bedside" or "flowerbed"), and words seen in every room settle nothing: a
/// door is in every room, so it never makes a bedroom the entrance hall, and "outdoor" is not a
/// door; a television is in bedrooms as often as lounges.
public enum RoomGuessWords {
    static let table: [(kind: String, words: [String])] = [
        ("kitchen", ["kitchen", "oven", "stove", "refrigerator", "dishwasher"]),
        ("bath", ["bathroom", "bathtub", "shower", "toilet"]),
        ("laundry", ["laundry", "washing_machine", "dryer"]),
        ("bed", ["bedroom", "bed"]),
        ("dining", ["dining"]),
        ("lounge", ["living_room", "sofa", "couch", "fireplace"]),
        ("entrance", ["hallway", "corridor", "entryway", "foyer"]),
        ("general", ["outdoor", "garden", "yard", "patio", "garage", "lawn", "grass", "fence", "driveway", "pool", "sky"]),
    ]

    public static func kind(forIdentifier identifier: String) -> String? {
        let id = identifier.lowercased()
        let tokens = Set(id.split(whereSeparator: { $0 == "_" || $0 == " " || $0 == "-" || $0 == "," }).map(String.init))
        return table.first { row in
            row.words.contains { w in w.contains("_") ? id.contains(w) : tokens.contains(w) }
        }?.kind
    }
}

// MARK: - Appliances seen from the next room

extension ApplianceSighting {
    /// Appliances that are built into a kitchen.
    public static let kitchenKinds: Set<ApplianceKind> = [.oven, .cooktop, .rangehood, .dishwasher, .garbageDisposal]

    /// Each appliance under the area it is in: a stove or rangehood seen from the dining or living
    /// area of an open plan goes to the kitchen; a ducted system seen from several areas is one
    /// system, under the area it was first seen in. `areas` are the report's areas.
    public static func rehome(_ list: [ApplianceSighting], areas: [String]) -> [ApplianceSighting] {
        let kitchen = areas.first { RoomMatcher.family(of: $0) == "kitchen" }
        var ductedRoom: String?
        return list.map { s in
            var t = s
            let family = RoomMatcher.family(of: s.room)
            if let k = kitchen, kitchenKinds.contains(s.kind), family != "kitchen",
               family == "dining" || family == "lounge" {
                t.room = k
            }
            if s.kind == .ductedAirCon {
                if let r = ductedRoom { t.room = r } else { ductedRoom = t.room }
            }
            return t
        }
    }
}

// MARK: - The sharpest still of each moment

extension FrameSampling {
    /// Stills of wet areas (benchtops, tiles, grout) are read at this size; others at `readSide`.
    public static let detailSide = 1280.0
    public static let readSide = 1024.0

    /// The longest side a still of this area is sent at: more detail where cracks and chips hide.
    public static func side(forArea area: String) -> Double {
        let family = RoomMatcher.family(of: area) ?? ""
        return ["kitchen", "bathroom", "ensuite", "toilet", "laundry"].contains(family) ? detailSide : readSide
    }

    /// The stills picked for reading, each swapped for a much sharper one a moment either side (the
    /// camera barely moved) when there is one. A marked still is never swapped. In the order filmed.
    public static func sharper(_ picks: [Int], frames: [(index: Int, time: Double, marked: Bool)], sharpness: [Int: Double],
                               reach: Double = 1.3, ratio: Double = 0.6) -> [Int] {
        guard !sharpness.isEmpty else { return picks }
        let byIndex = Dictionary(frames.map { ($0.index, $0) }, uniquingKeysWith: { a, _ in a })
        var taken = Set(picks)
        var out: [Int] = []
        for p in picks {
            guard let f = byIndex[p], !f.marked, let mine = sharpness[p] else { out.append(p); continue }
            let near = frames.filter { !$0.marked && !taken.contains($0.index) && abs($0.time - f.time) <= reach }
            guard let best = near.max(by: { (sharpness[$0.index] ?? 0) < (sharpness[$1.index] ?? 0) }),
                  let theirs = sharpness[best.index], mine < theirs * ratio else { out.append(p); continue }
            taken.insert(best.index)
            taken.remove(p)
            out.append(best.index)
        }
        return out.sorted { (byIndex[$0]?.time ?? 0) < (byIndex[$1]?.time ?? 0) }
    }
}

extension PhotoPlanner {
    /// A still less sharp than this share of its area's typical still is not printed when a sharper
    /// one of the same item is there.
    public static let printFloor = 0.5

    /// Sharp enough to print. A still that wasn't measured is trusted.
    public func isSharpEnough(_ f: PhotoCandidate) -> Bool {
        guard let r = sharpnessRatio(f) else { return true }
        return r >= PhotoPlanner.printFloor
    }

    /// The sharpest good still of the area within `reach` seconds of `f`, new and sharp enough; nil
    /// when there is none.
    func sharperNear(_ f: PhotoCandidate, room: String, reach: Double = 1.3) -> PhotoCandidate? {
        frames.filter { g in
            g.index != f.index && abs(g.time - f.time) <= reach && usableForItem(g, room: room) && isSharpEnough(g) && !isDuplicate(g)
        }.max { ($0.quality?.sharpness ?? 0) < ($1.quality?.sharpness ?? 0) }
    }
}

extension ItemPhotoQuota {
    /// Walls, floors and ceilings may take more overview photos than `most`, from stretches of the
    /// footage at least `overviewGap` seconds from any photo the row has, so each wall is shown.
    public static func overviewMost(forKey key: String) -> Int {
        switch key {
        case "walls": return 16
        case "floor", "ceiling": return 8
        default: return most(forKey: key)
        }
    }

    public static let overviewGap = 10.0
}
