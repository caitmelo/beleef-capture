import Foundation

/// What the LiDAR mesh says about each 10 cm square of floor, seen from above: is there floor, is
/// there a ceiling over it, how tall is what stands there, and was glass seen. The scanner's own
/// walls can't tell a balcony from a bedroom through a glass door; this can.
public struct MeshGrid: Sendable, Equatable {
    public struct Level: Sendable, Equatable {
        /// Height of this level's floor in the scan's axes.
        public var floorY: Double
        public var minX: Int
        public var minZ: Int
        public var cols: Int
        public var rows: Int
        /// One byte a cell, row by row. See the `MeshGrid.floor` bits.
        public var flags: [UInt8]
        /// The top of the tallest upright surface in the cell above the floor, in tenths of a metre. 0 = none.
        public var tops: [UInt8]

        public init(floorY: Double, minX: Int, minZ: Int, cols: Int, rows: Int, flags: [UInt8], tops: [UInt8]) {
            self.floorY = floorY
            self.minX = minX
            self.minZ = minZ
            self.cols = cols
            self.rows = rows
            self.flags = flags
            self.tops = tops
        }

        func index(_ ix: Int, _ iz: Int) -> Int? {
            let c = ix - minX, r = iz - minZ
            guard c >= 0, r >= 0, c < cols, r < rows else { return nil }
            return r * cols + c
        }

        /// The bits of a cell and of the cells within `reach` of it, joined. The mesh has small
        /// holes, so one cell alone says too little.
        func bits(_ ix: Int, _ iz: Int, reach: Int = 1) -> UInt8 {
            var out: UInt8 = 0
            for dz in -reach...reach {
                for dx in -reach...reach {
                    if let i = index(ix + dx, iz + dz) { out |= flags[i] }
                }
            }
            return out
        }

        func top(_ ix: Int, _ iz: Int) -> Double {
            var best: UInt8 = 0
            for dz in -1...1 {
                for dx in -1...1 {
                    if let i = index(ix + dx, iz + dz) { best = max(best, tops[i]) }
                }
            }
            return Double(best) / 10
        }
    }

    public static let floor: UInt8 = 1
    public static let ceiling: UInt8 = 2
    public static let glass: UInt8 = 4
    /// Something with a top between knee and chest height: furniture, a bench, a stair tread.
    public static let clutter: UInt8 = 8

    public var cell: Double
    public var levels: [Level]

    public init(cell: Double = 0.1, levels: [Level] = []) {
        self.cell = cell
        self.levels = levels
    }

    public func cellIndex(_ p: Point2) -> (Int, Int) {
        (Int((p.x / cell).rounded(.down)), Int((p.y / cell).rounded(.down)))
    }

    /// The level whose floor is nearest a height, within reach.
    public func level(nearFloorY y: Double, within reach: Double = 0.7) -> Level? {
        guard let best = levels.min(by: { abs($0.floorY - y) < abs($1.floorY - y) }), abs(best.floorY - y) <= reach else { return nil }
        return best
    }

    // MARK: Saved with the scan

    public var json: [String: Any] {
        [
            "cell": cell,
            "levels": levels.map { l -> [String: Any] in
                ["floorY": l.floorY, "minX": l.minX, "minZ": l.minZ, "cols": l.cols, "rows": l.rows,
                 "flags": Data(l.flags).base64EncodedString(), "tops": Data(l.tops).base64EncodedString()]
            },
        ]
    }

    public init?(json: Any?) {
        guard let body = json as? [String: Any], let cell = (body["cell"] as? NSNumber)?.doubleValue, cell > 0.01,
              let items = body["levels"] as? [[String: Any]] else { return nil }
        var levels: [Level] = []
        for item in items {
            guard let floorY = (item["floorY"] as? NSNumber)?.doubleValue,
                  let minX = (item["minX"] as? NSNumber)?.intValue, let minZ = (item["minZ"] as? NSNumber)?.intValue,
                  let cols = (item["cols"] as? NSNumber)?.intValue, let rows = (item["rows"] as? NSNumber)?.intValue,
                  cols > 0, rows > 0, cols * rows <= 4_000_000,
                  let f = (item["flags"] as? String).flatMap({ Data(base64Encoded: $0) }),
                  let t = (item["tops"] as? String).flatMap({ Data(base64Encoded: $0) }),
                  f.count == cols * rows, t.count == cols * rows else { continue }
            levels.append(Level(floorY: floorY, minX: minX, minZ: minZ, cols: cols, rows: rows, flags: [UInt8](f), tops: [UInt8](t)))
        }
        guard !levels.isEmpty else { return nil }
        self.cell = cell
        self.levels = levels
    }
}

/// Collects mesh samples while scanning. Each column of space above a 10 cm square remembers, in
/// 20 cm steps of height, what kinds of surface were seen there. Cheap to add to, and adding the
/// same surface twice changes nothing.
public struct MeshColumns: Sendable {
    public enum Kind: Sendable { case floor, up, down, upright, glass }

