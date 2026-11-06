import Foundation

struct PlanIssue: Equatable {
    var code: String
    var message: String
}

/// Same squaring and checks as processor/src/plan-geometry.ts.
enum PlanGeometry {
    static func round1(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    static func square(rooms: [PlanRoom]) -> [PlanRoom] {
        rooms.map { room in
            var copy = room
            copy.x = round1(room.x)
            copy.y = round1(room.y)
            copy.width = max(0.6, round1(room.width))
            copy.depth = max(0.6, round1(room.depth))
            return copy
        }
    }

    static func square(walls: [ReviewWall]) -> [ReviewWall] {
        closeGaps(alignParallels(walls.map(snap)))
    }

    static func kind(for objects: [String], vision: [String] = []) -> String {
        let text = (objects + vision).joined(separator: " ").lowercased()
        if text.contains("bed") { return "bedroom" }
        if text.contains("toilet") || text.contains("bathtub") || text.contains("bath") { return "bathroom" }
        if text.contains("stove") || text.contains("oven") || text.contains("refrigerator") || text.contains("fridge") || text.contains("dishwasher") { return "kitchen" }
        if text.contains("washer") || text.contains("laundry") { return "laundry" }
        if text.contains("sofa") || text.contains("couch") { return "living" }
        if text.contains("table") || text.contains("dining") { return "dining" }
        if text.contains("stairs") { return "hall" }
        return "room"
    }

    static func confidence(objectCount: Int, openWall: Bool) -> Double {
        if openWall { return 0.45 }
        if objectCount == 0 { return 0.62 }
        if objectCount == 1 { return 0.8 }
        return 0.93
    }

    static func issues(rooms: [PlanRoom], walls: [ReviewWall], statedInternal: Double?) -> [PlanIssue] {
        var found: [PlanIssue] = []
        let indoors = rooms.filter { !$0.outdoor && !$0.garage }
        for index in indoors.indices {
            for other in indoors.indices where other > index {
                let left = indoors[index]
                let right = indoors[other]
                guard left.floor == right.floor, overlaps(left, right) else { continue }
                let leftName = left.name.isEmpty ? "A room" : left.name
                let rightName = right.name.isEmpty ? "another room" : right.name
                found.append(PlanIssue(code: "overlap", message: "\(leftName) overlaps \(rightName)."))
            }
        }
        if walls.contains(where: \.gap) {
            found.append(PlanIssue(code: "open-wall", message: "A wall is open. Rescan that spot."))
        }
        let total = round1(indoors.reduce(0.0) { $0 + $1.area })
        if let stated = statedInternal, abs(stated - total) > 0.5 {
            found.append(PlanIssue(code: "area", message: String(format: "Internal area %.1f m² does not match the rooms (%.1f m²).", stated, total)))
        }
        var seen: [String: PlanRoom] = [:]
        for room in rooms {
            if room.confidence < 0.7, !room.name.isEmpty {
                found.append(PlanIssue(code: "confidence", message: "\(room.name) is a weak read."))
            }
            guard !room.name.isEmpty else { continue }
            let key = "\(room.floor)|\(room.name.lowercased())"
            if let other = seen[key] {
                found.append(PlanIssue(code: "label", message: "\(room.name) is used twice on \(room.floor)."))
                let dx = (room.x + room.width / 2) - (other.x + other.width / 2)
                let dy = (room.y + room.depth / 2) - (other.y + other.depth / 2)
                if hypot(dx, dy) < 0.4 {
                    found.append(PlanIssue(code: "label-collision", message: "\(room.name) sits on \(other.name)."))
                }
            } else {
                seen[key] = room
            }
        }
        return found
    }

    private static func overlaps(_ a: PlanRoom, _ b: PlanRoom) -> Bool {
        let overlapX = min(a.x + a.width, b.x + b.width) - max(a.x, b.x)
        let overlapY = min(a.y + a.depth, b.y + b.depth) - max(a.y, b.y)
        return overlapX > 0.05 && overlapY > 0.05
    }

    private static func snap(_ wall: ReviewWall) -> ReviewWall {
        let dx = wall.x2 - wall.x1
        let dy = wall.y2 - wall.y1
        let length = hypot(dx, dy)
        var copy = wall
        if length < 0.05 {
            copy.x1 = round1(wall.x1)
            copy.y1 = round1(wall.y1)
            copy.x2 = round1(wall.x2)
            copy.y2 = round1(wall.y2)
            return copy
        }
        let angle = atan2(dy, dx) * 180 / .pi
        let targets = [0.0, 90.0, -90.0, 180.0, -180.0]
        var best = targets[0]
        var bestAbs = abs(wrap(angle - best))
        for target in targets {
            let diff = abs(wrap(angle - target))
            if diff < bestAbs {
                best = target
                bestAbs = diff
            }
        }
        copy.x1 = round1(wall.x1)
        copy.y1 = round1(wall.y1)
        if bestAbs > 8.0 {
            copy.x2 = round1(wall.x2)
            copy.y2 = round1(wall.y2)
            return copy
        }
        let rad = best * .pi / 180
        copy.x2 = round1(wall.x1 + cos(rad) * length)
        copy.y2 = round1(wall.y1 + sin(rad) * length)
        return copy
    }

    private static func wrap(_ degrees: Double) -> Double {
        var value = degrees
        while value > 180 { value -= 360 }
        while value < -180 { value += 360 }
        return value
    }

    private static func alignParallels(_ walls: [ReviewWall]) -> [ReviewWall] {
        var next = walls
        for index in next.indices {
            for other in next.indices where other > index {
                var left = next[index]
                var right = next[other]
                let leftHoriz = abs(left.y1 - left.y2) < 0.02
                let rightHoriz = abs(right.y1 - right.y2) < 0.02
                let leftVert = abs(left.x1 - left.x2) < 0.02
                let rightVert = abs(right.x1 - right.x2) < 0.02
                if leftHoriz, rightHoriz, abs(left.y1 - right.y1) > 0, abs(left.y1 - right.y1) <= 0.12 {
                    let y = round1((left.y1 + right.y1) / 2)
                    left.y1 = y
                    left.y2 = y
                    right.y1 = y
                    right.y2 = y
                    next[index] = left
                    next[other] = right
                }
                if leftVert, rightVert, abs(left.x1 - right.x1) > 0, abs(left.x1 - right.x1) <= 0.12 {
                    let x = round1((left.x1 + right.x1) / 2)
                    left.x1 = x
                    left.x2 = x
                    right.x1 = x
                    right.x2 = x
                    next[index] = left
                    next[other] = right
                }
            }
        }
        return next
    }

    private static func closeGaps(_ walls: [ReviewWall]) -> [ReviewWall] {
        var raw: [(Double, Double)] = []
        for wall in walls {
            raw.append((wall.x1, wall.y1))
            raw.append((wall.x2, wall.y2))
        }
        var canon = raw
        var used = Set<Int>()
        for index in raw.indices where !used.contains(index) {
            var cluster = [index]
            for other in raw.indices where other > index && !used.contains(other) {
                if hypot(raw[index].0 - raw[other].0, raw[index].1 - raw[other].1) <= 0.15 {
                    cluster.append(other)
                }
            }
            guard cluster.count > 1 else { continue }
            let x = round1(cluster.reduce(0.0) { $0 + raw[$1].0 } / Double(cluster.count))
            let y = round1(cluster.reduce(0.0) { $0 + raw[$1].1 } / Double(cluster.count))
            for member in cluster {
                canon[member] = (x, y)
                used.insert(member)
            }
        }
        var cursor = 0
        return walls.map { wall in
            let start = canon[cursor]
            cursor += 1
            let end = canon[cursor]
            cursor += 1
            var copy = wall
            copy.x1 = start.0
            copy.y1 = start.1
            copy.x2 = end.0
            copy.y2 = end.1
            return copy
        }
    }
}
