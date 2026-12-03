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
}