    struct Column {
        var floor: UInt64 = 0
        var up: UInt64 = 0
        var down: UInt64 = 0
        var side: UInt64 = 0
        var glass: UInt64 = 0
    }

    public let cell = 0.1
    public let band = 0.2
    var originY: Double?
    var columns: [Int64: Column] = [:]
    public private(set) var samples = 0

    public init() {}

    static func key(_ ix: Int, _ iz: Int) -> Int64 { (Int64(ix) << 32) | Int64(UInt32(truncatingIfNeeded: iz)) }
    static func unkey(_ k: Int64) -> (Int, Int) { (Int(k >> 32), Int(Int32(truncatingIfNeeded: k))) }

    /// `x`, `y`, `z` in the scan's axes, y up.
    public mutating func add(x: Double, y: Double, z: Double, kind: Kind) {
        guard x.isFinite, y.isFinite, z.isFinite, abs(x) < 500, abs(z) < 500 else { return }
        if originY == nil { originY = y - 6.4 }
        let b = Int(((y - (originY ?? 0)) / band).rounded(.down))
        guard b >= 0, b < 64 else { return }
        let bit = UInt64(1) << UInt64(b)
        let k = Self.key(Int((x / cell).rounded(.down)), Int((z / cell).rounded(.down)))
        var c = columns[k] ?? Column()
        switch kind {
        case .floor: c.floor |= bit; c.up |= bit
        case .up: c.up |= bit
        case .down: c.down |= bit
        case .upright: c.side |= bit
        case .glass: c.glass |= bit; c.side |= bit
        }
        columns[k] = c
        samples += 1
    }

    /// The floor heights seen (as steps of height), lowest first: the heights where most floor is.
    func floorBands() -> [Int] {
        var counts = [Int](repeating: 0, count: 64)
        let classified = columns.values.contains { $0.floor != 0 }
        for c in columns.values {
            var bits = classified ? c.floor : c.up
            while bits != 0 {
                counts[bits.trailingZeroBitCount] += 1
                bits &= bits - 1
            }
        }
        guard let peak = counts.max(), peak >= 50 else { return [] }
        var out: [Int] = []
        // Biggest first, each at least 2 m from the ones already taken.
        for b in counts.indices.sorted(by: { counts[$0] > counts[$1] }) {
            guard counts[b] * 4 >= peak else { break }
            if out.allSatisfy({ abs($0 - b) >= 10 }) { out.append(b) }
            if out.count >= 6 { break }
        }
        return out.sorted()
    }

    /// The finished grid, one layer a level.
    public func grid() -> MeshGrid? {
        guard let originY, !columns.isEmpty else { return nil }
        let floors = floorBands()
        guard !floors.isEmpty else { return nil }
        let classified = columns.values.contains { $0.floor != 0 }
        var levels: [MeshGrid.Level] = []
        for (n, fb) in floors.enumerated() {
            let next = n + 1 < floors.count ? floors[n + 1] : 64
            func mask(_ lo: Int, _ hi: Int) -> UInt64 {
                let a = max(0, lo), b = min(63, hi)
                guard a <= b else { return 0 }
                var m: UInt64 = 0
                for i in a...b { m |= UInt64(1) << UInt64(i) }
                return m
            }
            let floorMask = mask(fb - 1, fb + 1)
            let ceilingMask = mask(fb + 9, min(next - 1, fb + 26))
            let glassMask = mask(fb + 2, fb + 11)
            let clutterMask = mask(fb + 2, fb + 6)
            let sideTop = min(next - 1, fb + 22)
            let sideMask = mask(fb + 1, sideTop)
            var cells: [(Int, Int, UInt8, UInt8)] = []
            var loX = Int.max, loZ = Int.max, hiX = Int.min, hiZ = Int.min
            for (k, c) in columns {
                var f: UInt8 = 0
                if ((classified ? c.floor : c.up) & floorMask) != 0 { f |= MeshGrid.floor }
                if (c.down & ceilingMask) != 0 { f |= MeshGrid.ceiling }
                if (c.glass & glassMask) != 0 { f |= MeshGrid.glass }
                if (c.up & clutterMask) != 0 { f |= MeshGrid.clutter }
                var top: UInt8 = 0
                let side = c.side & sideMask
                if side != 0 {
                    let highest = 63 - side.leadingZeroBitCount
                    top = UInt8(min(255, max(1, (highest - fb + 1) * 2)))
                }
                guard f != 0 || top != 0 else { continue }
                let (ix, iz) = Self.unkey(k)
                cells.append((ix, iz, f, top))
                loX = min(loX, ix); hiX = max(hiX, ix); loZ = min(loZ, iz); hiZ = max(hiZ, iz)
            }
            guard !cells.isEmpty else { continue }
            let cols = hiX - loX + 1, rows = hiZ - loZ + 1
            guard cols * rows <= 4_000_000 else { continue }
            var flags = [UInt8](repeating: 0, count: cols * rows)
            var tops = [UInt8](repeating: 0, count: cols * rows)
            for (ix, iz, f, top) in cells {
                let i = (iz - loZ) * cols + (ix - loX)
                flags[i] = f
                tops[i] = top
            }
            levels.append(MeshGrid.Level(floorY: originY + (Double(fb) + 0.5) * band, minX: loX, minZ: loZ,
                                         cols: cols, rows: rows, flags: flags, tops: tops))
        }
        return levels.isEmpty ? nil : MeshGrid(cell: cell, levels: levels)
    }
}

