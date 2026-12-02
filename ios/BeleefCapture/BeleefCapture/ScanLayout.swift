import Foundation

struct ScanSeg {
    var x1: Double
    var y1: Double
    var x2: Double
    var y2: Double
}

struct ScanMark {
    var kind: String
    var x: Double
    var y: Double
    var w: Double
    var d: Double
}

struct ScanSection {
    var x: Double
    var y: Double
    var kind: String
}

/// Turns one captured floor into a room for every enclosed face.
enum ScanLayout {
    static func rooms(
        walls: [ScanSeg],
        doors: [ScanSeg],
        windows: [ScanSeg],
        objects: [ScanMark],
        sections: [ScanSection],
        floor: String
    ) -> [PlanRoom] {
        let faces = roomFaces(walls, tol: 0.38)
        guard !faces.isEmpty else { return [] }
        return faces.enumerated().map { index, ring in
            let bounds = boundsOf(ring)
            let measured = orientedSize(ring)
            let insideObjects = objects.filter { pointInside($0.x, $0.y, ring) }
            let section = sections.first { pointInside($0.x, $0.y, ring) }
                ?? sections.min { distance($0.x, $0.y, ring) < distance($1.x, $1.y, ring) }
            let kinds = insideObjects.map(\.kind)
            let fromObjects = PlanGeometry.kind(for: kinds)
            let fromSection = section?.kind
            let kind = (fromSection == nil || fromSection == "room") ? fromObjects : fromSection!
            let openings = (doors.map { ($0, "door") } + windows.map { ($0, "window") }).compactMap { seg, name -> PlanOpening? in
                let mx = (seg.x1 + seg.x2) / 2
                let my = (seg.y1 + seg.y2) / 2
                guard nearEdge(mx, my, ring) else { return nil }
                return PlanOpening(kind: name, x1: seg.x1, y1: seg.y1, x2: seg.x2, y2: seg.y2)
            }
            let fixtures = insideObjects.map {
                PlanFixture(kind: $0.kind, x: $0.x, y: $0.y, w: max(0.4, $0.w), d: max(0.4, $0.d))
            }
            return PlanRoom(
                id: "scan-\(index)",
                name: "",
                kind: kind,
                floor: floor,
                x: bounds.minX,
                y: bounds.minY,
                width: measured.width,
                depth: measured.depth,
                objects: kinds,
                confidence: PlanGeometry.confidence(objectCount: kinds.count, openWall: false),
                polygon: ring.map { PlanPoint(x: $0.x, y: $0.y) },
                openings: openings,
                fixtures: fixtures
            )
        }
    }

    /// Width and depth along the room's longest wall, not the axis-aligned box.
    static func orientedSize(_ ring: [PlanPoint]) -> (width: Double, depth: Double, angle: CGFloat) {
        guard ring.count >= 2 else { return (0, 0, 0) }
        var best = 0.0
        var ux = 1.0
        var uy = 0.0
        for index in ring.indices {
            let a = ring[index]
            let b = ring[(index + 1) % ring.count]
            let len = hypot(b.x - a.x, b.y - a.y)
            if len > best {
                best = len
                ux = (b.x - a.x) / len
                uy = (b.y - a.y) / len
            }
        }
        func span(_ x: Double, _ y: Double) -> Double {
            var minV = Double.infinity
            var maxV = -Double.infinity
            for point in ring {
                let t = point.x * x + point.y * y
                minV = min(minV, t)
                maxV = max(maxV, t)
            }
            return maxV - minV
        }
        let along = span(ux, uy)
        let across = span(-uy, ux)
        if along >= across { return (along, across, CGFloat(atan2(uy, ux))) }
        return (across, along, CGFloat(atan2(ux, -uy)))
    }

    private static func boundsOf(_ ring: [PlanPoint]) -> (minX: Double, minY: Double, width: Double, height: Double) {
        let xs = ring.map(\.x)
        let ys = ring.map(\.y)
        let minX = xs.min() ?? 0
        let minY = ys.min() ?? 0
        return (minX, minY, (xs.max() ?? minX) - minX, (ys.max() ?? minY) - minY)
    }

    private static func distance(_ x: Double, _ y: Double, _ ring: [PlanPoint]) -> Double {
        let cx = ring.map(\.x).reduce(0, +) / Double(ring.count)
        let cy = ring.map(\.y).reduce(0, +) / Double(ring.count)
        return hypot(x - cx, y - cy)
    }

