import CoreGraphics
import Foundation
import UIKit

/// Reads the site photo and works out what is on the block: paving, driveway, pool, garden beds, trees.
///
/// A simplified port of processor/src/site-detect.ts. Pixels inside the lot are classified by colour on a
/// coarse grid, grouped into regions and turned into simple outlines in plan metres. The house is never
/// taken from the photo: it is always the scanned footprint. Lawn is the lot's base colour, so it needs
/// no regions of its own. Safe to run off the main thread; the same inputs always give the same result.
enum SiteDetect {
    private enum Cell {
        static let outside: UInt8 = 0
        static let unknown: UInt8 = 1
        static let house: UInt8 = 2
        static let lawn: UInt8 = 3
        static let dark: UInt8 = 4
        static let hard: UInt8 = 5
        static let water: UInt8 = 6
    }

    /// The photo as plain RGBA bytes, top row first, no wider or taller than 1024.
    struct Bitmap {
        var width: Int
        var height: Int
        var bytes: [UInt8]
        /// Bitmap pixels per original image pixel.
        var factor: Double

        init?(_ image: CGImage, maxSide: Int = 1024) {
            let longest = max(image.width, image.height)
            guard longest > 0 else { return nil }
            let f = min(1, Double(maxSide) / Double(longest))
            let w = max(1, Int((Double(image.width) * f).rounded())), h = max(1, Int((Double(image.height) * f).rounded()))
            var data = [UInt8](repeating: 0, count: w * h * 4)
            let ok: Bool = data.withUnsafeMutableBytes { raw -> Bool in
                guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                ctx.interpolationQuality = .medium
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard ok else { return nil }
            width = w
            height = h
            bytes = data
            factor = Double(w) / Double(image.width)
        }

        /// Colour at an original-image pixel, or nil outside the photo.
        func colour(px: Double, py: Double) -> (r: Double, g: Double, b: Double)? {
            let x = Int(px * factor), y = Int(py * factor)
            guard x >= 0, y >= 0, x < width, y < height else { return nil }
            let i = (y * width + x) * 4
            return (Double(bytes[i]) / 255, Double(bytes[i + 1]) / 255, Double(bytes[i + 2]) / 255)
        }
    }

    /// Hue in degrees, saturation and value, each 0…1 apart from hue.
    static func hsv(_ r: Double, _ g: Double, _ b: Double) -> (h: Double, s: Double, v: Double) {
        let hi = max(r, g, b), lo = min(r, g, b), d = hi - lo
        var h = 0.0
        if d > 1e-6 {
            if hi == r {
                h = 60 * ((g - b) / d).truncatingRemainder(dividingBy: 6)
            } else if hi == g {
                h = 60 * ((b - r) / d + 2)
            } else {
                h = 60 * ((r - g) / d + 4)
            }
        }
        if h < 0 { h += 360 }
        return (h, hi > 1e-6 ? d / hi : 0, hi)
    }

    private static func classify(_ r: Double, _ g: Double, _ b: Double) -> UInt8 {
        let c = hsv(r, g, b)
        if c.h >= 170, c.h <= 250, c.s > 0.28, c.v > 0.3 { return Cell.water }
        if c.h >= 55, c.h < 170, c.s > 0.15 { return c.v < 0.36 ? Cell.dark : Cell.lawn }
        if c.s < 0.16, c.v > 0.45 { return Cell.hard }
        return Cell.unknown
    }