/// Something the app worked out from the mesh and put on the plan, waiting for one tap: keep or remove.
public struct PlanCheck: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// "balcony", "glass", "void", or "feature" (something seen in the video; `roomID` is its icon).
    public var kind: String
    public var text: String
    public var wallID: UUID?
    public var roomID: UUID?

    public init(id: UUID = UUID(), kind: String, text: String, wallID: UUID? = nil, roomID: UUID? = nil) {
        self.id = id
        self.kind = kind
        self.text = text
        self.wallID = wallID
        self.roomID = roomID
    }
}

extension PlanTransform {
    /// A point on the plan back in the scan's own coordinates.
    public func unapply(_ p: Point2) -> Point2 {
        let cs = cos(-angle), sn = sin(-angle)
        let d = p + shift - pivot
        return pivot + Point2(d.x * cs - d.y * sn, d.x * sn + d.y * cs)
    }
}

/// Uses the mesh grid to tell inside from outside on a finished floor: balconies split off at the
/// line where the ceiling stops, glass put in where glass was seen and no wall was, balustrades
/// marked low, and holes in an upper floor drawn as voids.
public enum MeshGridPass {
    public struct Outcome: Sendable, Equatable {
        public var balconies = 0
        public var glassWalls = 0
        public var lowWalls = 0
        public var voids = 0
        public init() {}
    }

    struct Sample {
        var p: Point2
        var flags: UInt8
    }

    /// The grid as seen from the plan: flags at a point on the plan.
    struct GridView {
        var grid: MeshGrid
        var level: MeshGrid.Level
        var transform: PlanTransform

        func cell(_ p: Point2) -> (Int, Int) { grid.cellIndex(transform.unapply(p)) }
        func flags(_ p: Point2, reach: Int = 1) -> UInt8 {
            let (ix, iz) = cell(p)
            return level.bits(ix, iz, reach: reach)
        }
        func top(_ p: Point2) -> Double {
            let (ix, iz) = cell(p)
            return level.top(ix, iz)
        }
    }

