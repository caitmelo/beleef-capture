import Foundation

/// A "floor" with hardly any wall on it is not a floor: a landing, a few steps, or a moment where the
/// floor tracker guessed wrong. Its walls and objects join the nearest real floor.
public enum ThinLevels {
    /// Less wall than this (metres, all walls added up) and the level is folded into its neighbour.
    public static let minimumWall = 4.0

    /// Each thin level and the real level it would join, without moving anything.
    public static func thinStories(_ scan: ScanData) -> [Int: Int] {
        var wallByStory: [Int: Double] = [:]
        for s in scan.surfaces where s.kind == .wall { wallByStory[s.story, default: 0] += s.width }
        let stories = Array(Set(scan.surfaces.map(\.story) + scan.objects.map(\.story))).sorted()
        let held = Set(scan.sections.map(\.story) + scan.objects.filter { $0.category == "stairs" }.map(\.story))
        let real = stories.filter { (wallByStory[$0] ?? 0) >= minimumWall || held.contains($0) }
        guard !real.isEmpty, real.count < stories.count else { return [:] }
        var out: [Int: Int] = [:]
        for thin in stories where !real.contains(thin) {
            var target = real[0]
            for r in real where abs(r - thin) < abs(target - thin) { target = r }
            out[thin] = target
        }
        return out
    }

    /// Folds thin levels into the nearest level that has real walls. Returns how many were folded.
    @discardableResult
    public static func absorb(_ scan: inout ScanData) -> Int {
        var wallByStory: [Int: Double] = [:]
        for s in scan.surfaces where s.kind == .wall { wallByStory[s.story, default: 0] += s.width }
        let stories = Array(Set(scan.surfaces.map(\.story) + scan.objects.map(\.story))).sorted()
        // A level with rooms or stairs on it is a real floor however little wall was captured.
        let held = Set(scan.sections.map(\.story) + scan.objects.filter { $0.category == "stairs" }.map(\.story))
        let real = stories.filter { (wallByStory[$0] ?? 0) >= minimumWall || held.contains($0) }
        guard !real.isEmpty, real.count < stories.count else { return 0 }
        var folded = 0
        for thin in stories where !real.contains(thin) {
            // Nearest by number; on a tie, the lower floor (a landing belongs to the floor it leads from).
            var target = real[0]
            for r in real where abs(r - thin) < abs(target - thin) { target = r }
            for i in scan.surfaces.indices where scan.surfaces[i].story == thin { scan.surfaces[i].story = target }
            for i in scan.objects.indices where scan.objects[i].story == thin { scan.objects[i].story = target }
            for i in scan.sections.indices where scan.sections[i].story == thin { scan.sections[i].story = target }
            for i in scan.outdoor.indices where scan.outdoor[i].story == thin { scan.outdoor[i].story = target }
            folded += 1
        }
        return folded
    }
}