    /// What the photo shows on the block, in plan metres. Empty when there is nothing to go on.
    static func detect(image: CGImage, site: SitePlan, house: Floor?) -> [SiteFeature] {
        guard site.metresPerPixel > 0, let bitmap = Bitmap(image),
              let lot = site.lot(houseBounds: house?.bounds) else { return [] }
        let traced = site.hasTracedBoundary
        let mapping = SiteImageMapping(site: site, pixelWidth: image.width, pixelHeight: image.height)
        let rooms: [[Point2]] = house.map { f in f.rooms.map { f.polygon(of: $0) }.filter { $0.count >= 3 } } ?? []
        var houseBox: (min: Point2, max: Point2)? = nil
        if rooms.isEmpty { houseBox = house?.bounds }

        let lo = Point2(lot.map(\.x).min() ?? 0, lot.map(\.y).min() ?? 0)
        let hi = Point2(lot.map(\.x).max() ?? 0, lot.map(\.y).max() ?? 0)
        let spanX = hi.x - lo.x, spanY = hi.y - lo.y
        guard spanX > 1, spanY > 1 else { return [] }
        let cell = max(0.25, max(spanX, spanY) / 240)
        let gw = Int((spanX / cell).rounded(.up)), gh = Int((spanY / cell).rounded(.up))
        guard gw > 2, gh > 2 else { return [] }

        var grid = ClassGrid(width: gw, height: gh)
        for y in 0..<gh {
            for x in 0..<gw {
                let p = Point2(lo.x + (Double(x) + 0.5) * cell, lo.y + (Double(y) + 0.5) * cell)
                guard Geometry.contains(lot, p) else { continue }
                var inHouse = rooms.contains { Geometry.contains($0, p) }
                if !inHouse, let b = houseBox {
                    inHouse = p.x >= b.min.x && p.x <= b.max.x && p.y >= b.min.y && p.y <= b.max.y
                }
                if inHouse {
                    grid[x, y] = Cell.house
                    continue
                }
                let px = mapping.pixel(of: p)
                if let c = bitmap.colour(px: px.x, py: px.y) {
                    grid[x, y] = classify(c.r, c.g, c.b)
                } else {
                    grid[x, y] = Cell.unknown
                }
            }
        }

        // The roof overhangs the walls: treat half a metre around the house as house.
        let eaves = max(1, Int((0.5 / cell).rounded()))
        for _ in 0..<eaves {
            let before = grid
            for y in 0..<gh {
                for x in 0..<gw where before[x, y] != Cell.house && before[x, y] != Cell.outside {
                    if before[x - 1, y] == Cell.house || before[x + 1, y] == Cell.house
                        || before[x, y - 1] == Cell.house || before[x, y + 1] == Cell.house {
                        grid[x, y] = Cell.house
                    }
                }
            }
        }

        let locked: Set<UInt8> = [Cell.outside, Cell.house]
        grid = grid.smoothed(locked: locked).smoothed(locked: locked)

        func touches(_ region: ClassGrid.Region, _ value: UInt8, reach: Int = 1) -> Bool {
            for i in region.cells {
                let x = i % gw, y = i / gw
                for d in 1...reach {
                    if x - d < 0 || y - d < 0 || x + d >= gw || y + d >= gh {
                        if value == Cell.outside { return true }
                        continue
                    }
                    if grid[x - d, y] == value || grid[x + d, y] == value || grid[x, y - d] == value || grid[x, y + d] == value {
                        return true
                    }
                }
            }
            return false
        }
        func outline(_ region: ClassGrid.Region) -> [Point2] {
            let ring = grid.outline(of: region).map { Point2(lo.x + $0.x * cell, lo.y + $0.y * cell) }
            return SiteGeometry.simplify(ring, tolerance: cell * 1.5)
        }
        let cellArea = cell * cell
        var out: [SiteFeature] = []

        // Pools.
        for region in grid.regions(of: [Cell.water]).prefix(3) where Double(region.cells.count) * cellArea >= 4 {
            let poly = outline(region)
            if poly.count >= 3 { out.append(SiteFeature(kind: .pool, polygon: poly)) }
        }

        // Hard surfaces. One that runs from the house to the edge of the block is the driveway.
        var hardCount = 0
        for region in grid.regions(of: [Cell.hard]) where Double(region.cells.count) * cellArea >= 6 {
            guard hardCount < 8 else { break }
            let atHouse = touches(region, Cell.house, reach: 2)
            // Without a traced boundary the "lot" is only a guess, so keep just what meets the house.
            if !traced && !atHouse { continue }
            let atEdge = touches(region, Cell.outside)
            let poly = outline(region)
            guard poly.count >= 3 else { continue }
            let isDrive = atHouse && atEdge && !out.contains { $0.kind == .driveway }
            out.append(SiteFeature(kind: isDrive ? .driveway : .paving, polygon: poly))
            hardCount += 1
        }

        // Dark planting: round blobs are trees, the rest are garden beds.
        var trees = 0, beds = 0
        for region in grid.regions(of: [Cell.dark]) {
            let area = Double(region.cells.count) * cellArea
            guard area >= 1 else { break }
            let w = Double(region.maxX - region.minX + 1) * cell, h = Double(region.maxY - region.minY + 1) * cell
            let longest = max(w, h)
            let roundness = area / (Double.pi * longest * longest / 4)
            let radius = (area / Double.pi).squareRoot()
            if roundness >= 0.5, radius >= 0.5, radius <= 4.5 {
                guard trees < 40 else { continue }
                var sx = 0.0, sy = 0.0
                for i in region.cells {
                    sx += Double(i % gw) + 0.5
                    sy += Double(i / gw) + 0.5
                }
                let n = Double(region.cells.count)
                let centre = Point2(lo.x + sx / n * cell, lo.y + sy / n * cell)
                out.append(SiteFeature(kind: .tree, center: centre, radius: radius))
                trees += 1
            } else if area >= 4, beds < 10 {
                let poly = outline(region)
                if poly.count >= 3 {
                    out.append(SiteFeature(kind: .garden, polygon: poly))
                    beds += 1
                }
            }
        }
        return out
    }

    /// Fresh detections plus everything the user added or changed. A detection that lands on one of the
    /// user's own features is dropped, so nothing is drawn twice.
    static func merge(detected: [SiteFeature], into existing: [SiteFeature]) -> [SiteFeature] {
        let manual = existing.filter(\.isManual)
        let fresh = detected.filter { d in !manual.contains { $0.contains(d.middle) } }
        return fresh + manual
    }

    /// Changes whenever the photo's placement or the boundary does, so detection reruns only when needed.
    static func key(_ site: SitePlan) -> String {
        let b = site.boundary.map { String(format: "%.2f,%.2f", $0.x, $0.y) }.joined(separator: ";")
        return String(format: "%@|%.5f|%.2f,%.2f|%.4f|", site.source.rawValue, site.metresPerPixel, site.center.x, site.center.y,
                      site.rotation) + b
    }
}