    static func samples(in poly: [Point2], view: GridView, step: Double = 0.1) -> [Sample] {
        guard poly.count >= 3 else { return [] }
        let xs = poly.map(\.x), ys = poly.map(\.y)
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return [] }
        guard (x1 - x0) * (y1 - y0) < 2500 else { return [] }
        var out: [Sample] = []
        var y = y0 + step / 2
        while y < y1 {
            var x = x0 + step / 2
            while x < x1 {
                let p = Point2(x, y)
                if Geometry.contains(poly, p) { out.append(Sample(p: p, flags: view.flags(p))) }
                x += step
            }
            y += step
        }
        return out
    }

    /// Ceiling over the middle of a room with open floor beyond it on two opposite sides: a sloped
    /// attic, whose ceiling drops below what the mesh reads near the walls. Never a balcony.
    static func ceilingBetweenOpen(_ all: [Sample]) -> Bool {
        let covered = all.filter { $0.flags & MeshGrid.floor != 0 && $0.flags & MeshGrid.ceiling != 0 }
        let open = all.filter { $0.flags & MeshGrid.floor != 0 && $0.flags & MeshGrid.ceiling == 0 }
        guard covered.count >= 100, open.count >= 40 else { return false }
        for axis in 0..<2 {
            let along: (Sample) -> Double = { axis == 0 ? $0.p.x : $0.p.y }
            guard let lo = covered.map(along).min(), let hi = covered.map(along).max() else { continue }
            let before = open.filter { along($0) < lo - 0.3 }.count
            let after = open.filter { along($0) > hi + 0.3 }.count
            if before >= 20 && after >= 20 { return true }
        }
        return false
    }

    /// Whether ceilings were captured well enough on this level to trust "no ceiling" as "outside".
    static func ceilingsSeen(_ level: MeshGrid.Level) -> Bool {
        var floor = 0, covered = 0
        for f in level.flags where f & MeshGrid.floor != 0 {
            floor += 1
            if f & MeshGrid.ceiling != 0 { covered += 1 }
        }
        return floor >= 200 && Double(covered) >= 0.4 * Double(floor)
    }

    struct Cut {
        var horizontal: Bool   // true: the line is x = at (runs up the page)
        var at: Double
        var outerIsHigh: Bool
        var score: Int
    }

    /// The best straight cut that leaves ceilinged floor on one side and open floor on the other.
    static func bestCut(_ samples: [Sample]) -> Cut? {
        let floored = samples.filter { $0.flags & MeshGrid.floor != 0 }
        guard floored.count >= 300 else { return nil }
        var best: Cut?
        for horizontal in [true, false] {
            let sorted = floored.sorted { (horizontal ? $0.p.x : $0.p.y) < (horizontal ? $1.p.x : $1.p.y) }
            let coords = sorted.map { horizontal ? $0.p.x : $0.p.y }
            let open = sorted.map { $0.flags & MeshGrid.ceiling == 0 ? 1 : 0 }
            var prefix = [0]
            for o in open { prefix.append(prefix[prefix.count - 1] + o) }
            let n = sorted.count
            guard let lo = coords.first, let hi = coords.last else { continue }
            var c = lo + 0.6
            while c <= hi - 0.6 {
                // Samples below the line.
                var a = 0, b = n
                while a < b {
                    let m = (a + b) / 2
                    if coords[m] < c { a = m + 1 } else { b = m }
                }
                let lowCount = a, highCount = n - a
                let lowOpen = prefix[a], highOpen = prefix[n] - prefix[a]
                for outerIsHigh in [true, false] {
                    let outerCount = outerIsHigh ? highCount : lowCount
                    let outerOpen = outerIsHigh ? highOpen : lowOpen
                    let innerCount = n - outerCount
                    let innerOpen = prefix[n] - outerOpen
                    // At least 1 m² outside and 2 m² inside, each side clearly one or the other.
                    guard outerCount >= 100, innerCount >= 200 else { continue }
                    guard Double(outerOpen) >= 0.85 * Double(outerCount),
                          Double(innerCount - innerOpen) >= 0.85 * Double(innerCount) else { continue }
                    let score = outerOpen + (innerCount - innerOpen) - (outerCount - outerOpen) - innerOpen
                    if best == nil || score > best!.score {
                        best = Cut(horizontal: horizontal, at: c, outerIsHigh: outerIsHigh, score: score)
                    }
                }
                c += 0.1
            }
        }
        return best
    }

    /// Applies everything to one floor. `upper` is true for any level above the lowest.
    @discardableResult
    public static func apply(to floor: inout Floor, grid: MeshGrid, level: MeshGrid.Level, transform: PlanTransform, upper: Bool) -> Outcome {
        var outcome = Outcome()
        // Once a floor: a rebuild or a second pass must not split the same balcony twice.
        guard floor.checks == nil else { return outcome }
        var checks: [PlanCheck] = []
        let view = GridView(grid: grid, level: level, transform: transform)

        outcome.lowWalls = markLowWalls(&floor, view: view)
        // Balconies first: glass on the line where the ceiling stops is the balcony's edge, and is drawn
        // as part of it. Glass found anywhere else becomes a glass wall after.
        if ceilingsSeen(level) {
            outcome.balconies = splitBalconies(&floor, view: view, checks: &checks)
        }
        outcome.glassWalls = addGlassBands(&floor, view: view, checks: &checks)
        if outcome.lowWalls > 0 { floor.markBalconies() }
        if upper { outcome.voids = addVoids(&floor, view: view, checks: &checks) }
        if outcome != Outcome() {
            floor.renumberRooms()
            floor.refreshApproximate()
        }
        // Names are settled now, so the lines read "Balcony outside Bed 2".
        for i in checks.indices where checks[i].kind == "balcony" {
            if let wid = checks[i].wallID {
                let inner = floor.rooms(besideWall: wid).first { $0.id != checks[i].roomID }
                if let inner, !inner.name.isEmpty { checks[i].text = "Balcony outside \(inner.name)" }
            }
        }
        floor.checks = checks
        return outcome
    }

    // MARK: Balustrades

    /// A wall the mesh shows is under 1.3 m in a storey of 2.2 m or more is a balustrade.
    static func markLowWalls(_ floor: inout Floor, view: GridView) -> Int {
        let heights = floor.walls.filter { !$0.isDivider }.map(\.height).sorted()
        guard !heights.isEmpty, heights[heights.count / 2] >= 2.2 else { return 0 }
        var marked = 0
        for i in floor.walls.indices where !floor.walls[i].isDivider && !floor.walls[i].isLow {
            guard case let (a, b)? = floor.ends(of: floor.walls[i]) else { continue }
            let length = a.distance(to: b)
            guard length >= 0.6 else { continue }
            var tops: [Double] = []
            var seen = 0, steps = 0
            var t = 0.15
            while t < length - 0.1 {
                let top = view.top(a + (b - a) * (t / length))
                steps += 1
                if top > 0 { seen += 1; tops.append(top) }
                t += 0.1
            }
            guard steps >= 4, seen * 2 >= steps else { continue }
            tops.sort()
            let median = tops[tops.count / 2]
            // Most of the wall has to be low, not just a sill under a window.
            let high = tops.filter { $0 >= 1.6 }.count
            if median < 1.3, high * 5 <= tops.count {
                floor.walls[i].height = max(0.6, median)
                marked += 1
            }
        }
        return marked
    }

    // MARK: Glass seen where no wall is

    static func addGlassBands(_ floor: inout Floor, view: GridView, checks: inout [PlanCheck]) -> Int {
        let level = view.level
        // Every glass cell, as a point on the plan.
        var points: [Point2] = []
        for r in 0..<level.rows {
            for c in 0..<level.cols where level.flags[r * level.cols + c] & MeshGrid.glass != 0 {
                let scan = Point2((Double(level.minX + c) + 0.5) * view.grid.cell, (Double(level.minZ + r) + 0.5) * view.grid.cell)
                points.append(view.transform.apply(scan))
            }
        }
        guard points.count >= 10, points.count < 200_000 else { return 0 }
        var added = 0
        var used = Set<Int>()
        for horizontal in [true, false] {
            // Bins 10 cm wide across the line's direction.
            var bins: [Int: [Int]] = [:]
            for (i, p) in points.enumerated() {
                bins[Int(((horizontal ? p.x : p.y) / 0.1).rounded()), default: []].append(i)
            }
            // Fullest first; equal ones in line order, so every run reads the glass the same way.
            for key in bins.keys.sorted(by: { a, b in
                let ca = bins[a]?.count ?? 0, cb = bins[b]?.count ?? 0
                return ca != cb ? ca > cb : a < b
            }) {
                guard added < 6 else { break }
                let members = ((bins[key - 1] ?? []) + (bins[key] ?? []) + (bins[key + 1] ?? [])).filter { !used.contains($0) }
                guard members.count >= 10 else { continue }
                let along = members.map { (horizontal ? points[$0].y : points[$0].x, $0) }.sorted { $0.0 < $1.0 }
                // Runs with no gap over 25 cm.
                var start = 0
                for j in 1...along.count {
                    if j < along.count, along[j].0 - along[j - 1].0 <= 0.25 { continue }
                    let run = Array(along[start..<j])
                    start = j
                    guard let first = run.first, let last = run.last else { continue }
                    let length = last.0 - first.0
                    guard length >= 1.2, Double(run.count) >= length / 0.1 * 0.6 else { continue }
                    let at = Double(key) * 0.1
                    let p = horizontal ? Point2(at, first.0) : Point2(first.0, at)
                    let q = horizontal ? Point2(at, last.0) : Point2(last.0, at)
                    let mid = (p + q) / 2
                    // A wall already runs here: the glass is a window or door in it.
                    let taken = floor.walls.contains { w in
                        guard case let (a, b)? = floor.ends(of: w) else { return false }
                        let d = (b - a).normalized, e = (q - p).normalized
                        guard abs(d.dot(e)) > 0.9 else { return false }
                        return Geometry.distance(from: mid, toSegment: a, b) < 0.35
                            || Geometry.distance(from: p, toSegment: a, b) < 0.25
                            || Geometry.distance(from: q, toSegment: a, b) < 0.25
                    }
                    for (_, i) in run { used.insert(i) }
                    // Glass standing loose in the middle of a room, near no wall at either end, is the room seen in a
                    // glass door or window, not a wall (164A Belmore Rd: three "glass walls" across the living room
                    // beside its sliding door, one later run on into the kitchen and tangling it).
                    guard !taken, !looseInRoom(p, q, floor) else { continue }
                    guard let id = floor.addWall(from: p, to: q, snap: 0.3),
                          let wi = floor.walls.firstIndex(where: { $0.id == id }) else { continue }
                    floor.walls[wi].isGlass = true
                    floor.adoptNewRooms()
                    checks.append(PlanCheck(kind: "glass", text: "Glass wall here", wallID: id))
                    added += 1
                }
            }
        }
        return added
    }

    /// A band of glass from `p` to `q` whose middle is inside a room (over 30 cm from its outline) and whose ends are
    /// both over 30 cm from every wall (dividers aside): it stands loose, so it is a reflection, not a wall.
    static func looseInRoom(_ p: Point2, _ q: Point2, _ floor: Floor) -> Bool {
        let mid = (p + q) / 2
        let inRoom = floor.rooms.contains { r in
            guard !r.isSection else { return false }
            let poly = floor.polygon(of: r)
            return poly.count >= 3 && Geometry.contains(poly, mid) && Geometry.distance(from: mid, toPolygon: poly) > 0.3
        }
        guard inRoom else { return false }
        func nearWall(_ x: Point2) -> Bool {
            floor.walls.contains { w in
                guard !w.isDivider, case let (a, b)? = floor.ends(of: w) else { return false }
                return Geometry.distance(from: x, toSegment: a, b) <= 0.3
            }
        }
        return !nearWall(p) && !nearWall(q)
    }

    // MARK: Balconies

    static func splitBalconies(_ floor: inout Floor, view: GridView, checks: inout [PlanCheck]) -> Int {
        var made = 0
        for roomID in floor.rooms.filter({ !$0.isSection && !$0.kind.isExternal && $0.voidSpace != true }).map(\.id) {
            guard let room = floor.rooms.first(where: { $0.id == roomID }) else { continue }
            // A room with a bed, a sofa or a robe in it is indoors, whatever the ceiling looks like.
            if floor.hasIndoorFurniture(room) { continue }
            let poly = floor.polygon(of: room)
            let all = samples(in: poly, view: view)
            let floored = all.filter { $0.flags & MeshGrid.floor != 0 }
            guard floored.count >= 100 else { continue }
            let open = floored.filter { $0.flags & MeshGrid.ceiling == 0 }
            // A sloped attic: the ceiling is there in the middle but too low to read along both sides.
            // A balcony is open on one side only.
            if ceilingBetweenOpen(all) { continue }

            // A whole room under open sky that the app could not name is a balcony.
            if Double(open.count) >= 0.85 * Double(floored.count) {
                if room.kind == .other, room.name.isEmpty || PlanNames.isAutomatic(room.name),
                   Double(floored.count) >= 0.6 * Double(all.count),
                   let i = floor.rooms.firstIndex(where: { $0.id == roomID }) {
                    floor.rooms[i].kind = .balcony
                    floor.rooms[i].name = ""
                    floor.rooms[i].showSize = true
                    checks.append(PlanCheck(kind: "balcony", text: "Balcony", roomID: roomID))
                    made += 1
                }
                continue
            }
            guard var cut = bestCut(all) else { continue }
            // Reading each cell with its neighbours pushes the edge of the ceiling out by a cell. Put it back.
            cut.at += cut.outerIsHigh ? -view.grid.cell : view.grid.cell

            // Onto a wall line or a door within 40 cm: that is where the glass really is.
            var lines: [Double] = []
            for w in floor.walls where !w.isDivider {
                guard case let (a, b)? = floor.ends(of: w) else { continue }
                if cut.horizontal, abs(a.x - b.x) < 0.06 { lines.append((a.x + b.x) / 2) }
                if !cut.horizontal, abs(a.y - b.y) < 0.06 { lines.append((a.y + b.y) / 2) }
            }
            for o in floor.openings where o.kind != .window {
                if let c = floor.center(of: o) { lines.append(cut.horizontal ? c.x : c.y) }
            }
            if let near = lines.min(by: { abs($0 - cut.at) < abs($1 - cut.at) }), abs(near - cut.at) <= 0.4 { cut.at = near }

            // A point on the line inside the room, then the room's own edge either way from it.
            let onLine = all.filter { abs((cut.horizontal ? $0.p.x : $0.p.y) - cut.at) <= 0.08 }
                .sorted { (cut.horizontal ? $0.p.y : $0.p.x) < (cut.horizontal ? $1.p.y : $1.p.x) }
            guard !onLine.isEmpty else { continue }
            let seedOther = cut.horizontal ? onLine[onLine.count / 2].p.y : onLine[onLine.count / 2].p.x
            let seed = cut.horizontal ? Point2(cut.at, seedOther) : Point2(seedOther, cut.at)
            let direction = cut.horizontal ? Point2(0, 1) : Point2(1, 0)
            guard Geometry.contains(poly, seed), let chord = floor.chord(of: room, through: seed, along: direction),
                  chord.0.distance(to: chord.1) >= 0.6 else { continue }

            let outerSamples = floored.filter { ((cut.horizontal ? $0.p.x : $0.p.y) > cut.at) == cut.outerIsHigh }
            guard !outerSamples.isEmpty else { continue }
            let outerCentre = outerSamples.reduce(Point2.zero) { $0 + $1.p } / Double(outerSamples.count)

            let before = floor
            guard let split = floor.splitRoom(roomID, from: chord.0, to: chord.1),
                  let wi = floor.walls.firstIndex(where: { $0.id == split.divider }) else { floor = before; continue }
            let parts = floor.rooms.filter { split.rooms.contains($0.id) }
            guard parts.count == 2 else { floor = before; continue }
            // The outer part is the one the open floor is in.
            var outer = parts[0]
            if !Geometry.contains(floor.polygon(of: parts[0]), outerCentre) { outer = parts[1] }
            guard let oi = floor.rooms.firstIndex(where: { $0.id == outer.id }) else { floor = before; continue }
            // The line is a real edge of the room: glass if glass was seen on it or a door is there.
            floor.walls[wi].isDivider = false
            floor.walls[wi].isAssumed = false
            floor.walls[wi].thickness = floor.walls.filter { !$0.isDivider && $0.id != split.divider }.map(\.thickness).max() ?? 0.11
            let glassSeen = onLine.filter { view.flags($0.p, reach: 2) & MeshGrid.glass != 0 }.count
            let doorNear = floor.openings.contains { o in
                guard o.kind != .window, let c = floor.center(of: o) else { return false }
                return abs((cut.horizontal ? c.x : c.y) - cut.at) <= 0.4
                    && Geometry.distance(from: c, toSegment: chord.0, chord.1) <= 0.6
            }
            if glassSeen * 4 >= onLine.count || doorNear {
                floor.walls[wi].isGlass = true
            } else {
                // Nothing solid was seen there: an open way through, not a wall to walk into.
                _ = floor.addOpening(.opening, near: (chord.0 + chord.1) / 2, within: 0.3)
            }
            floor.rooms[oi].kind = .balcony
            floor.rooms[oi].name = ""
            floor.rooms[oi].showSize = true
            checks.append(PlanCheck(kind: "balcony", text: "Balcony", wallID: split.divider, roomID: outer.id))
            made += 1
        }
        return made
    }

    // MARK: Voids

    /// A hole in an upper floor: at least a square metre inside a room where the mesh found no
    /// floor and nothing standing. Drawn as a void, for the user to keep or remove.
    static func addVoids(_ floor: inout Floor, view: GridView, checks: inout [PlanCheck]) -> Int {
        var made = 0
        let stairs = floor.icons.filter { $0.symbol.hasPrefix("stairs") }.map(\.position)
        let existing = floor.rooms.filter { $0.isVoid }.map { floor.polygon(of: $0) }
        let skyTrusted = ceilingsSeen(view.level)
        roomLoop: for room in floor.rooms where !room.isSection && room.voidSpace != true && !room.kind.isExternal && room.kind != .stairs {
            let poly = floor.polygon(of: room)
            let xs = poly.map(\.x), ys = poly.map(\.y)
            guard poly.count >= 3, let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { continue }
            let cols = Int(((x1 - x0) / 0.1).rounded(.up)), rows = Int(((y1 - y0) / 0.1).rounded(.up))
            guard cols >= 8, rows >= 8, cols * rows <= 250_000 else { continue }
            // Empty = inside the room, with no floor and nothing standing anywhere within 20 cm.
            var empty = [Bool](repeating: false, count: cols * rows)
            var inside = 0, emptyCount = 0
            for r in 0..<rows {
                for c in 0..<cols {
                    let p = Point2(x0 + (Double(c) + 0.5) * 0.1, y0 + (Double(r) + 0.5) * 0.1)
                    guard Geometry.contains(poly, p) else { continue }
                    inside += 1
                    guard Geometry.distance(from: p, toPolygon: poly) >= 0.25 else { continue }
                    if view.flags(p, reach: 2) & (MeshGrid.floor | MeshGrid.clutter) == 0 {
                        empty[r * cols + c] = true
                        emptyCount += 1
                    }
                }
            }
            // A room that is mostly empty was not scanned; that is not a void.
            guard emptyCount >= 60, emptyCount * 2 < inside else { continue }
            var seen = [Bool](repeating: false, count: cols * rows)
            for start in 0..<(cols * rows) where empty[start] && !seen[start] {
                var stack = [start]
                seen[start] = true
                var count = 0, openSky = 0, c0 = Int.max, c1 = Int.min, r0 = Int.max, r1 = Int.min
                while let i = stack.popLast() {
                    count += 1
                    let r = i / cols, c = i % cols
                    let cellPoint = Point2(x0 + (Double(c) + 0.5) * 0.1, y0 + (Double(r) + 0.5) * 0.1)
                    if view.flags(cellPoint, reach: 1) & MeshGrid.ceiling == 0 { openSky += 1 }
                    c0 = min(c0, c); c1 = max(c1, c); r0 = min(r0, r); r1 = max(r1, r)
                    for (dr, dc) in [(0, 1), (0, -1), (1, 0), (-1, 0)] {
                        let rr = r + dr, cc = c + dc
                        guard rr >= 0, cc >= 0, rr < rows, cc < cols else { continue }
                        let j = rr * cols + cc
                        if empty[j], !seen[j] { seen[j] = true; stack.append(j) }
                    }
                }
                // The core of the hole; its real edge is 20 cm further out each way.
                let lo = Point2(x0 + Double(c0) * 0.1 - 0.2, y0 + Double(r0) * 0.1 - 0.2)
                let hi = Point2(x0 + Double(c1 + 1) * 0.1 + 0.2, y0 + Double(r1 + 1) * 0.1 + 0.2)
                let box = Double((c1 - c0 + 1) * (r1 - r0 + 1))
                let area = (hi.x - lo.x) * (hi.y - lo.y)
                let centre = (lo + hi) / 2
                let byStairs = stairs.contains { $0.distance(to: centre) <= 3.0 }
                guard area >= 1.0, Double(count) >= 0.6 * box, byStairs || area >= 2.5 else { continue }
                if existing.contains(where: { Geometry.contains($0, centre) }) { continue }
                // No floor and no ceiling over it is outside, not a hole in the floor: a balcony the
                // mesh could not read the paving of. So is a narrow outer room behind a door.
                let underSky = skyTrusted && Double(openSky) >= 0.7 * Double(count)
                // An indoor room (a bed, a sofa, a robe in it) is never a balcony or a void: the gap is the scan's.
                if floor.hasIndoorFurniture(room) { continue roomLoop }
                if underSky || floor.looksLikeBalcony(room) {
                    if let i = floor.rooms.firstIndex(where: { $0.id == room.id }), floor.rooms[i].kind == .other,
                       floor.rooms[i].name.isEmpty || PlanNames.isAutomatic(floor.rooms[i].name) {
                        floor.rooms[i].kind = .balcony
                        floor.rooms[i].name = ""
                        floor.rooms[i].showSize = true
                        checks.append(PlanCheck(kind: "balcony", text: "Balcony", roomID: room.id))
                    }
                    continue roomLoop
                }
                guard let id = floor.addSection(from: lo, to: hi, name: "Void"),
                      let i = floor.rooms.firstIndex(where: { $0.id == id }) else { continue }
                floor.rooms[i].voidSpace = true
                checks.append(PlanCheck(kind: "void", text: byStairs ? "Void over the stairs" : "Void", roomID: id))
                made += 1
                if made >= 3 { return made }
            }
        }
        return made
    }
}