    private static func nearEdge(_ x: Double, _ y: Double, _ ring: [PlanPoint]) -> Bool {
        for index in ring.indices {
            let a = ring[index]
            let b = ring[(index + 1) % ring.count]
            let dx = b.x - a.x
            let dy = b.y - a.y
            let len2 = dx * dx + dy * dy
            if len2 < 1e-6 { continue }
            let t = max(0, min(1, ((x - a.x) * dx + (y - a.y) * dy) / len2))
            let px = a.x + dx * t
            let py = a.y + dy * t
            if hypot(x - px, y - py) < 0.55 { return true }
        }
        return false
    }

    private static func pointInside(_ x: Double, _ y: Double, _ ring: [PlanPoint]) -> Bool {
        var inside = false
        var j = ring.count - 1
        for i in ring.indices {
            let a = ring[i]
            let b = ring[j]
            let hit = (a.y > y) != (b.y > y) && x < (b.x - a.x) * (y - a.y) / ((b.y - a.y) == 0 ? 1e-9 : (b.y - a.y)) + a.x
            if hit { inside.toggle() }
            j = i
        }
        return inside
    }

    /// Same left-hand walk as processor/src/scan-faces.ts.
    static func roomFaces(_ walls: [ScanSeg], tol: Double) -> [[PlanPoint]] {
        var canon: [PlanPoint] = []
        func indexOf(_ x: Double, _ y: Double) -> Int {
            for (index, point) in canon.enumerated() where hypot(point.x - x, point.y - y) <= tol {
                return index
            }
            canon.append(PlanPoint(x: x, y: y))
            return canon.count - 1
        }
        struct Edge { var a: Int; var b: Int }
        var edges: [Edge] = []
        for wall in walls {
            let a = indexOf(wall.x1, wall.y1)
            let b = indexOf(wall.x2, wall.y2)
            if a != b { edges.append(Edge(a: a, b: b)) }
        }
        var grew = true
        while grew {
            grew = false
            var next: [Edge] = []
            for edge in edges {
                let a = canon[edge.a]
                let b = canon[edge.b]
                let dx = b.x - a.x
                let dy = b.y - a.y
                let len2 = dx * dx + dy * dy
                var hit = -1
                var hitT = 2.0
                if len2 > 1e-8 {
                    for index in canon.indices where index != edge.a && index != edge.b {
                        let t = ((canon[index].x - a.x) * dx + (canon[index].y - a.y) * dy) / len2
                        if t <= 0.04 || t >= 0.96 { continue }
                        let px = a.x + dx * t
                        let py = a.y + dy * t
                        if hypot(canon[index].x - px, canon[index].y - py) <= tol && t < hitT {
                            hit = index
                            hitT = t
                        }
                    }
                }
                if hit >= 0 {
                    next.append(Edge(a: edge.a, b: hit))
                    next.append(Edge(a: hit, b: edge.b))
                    grew = true
                } else {
                    next.append(edge)
                }
            }
            edges = next
        }
        var unique: [String: Edge] = [:]
        for edge in edges {
            let key = edge.a < edge.b ? "\(edge.a)|\(edge.b)" : "\(edge.b)|\(edge.a)"
            if unique[key] == nil {
                unique[key] = edge.a < edge.b ? edge : Edge(a: edge.b, b: edge.a)
            }
        }
        let undirected = Array(unique.values)
        var adj = Array(repeating: [Int](), count: canon.count)
        for edge in undirected {
            adj[edge.a].append(edge.b)
            adj[edge.b].append(edge.a)
        }
        for index in adj.indices {
            let origin = canon[index]
            adj[index].sort {
                atan2(canon[$0].y - origin.y, canon[$0].x - origin.x) < atan2(canon[$1].y - origin.y, canon[$1].x - origin.x)
            }
        }
        func nextHop(from: Int, via: Int) -> Int {
            let list = adj[via]
            guard let at = list.firstIndex(of: from), !list.isEmpty else { return from }
            return list[(at - 1 + list.count) % list.count]
        }
        var used = Set<String>()
        var faces: [[PlanPoint]] = []
        for edge in undirected {
            for (startA, startB) in [(edge.a, edge.b), (edge.b, edge.a)] {
                let seed = "\(startA)>\(startB)"
                if used.contains(seed) { continue }
                var ring: [Int] = []
                var u = startA
                var v = startB
                for _ in 0..<80 {
                    let key = "\(u)>\(v)"
                    if used.contains(key) { break }
                    used.insert(key)
                    ring.append(u)
                    let w = nextHop(from: u, via: v)
                    u = v
                    v = w
                    if u == startA && v == startB { break }
                }
                guard ring.count >= 3 else { continue }
                let poly = ring.map { canon[$0] }
                if signedArea(poly) > 1.2 { faces.append(poly) }
            }
        }
        return faces
    }

