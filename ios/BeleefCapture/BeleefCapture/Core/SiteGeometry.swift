import Foundation

// Pure geometry behind the drawn site plan: where an image pixel sits on the plan, simplifying an
// outline, and turning a grid of classified cells into regions. No Apple-only frameworks, so it is tested
// with `swift test`.

/// Maps site-image pixels to plan metres and back, using the image's scale, centre and rotation.
public struct SiteImageMapping: Sendable {
    public var width: Double
    public var height: Double
    public var metresPerPixel: Double
    public var center: Point2
    /// Radians, clockwise on the page.
    public var rotation: Double

    public init(width: Double, height: Double, metresPerPixel: Double, center: Point2, rotation: Double) {
        self.width = width
        self.height = height
        self.metresPerPixel = metresPerPixel
        self.center = center
        self.rotation = rotation
    }

    public init(site: SitePlan, pixelWidth: Int, pixelHeight: Int) {
        self.init(width: Double(pixelWidth), height: Double(pixelHeight), metresPerPixel: site.metresPerPixel,
                  center: site.center, rotation: site.rotation)
    }

    /// Plan position of a pixel (x right, y down, measured from the image's top-left corner).
    public func plan(px: Double, py: Double) -> Point2 {
        let dx = (px - width / 2) * metresPerPixel, dy = (py - height / 2) * metresPerPixel
        let cs = cos(rotation), sn = sin(rotation)
        return center + Point2(dx * cs - dy * sn, dx * sn + dy * cs)
    }

    /// Pixel under a plan position. May fall outside the image.
    public func pixel(of p: Point2) -> (x: Double, y: Double) {
        let d = p - center
        let cs = cos(-rotation), sn = sin(-rotation)
        let rx = d.x * cs - d.y * sn, ry = d.x * sn + d.y * cs
        return (rx / metresPerPixel + width / 2, ry / metresPerPixel + height / 2)
    }
}

public enum SiteGeometry {
    /// Douglas–Peucker on an open run of points.
    static func simplifyOpen(_ pts: [Point2], tolerance: Double) -> [Point2] {
        guard pts.count > 2 else { return pts }
        var keep = [Bool](repeating: false, count: pts.count)
        keep[0] = true
        keep[pts.count - 1] = true
        var stack = [(0, pts.count - 1)]
        while let top = stack.popLast() {
            let (a, b) = top
            guard b > a + 1 else { continue }
            var worst = -1.0, at = -1
            for i in (a + 1)..<b {
                let d = Geometry.distance(from: pts[i], toSegment: pts[a], pts[b])
                if d > worst { worst = d; at = i }
            }
            if worst > tolerance, at > 0 {
                keep[at] = true
                stack.append((a, at))
                stack.append((at, b))
            }
        }
        return pts.indices.filter { keep[$0] }.map { pts[$0] }
    }

    /// Simplifies a closed outline, keeping its shape within `tolerance` metres.
    public static func simplify(_ ring: [Point2], tolerance: Double) -> [Point2] {
        guard ring.count > 4 else { return ring }
        // Split at the two points furthest apart, so the closing edge is treated like any other.
        var far = 0
        var best = -1.0
        for i in ring.indices {
            let d = ring[i].distance(to: ring[0])
            if d > best { best = d; far = i }
        }
        guard far > 0 else { return ring }
        let first = simplifyOpen(Array(ring[0...far]), tolerance: tolerance)
        let second = simplifyOpen(Array(ring[far...]) + [ring[0]], tolerance: tolerance)
        let out = Array(first.dropLast()) + Array(second.dropLast())
        return out.count >= 3 ? out : ring
    }
}

/// A grid of small integers (one class per cell), with the region tools the site detector needs.
public struct ClassGrid: Sendable {
    public var width: Int
    public var height: Int
    public var cells: [UInt8]

    public init(width: Int, height: Int, fill: UInt8 = 0) {
        self.width = width
        self.height = height
        cells = [UInt8](repeating: fill, count: max(0, width * height))
    }

    public subscript(x: Int, y: Int) -> UInt8 {
        get { (x >= 0 && y >= 0 && x < width && y < height) ? cells[y * width + x] : 0 }
        set { if x >= 0 && y >= 0 && x < width && y < height { cells[y * width + x] = newValue } }
    }

