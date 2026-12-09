import Foundation

/// Floors by the height their walls stand on, for parts of a scan made in the same axes.
///
/// The floor tracker tags each part of a scan with the floor it thought the phone was on. If it got
/// that wrong (it missed a climb up the stairs), a whole upper floor would be laid onto the floor
/// below, where identical outlines look like the same room scanned twice and vanish. Heights in one
/// set of axes don't lie, so they decide.
public enum LevelHeights {
    /// Floors whose walls stand further apart than this are different floors.
    public static let storey = 1.2

    /// The median height each level's walls stand on.
    public static func bases(_ scan: ScanData) -> [Int: Double] {
        var byStory: [Int: [Double]] = [:]
        for s in scan.surfaces where s.kind == .wall {
            byStory[s.story, default: []].append(s.centerY - s.height / 2)
        }
        var out: [Int: Double] = [:]
        for (story, list) in byStory where !list.isEmpty {
            let sorted = list.sorted()
            out[story] = sorted[sorted.count / 2]
        }
        return out
    }

    /// Moves a part to the level its walls stand on, when that differs from the level it was tagged
    /// with by more than a storey. A height no level has yet becomes a new level above or below.
    /// Returns a note for the scan record when it moved anything.
    public static func relevel(_ piece: inout ScanData, against scan: ScanData) -> String? {
        let known = bases(scan)
        guard !known.isEmpty else { return nil }
        let mine = bases(piece)
        guard !mine.isEmpty else { return nil }
        var moves: [Int: Int] = [:]
        var created: [Int: Double] = [:]
        for (story, base) in mine {
            if let tagged = known[story], abs(tagged - base) < storey { continue }
            // The known level standing at this height, if any.
            let match = known.min { abs($0.value - base) < abs($1.value - base) }
            if let match, abs(match.value - base) < storey {
                moves[story] = match.key
                continue
            }
            if let made = created.first(where: { abs($0.value - base) < storey }) {
                moves[story] = made.key
                continue
            }
            let all = Array(known.keys) + Array(created.keys)
            let lowest = known.values.min() ?? base
            let level = base < lowest ? (all.min() ?? 0) - 1 : (all.max() ?? 0) + 1
            created[level] = base
            moves[story] = level
        }
        guard !moves.isEmpty else { return nil }
        for i in piece.surfaces.indices { if let to = moves[piece.surfaces[i].story] { piece.surfaces[i].story = to } }
        for i in piece.objects.indices { if let to = moves[piece.objects[i].story] { piece.objects[i].story = to } }
        for i in piece.sections.indices { if let to = moves[piece.sections[i].story] { piece.sections[i].story = to } }
        for i in piece.outdoor.indices { if let to = moves[piece.outdoor[i].story] { piece.outdoor[i].story = to } }
        let list = moves.sorted { $0.key < $1.key }.map { "\($0.key)→\($0.value)" }.joined(separator: ", ")
        return "Part moved to the floor its walls stand on (level \(list))" + (created.isEmpty ? "" : "; new level added")
    }

    /// Rooms on one level that lie over each other with their floors at different heights are on
    /// different floors: the one standing higher goes onto a level of its own above. They are never
    /// merged. Walls of one part of a scan (one set of axes) only, where heights can be compared.
    /// A few metres of wall part-way up (beside the stairs) and rooms side by side at different
    /// heights (a sunken garage) are left as they are. Returns how many levels were made.
    @discardableResult
    public static func splitStacked(_ scan: inout ScanData) -> Int {
        var made = 0
        for story in scan.stories.reversed() {
            let bands = heightBands(scan, story: story)
            guard bands.count >= 2 else { continue }
            // The lowest band stays; each higher one that lies over what is below it moves up.
            var below = bands[0].walls.map { scan.surfaces[$0] }
            var moving: [(walls: [Int], base: Double)] = []
            for band in bands.dropFirst() {
                let mine = band.walls.map { scan.surfaces[$0] }
                let share = LevelSeparation.overlapShare(LevelSeparation.footprint(mine), LevelSeparation.footprint(below))
                if share > 0.2 { moving.append(band) } else { below += mine }
            }
            guard !moving.isEmpty else { continue }
            let shift = moving.count
            // Levels above this one make room for the new ones.
            for i in scan.surfaces.indices where scan.surfaces[i].story > story { scan.surfaces[i].story += shift }
            for i in scan.objects.indices where scan.objects[i].story > story { scan.objects[i].story += shift }
            for i in scan.sections.indices where scan.sections[i].story > story { scan.sections[i].story += shift }
            for i in scan.outdoor.indices where scan.outdoor[i].story > story { scan.outdoor[i].story += shift }
            // Which new level a height on this level now belongs to: the highest band at or under it.
            let bases = [bands[0].base] + moving.map(\.base)
            func level(at y: Double) -> Int {
                var k = 0
                for (n, b) in bases.enumerated() where y >= b - 0.3 { k = n }
                return story + k
            }
            for (n, band) in moving.enumerated() {
                for i in band.walls { scan.surfaces[i].story = story + n + 1 }
            }
            for i in scan.surfaces.indices where scan.surfaces[i].story == story && scan.surfaces[i].kind != .wall {
                let s = scan.surfaces[i]
                scan.surfaces[i].story = level(at: s.centerY - s.height / 2)
            }
            for i in scan.objects.indices where scan.objects[i].story == story {
                guard let y = scan.objects[i].centerY else { continue }
                scan.objects[i].story = level(at: y - 0.5)
            }
            for i in scan.sections.indices where scan.sections[i].story == story {
                guard let y = scan.sections[i].centerY else { continue }
                scan.sections[i].story = level(at: y)
            }
            made += shift
        }
        return made
    }

    /// The walls of one level grouped by the height they stand on, lowest first. A jump of more
    /// than a storey between wall bases starts a new group; a group of only a few metres of wall
    /// joins the one below it.
    static func heightBands(_ scan: ScanData, story: Int) -> [(walls: [Int], base: Double)] {
        let walls = scan.surfaces.indices.filter { scan.surfaces[$0].kind == .wall && scan.surfaces[$0].story == story }
        func base(_ i: Int) -> Double { scan.surfaces[i].centerY - scan.surfaces[i].height / 2 }
        let sorted = walls.sorted { base($0) < base($1) }
        var groups: [[Int]] = []
        for i in sorted {
            if let last = groups.last?.last, base(i) - base(last) <= storey {
                groups[groups.count - 1].append(i)
            } else {
                groups.append([i])
            }
        }
        var kept: [[Int]] = []
        for g in groups {
            let length = g.reduce(0.0) { $0 + scan.surfaces[$1].width }
            if !kept.isEmpty, length < 2.5 { kept[kept.count - 1] += g } else { kept.append(g) }
        }
        return kept.map { g in
            let bases = g.map(base).sorted()
            return (g, bases[bases.count / 2])
        }
    }
}