extension Floor {
    /// A small unnamed room on the outside of the home, reached through a door from another room:
    /// what a balcony looks like when the scanner could not see its floor.
    public func looksLikeBalcony(_ room: Room) -> Bool {
        guard room.kind == .other, !room.isSection, room.name.isEmpty || PlanNames.isAutomatic(room.name) else { return false }
        guard !hasIndoorFurniture(room) else { return false }
        let poly = polygon(of: room)
        guard let e = Geometry.orientedExtents(poly), e.width <= 2.2, Geometry.area(poly) <= 10 else { return false }
        let mine = walls(of: room).filter { !$0.isDivider }
        let outside = mine.contains { rooms(besideWall: $0.id).count == 1 }
        let shared = Set(mine.filter { rooms(besideWall: $0.id).count >= 2 }.map(\.id))
        let doorIn = openings.contains { $0.kind != .window && shared.contains($0.wallID) }
        return outside && doorIn
    }

    /// The rooms on either side of a wall.
    public func rooms(besideWall id: UUID) -> [Room] {
        guard let w = wall(id) else { return [] }
        return rooms.filter { room in
            let ids = room.vertexIDs
            return ids.indices.contains { i in
                let a = ids[i], b = ids[(i + 1) % ids.count]
                return (a == w.start && b == w.end) || (a == w.end && b == w.start)
            }
        }
    }