    /// Replaces each cell with the commonest class among it and its eight neighbours. Removes speckle.
    /// Cells of class `locked` (and their value) are left alone.
    public func smoothed(locked: Set<UInt8> = []) -> ClassGrid {
        var out = self
        for y in 0..<height {
            for x in 0..<width {
                let own = self[x, y]
                if locked.contains(own) { continue }
                var counts: [UInt8: Int] = [:]
                for dy in -1...1 {
                    for dx in -1...1 {
                        let nx = x + dx, ny = y + dy
                        guard nx >= 0, ny >= 0, nx < width, ny < height else { continue }
                        let v = self[nx, ny]
                        if locked.contains(v) { continue }
                        counts[v, default: 0] += 1
                    }
                }
                // Ties keep the cell's own class; otherwise the lowest class wins, so the result is repeatable.
                var bestClass = own
                var bestCount = counts[own] ?? 0
                for k in counts.keys.sorted() {
                    let n = counts[k] ?? 0
                    if n > bestCount {
                        bestClass = k
                        bestCount = n
                    }
                }
                out[x, y] = bestClass
            }
        }
        return out
    }

    public struct Region: Sendable {
        public var value: UInt8
        /// Cell indices (y * width + x).
        public var cells: [Int]
        public var minX: Int
        public var minY: Int
        public var maxX: Int
        public var maxY: Int
    }

    /// Four-connected regions of every class in `classes`, largest first.
    public func regions(of classes: Set<UInt8>) -> [Region] {
        var seen = [Bool](repeating: false, count: cells.count)
        var out: [Region] = []
        for start in cells.indices where !seen[start] && classes.contains(cells[start]) {
            let value = cells[start]
            var region = Region(value: value, cells: [], minX: width, minY: height, maxX: -1, maxY: -1)
            var stack = [start]
            seen[start] = true
            while let i = stack.popLast() {
                region.cells.append(i)
                let x = i % width, y = i / width
                region.minX = Swift.min(region.minX, x)
                region.maxX = Swift.max(region.maxX, x)
                region.minY = Swift.min(region.minY, y)
                region.maxY = Swift.max(region.maxY, y)
                if x > 0, !seen[i - 1], cells[i - 1] == value { seen[i - 1] = true; stack.append(i - 1) }
                if x < width - 1, !seen[i + 1], cells[i + 1] == value { seen[i + 1] = true; stack.append(i + 1) }
                if y > 0, !seen[i - width], cells[i - width] == value { seen[i - width] = true; stack.append(i - width) }
                if y < height - 1, !seen[i + width], cells[i + width] == value { seen[i + width] = true; stack.append(i + width) }
            }
            out.append(region)
        }
        return out.sorted { $0.cells.count > $1.cells.count }
    }

    /// The outer outline of a region, as corner points in cell units (a cell spans x…x+1, y…y+1),
    /// walked clockwise on the page. Holes are ignored.
    public func outline(of region: Region) -> [Point2] {
        guard !region.cells.isEmpty else { return [] }
        let inside = Set<Int>(region.cells)
        func has(_ x: Int, _ y: Int) -> Bool {
            x >= 0 && y >= 0 && x < width && y < height && inside.contains(y * width + x)
        }
        // Directed edges along the border, keeping the region on the right-hand side.
        struct Corner: Hashable { var x: Int; var y: Int }
        var next: [Corner: [Corner]] = [:]
        for i in region.cells {
            let x = i % width, y = i / width
            if !has(x, y - 1) { next[Corner(x: x, y: y), default: []].append(Corner(x: x + 1, y: y)) }
            if !has(x + 1, y) { next[Corner(x: x + 1, y: y), default: []].append(Corner(x: x + 1, y: y + 1)) }
            if !has(x, y + 1) { next[Corner(x: x + 1, y: y + 1), default: []].append(Corner(x: x, y: y + 1)) }
            if !has(x - 1, y) { next[Corner(x: x, y: y + 1), default: []].append(Corner(x: x, y: y)) }
        }
        // Start on the top edge of the top-most, left-most cell: always on the outer outline.
        var startCell = region.cells[0]
        for i in region.cells where i < startCell { startCell = i }
        let start = Corner(x: startCell % width, y: startCell / width)
        var ring: [Point2] = []
        var at = start
        var dir = (1, 0)
        let limit = region.cells.count * 4 + 8
        for _ in 0..<limit {
            guard let options = next[at], !options.isEmpty else { break }
            // Where two cells touch only at a corner, turn right to stay with this region.
            let right = (-dir.1, dir.0), left = (dir.1, -dir.0)
            var chosen = options[0]
            for want in [right, dir, left] {
                if let hit = options.first(where: { $0.x - at.x == want.0 && $0.y - at.y == want.1 }) {
                    chosen = hit
                    break
                }
            }
            let step = (chosen.x - at.x, chosen.y - at.y)
            // Only keep corners where the direction changes.
            if ring.isEmpty || step != dir { ring.append(Point2(Double(at.x), Double(at.y))) }
            dir = step
            at = chosen
            if at == start { break }
        }
        return ring
    }
}
