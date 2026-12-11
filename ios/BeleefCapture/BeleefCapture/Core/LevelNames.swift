import Foundation

// Split levels, sunken lounges, lofts, basements and a garage below.
//
// A floor change of a few steps (0.3 to about 1.8 m: a sunken lounge, a split level half a flight up) is part
// of the same level: the floor tracker only suggests a new floor after a climb of 2.2 m or more, and the plan
// marks where the floor steps (LevelSteps, Room.floorOffset). A loft over the top floor and a basement are levels
// of their own, named for what they are. When the tracker asks, the user answers in their own words:
// "Same floor (a few steps)", "Upstairs" or "Downstairs".

/// The "New floor?" card's answers, and what each one does.
public enum FloorQuestion {
    public enum Answer: String, CaseIterable, Sendable {
        case sameFloor = "Same floor (a few steps)"
        case upstairs = "Upstairs"
        case downstairs = "Downstairs"
    }

    public enum Action: Equatable, Sendable {
        /// Stay on this floor (the steps are drawn from the scan's floor heights).
        case stay
        /// Take the floor the tracker suggested.
        case accept
        /// Go to the floor above (true) or below (false): a known one, or a new one.
        case step(up: Bool)
    }

    /// The answers, in the order shown: the way the tracker thinks the phone went first, then the other, then
    /// "Same floor". For "Back on that floor?" the same three apply.
    public static func choices(suggestedUp: Bool?) -> [Answer] {
        switch suggestedUp {
        case .some(true): return [.upstairs, .downstairs, .sameFloor]
        case .some(false): return [.downstairs, .upstairs, .sameFloor]
        case .none: return [.sameFloor, .upstairs, .downstairs]
        }
    }

    /// What an answer does, given which way the tracker thought the phone went (nil: back on a known floor,
    /// with `backUp` saying whether that floor is above).
    public static func action(_ answer: Answer, suggestedUp: Bool?, backUp: Bool? = nil) -> Action {
        let way = suggestedUp ?? backUp
        switch answer {
        case .sameFloor: return .stay
        case .upstairs: return way == true ? .accept : .step(up: true)
        case .downstairs: return way == false ? .accept : .step(up: false)
        }
    }
}

public enum LevelNames {
    public static let loft = "Loft"
    public static let basement = "Basement"

    /// A level's name from what it is, or nil to keep the one it has. Only a level still called by its number's
    /// name is renamed (never the user's). `area` is its internal size, `below` the size of the level under it;
    /// `raked` the share of its rooms under a sloped ceiling; `garage`, `windows` whether it has a garage or any
    /// window.
    public static func name(level: Int, current: String, area: Double, below: Double?, isTop: Bool, raked: Double,
                            garage: Bool, windows: Bool) -> String? {
        guard current == Floor.defaultName(level: level) else { return nil }
        if level >= 1, isTop, let below, below > 1, area > 1 {
            // A small top floor (under half the one below), or most of it under the roof's slope.
            if area < below * 0.5 || (area < below * 0.7 && raked >= 0.5) { return loft }
        }
        if level == -1, !garage, !windows, area > 1 { return basement }
        return nil
    }
}

extension Project {
    /// Names a loft and a basement for what they are (LevelNames). Returns a note for each one renamed.
    @discardableResult
    public mutating func nameLoftsAndBasements() -> [String] {
        let built = floors.filter { !$0.walls.isEmpty }
        guard built.count >= 2 else { return [] }
        let top = built.map(\.level).max() ?? 0
        var notes: [String] = []
        for i in floors.indices where !floors[i].walls.isEmpty {
            let f = floors[i]
            let under = built.filter { $0.level < f.level }.max { $0.level < $1.level }
            let real = f.rooms.filter { !$0.isSection && !$0.isVoid }
            let raked = real.isEmpty ? 0 : Double(real.filter { $0.rakedCeiling != nil }.count) / Double(real.count)
            guard let name = LevelNames.name(level: f.level, current: f.name, area: f.internalArea, below: under?.internalArea,
                                             isTop: f.level == top, raked: raked, garage: f.rooms.contains { $0.kind == .garage },
                                             windows: f.openings.contains { $0.kind == .window }) else { continue }
            notes.append("\(f.name) named \(name)")
            floors[i].name = name
        }
        return notes
    }
}