    /// "Keep": the user agrees with what the app worked out.
    public mutating func keepCheck(_ id: UUID) {
        // "Add by hand" for a room the scan couldn't reach: the room is drawn now.
        if let check = checks?.first(where: { $0.id == id }), check.kind == "unscanned", let wid = check.wallID {
            checks?.removeAll { $0.id == id }
            addRoomByHand(pastWall: wid)
            return
        }
        // "Add it" for a possible ensuite: drawn past the wall, ready for its size.
        if let check = checks?.first(where: { $0.id == id }), check.kind == PlanCheck.ensuite, let wid = check.wallID {
            checks?.removeAll { $0.id == id }
            addEnsuiteByHand(pastWall: wid)
            return
        }
        checks?.removeAll { $0.id == id }
    }

    /// "Remove": puts the plan back as it was before the app added this.
    public mutating func removeCheck(_ id: UUID) {
        guard let check = checks?.first(where: { $0.id == id }) else { return }
        checks?.removeAll { $0.id == id }
        switch check.kind {
        case "feature":
            // Something the AI saw in the video: `roomID` holds the icon that was added for it.
            if let iconID = check.roomID, let icon = icons.first(where: { $0.id == iconID }) {
                labels.removeAll { $0.position.distance(to: icon.position) < 0.01 }
                icons.removeAll { $0.id == iconID }
            }
        case "unscanned", "level", "room", PlanCheck.ensuite:
            // "Nothing there" / combining a level (done on the whole list of levels): only the question goes away here.
            break
        case "phantom":
            if let rid = check.roomID { removePhantomRoom(rid) }
        case PlanCheck.outdoorSize:
            // "Not there": an outline the app drew (an estimate) goes; walls the scan saw stay.
            if let rid = check.roomID, rooms.contains(where: { $0.id == rid && $0.isSection }) {
                rooms.removeAll { $0.id == rid }
                pruneVertices()
            }
        case "void":
            if let rid = check.roomID {
                rooms.removeAll { $0.id == rid && $0.isSection }
                pruneVertices()
            }
        default:
            if let wid = check.wallID, wall(wid) != nil {
                // The inner room keeps its name: the balcony is forgotten first.
                if let rid = check.roomID, let i = rooms.firstIndex(where: { $0.id == rid }) {
                    rooms[i].kind = .other
                    rooms[i].name = ""
                }
                openings.removeAll { $0.wallID == wid }
                deleteWall(wid)
                renumberRooms()
                refreshApproximate()
            } else if let rid = check.roomID, let i = rooms.firstIndex(where: { $0.id == rid }) {
                rooms[i].kind = .other
                rooms[i].name = ""
                renumberRooms()
            }
        }
    }
}