    /// Rebuild rooms from a saved structure.json. Does not modify the file.
    static func rooms(fromJSON data: Data, floor: String) -> [PlanRoom] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let structure = (root as? [String: Any])?["structure"] ?? root
        let body = structure as? [String: Any]
        let captured = (body?["rooms"] as? [[String: Any]]) ?? []
        var walls: [ScanSeg] = []
        var doors: [ScanSeg] = []
        var windows: [ScanSeg] = []
        var objects: [ScanMark] = []
        var sections: [ScanSection] = []
        for room in captured {
            walls.append(contentsOf: segments(room["walls"]))
            doors.append(contentsOf: segments(room["doors"]))
            windows.append(contentsOf: segments(room["windows"]))
            for object in room["objects"] as? [[String: Any]] ?? [] {
                guard let point = origin(object["transform"]) else { continue }
                let dimensions = numbers(object["dimensions"])
                objects.append(ScanMark(
                    kind: categoryName(object["category"]),
                    x: point.x,
                    y: point.z,
                    w: dimensions.first ?? 0.6,
                    d: dimensions.count > 2 ? dimensions[2] : 0.6
                ))
            }
            for section in room["sections"] as? [[String: Any]] ?? [] {
                let center = numbers(section["center"])
                guard center.count >= 3, let label = section["label"] as? String else { continue }
                sections.append(ScanSection(x: center[0], y: center[2], kind: sectionKind(label)))
            }
        }
        return rooms(walls: walls, doors: doors, windows: windows, objects: objects, sections: sections, floor: floor)
    }

    private static func segments(_ value: Any?) -> [ScanSeg] {
        (value as? [[String: Any]] ?? []).compactMap { surface in
            guard let point = origin(surface["transform"]), let axis = xAxis(surface["transform"]) else { return nil }
            let dimensions = numbers(surface["dimensions"])
            guard let width = dimensions.first else { return nil }
            let half = width / 2
            return ScanSeg(
                x1: point.x - axis.x * half,
                y1: point.z - axis.z * half,
                x2: point.x + axis.x * half,
                y2: point.z + axis.z * half
            )
        }
    }

    private static func numbers(_ value: Any?) -> [Double] {
        if let list = value as? [Double] { return list }
        if let list = value as? [NSNumber] { return list.map(\.doubleValue) }
        if let list = value as? [Any] { return list.compactMap { ($0 as? NSNumber)?.doubleValue } }
        return []
    }

    private static func origin(_ value: Any?) -> (x: Double, z: Double)? {
        let transform = numbers(value)
        guard transform.count >= 16 else { return nil }
        return (transform[12], transform[14])
    }

    private static func xAxis(_ value: Any?) -> (x: Double, z: Double)? {
        let transform = numbers(value)
        guard transform.count >= 16 else { return nil }
        let length = hypot(transform[0], transform[2])
        guard length > 0 else { return nil }
        return (transform[0] / length, transform[2] / length)
    }

    private static func categoryName(_ value: Any?) -> String {
        if let name = value as? String { return name }
        if let object = value as? [String: Any], let name = object.keys.first { return name }
        return "object"
    }

    private static func sectionKind(_ label: String) -> String {
        switch label {
        case "bathroom": return "bathroom"
        case "bedroom": return "bedroom"
        case "diningRoom": return "dining"
        case "kitchen": return "kitchen"
        case "livingRoom": return "living"
        case "laundryRoom": return "laundry"
        case "storage": return "wir"
        default: return "room"
        }
    }

    private static func signedArea(_ ring: [PlanPoint]) -> Double {
        var area = 0.0
        for index in ring.indices {
            let a = ring[index]
            let b = ring[(index + 1) % ring.count]
            area += a.x * b.y - b.x * a.y
        }
        return area / 2
    }
}
