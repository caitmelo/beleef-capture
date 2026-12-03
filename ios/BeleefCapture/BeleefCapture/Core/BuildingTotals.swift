import Foundation

// With a granny flat, a duplex half or a studio on the same plan, each building shows its own
// internal size. The sheet's Internal Size line stays the total for everything.

public extension Project {
    /// Internal size of one building (nil is the main house): indoor rooms on its levels, stairs once.
    func internalArea(ofBuilding name: String?) -> Double {
        var total = 0.0
        var seenStairs = false
        for f in levels(ofBuilding: name) {
            total += f.internalArea
            let stairs = f.rooms.filter { $0.kind == .stairs && !$0.isVoid && !$0.isHiddenOnPlan }
            if seenStairs { total -= stairs.reduce(0) { $0 + f.area(of: $1) } }
            if !stairs.isEmpty { seenStairs = true }
        }
        return max(0, total)
    }

    /// The words printed under one level on the sheet. With several buildings, the lowest level of
    /// each building also names the building and gives that building's own internal size.
    func sheetCaption(for floor: Floor) -> String {
        guard hasSeveralBuildings else { return floor.name }
        let levels = self.levels(ofBuilding: floor.building)
        guard levels.first?.id == floor.id else { return floor.name }
        let area = internalArea(ofBuilding: floor.building)
        let who = floor.building ?? "Main House"
        let title = who.caseInsensitiveCompare(floor.name) == .orderedSame ? who : "\(who) · \(floor.name)"
        return area >= 0.5 ? "\(title) · \(PlanNumbers.area(area))" : title
    }

    /// The same levels with their sheet captions worked out, for the drawing code that only sees levels.
    func withSheetCaptions(_ levels: [Floor]) -> [Floor] {
        guard hasSeveralBuildings else { return levels }
        return levels.map { level in
            var out = level
            out.captionOnSheet = sheetCaption(for: level)
            return out
        }
    }
}
