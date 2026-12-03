import Foundation

/// Putting levels right after a scan: order them, and fold a level the scan split off back into another.
extension Project {
    /// Swaps a level with the one above (+1) or below (-1) in the list, keeping each one's number in
    /// order so the sheet and the names follow. Names that were never typed follow the new order.
    public mutating func moveLevel(at index: Int, by step: Int) -> Int {
        let other = index + step
        guard floors.indices.contains(index), floors.indices.contains(other) else { return index }
        floors.swapAt(index, other)
        renumberLevels()
        return other
    }

    /// Combines one level into another: walls, rooms, doors, fixtures and text all join the target,
    /// in the same plan position. Returns the target's new index.
    public mutating func mergeLevel(at index: Int, into target: Int) -> Int {
        guard index != target, floors.indices.contains(index), floors.indices.contains(target) else { return target }
        let next = Floor.combine(&floors, at: index, into: target)
        renumberLevels()
        return next
    }

    /// Level numbers count up the list from the lowest; automatic names follow them.
    public mutating func renumberLevels() {
        // Separate buildings (a granny flat) keep their own numbers.
        let main = floors.indices.filter { floors[$0].building == nil }
        let lowest = main.map { floors[$0].level }.min() ?? 0
        for (n, i) in main.enumerated() {
            let wasAuto = floors[i].name == Floor.defaultName(level: floors[i].level)
            floors[i].level = lowest + n
            if wasAuto { floors[i].name = Floor.defaultName(level: floors[i].level) }
        }
    }
}

extension Floor {
    /// Moves everything on one level onto another in a list of levels and removes the emptied one.
    /// Returns the target's new index.
    @discardableResult
    public static func combine(_ floors: inout [Floor], at index: Int, into target: Int) -> Int {
        guard index != target, floors.indices.contains(index), floors.indices.contains(target) else { return target }
        let from = floors[index]
        floors[target].vertices += from.vertices
        floors[target].walls += from.walls
        floors[target].openings += from.openings
        floors[target].rooms += from.rooms
        floors[target].icons += from.icons
        floors[target].labels += from.labels
        floors[target].dimensions += from.dimensions
        floors.remove(at: index)
        return target > index ? target - 1 : target
    }
}
