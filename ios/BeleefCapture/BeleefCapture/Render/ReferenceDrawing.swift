import UIKit

/// Drawing rules taken from the reference listing plans: wall weights, the tile grid under wet
/// areas, and the small red direction arrows. See "Plan style spec" in the README.
extension PlanRenderer {
    /// Drawn thickness of an outside wall and of a wall between rooms, in metres.
    static let exteriorWallMetres = 0.25
    static let interiorWallMetres = 0.11

    /// Walls with the house on one side only. They are drawn heavier than walls between rooms.
    static func exteriorWalls(_ floor: Floor) -> Set<UUID> {
        var indoor: [[Point2]] = []
        for room in floor.rooms {
            if room.isOutdoorArea || room.isVoid || room.isHiddenOnPlan { continue }
            if room.kind.isExternal && room.kind != .garage { continue }
            let poly = floor.polygon(of: room)
            if poly.count >= 3 { indoor.append(poly) }
        }
        // With no rooms worked out yet, every wall reads as an outside wall.
        guard !indoor.isEmpty else { return Set(floor.walls.map(\.id)) }
        func inside(_ p: Point2) -> Bool {
            for poly in indoor where Geometry.contains(poly, p) { return true }
            return false
        }
        var out = Set<UUID>()
        for wall in floor.walls where !wall.isDivider {
            guard let ends = floor.ends(of: wall) else { continue }
            let a = ends.0, b = ends.1
            let len = a.distance(to: b)
            guard len > 1e-4 else { continue }
            let n = ((b - a) / len).perpendicular
            let mid = (a + b) / 2
            let left = inside(mid + n * 0.35), right = inside(mid - n * 0.35)
            if !(left && right) { out.insert(wall.id) }
        }
        return out
    }

    /// Half the drawn thickness of a wall, in metres.
    static func drawnHalf(_ wall: Wall, exterior: Set<UUID>, style: PlanStyle) -> Double {
        let t = exterior.contains(wall.id) ? exteriorWallMetres : interiorWallMetres
        return t / 2 * Double(style.wallScale)
    }

    /// Rooms that are tiled: a pale grid under the fixtures.
    static func isTiled(_ kind: RoomKind) -> Bool {
        switch kind {
        case .bathroom, .ensuite, .wc, .laundry: return true
        default: return false
        }
    }

    /// A pale tile grid, about 0.3 m square, clipped to the room. Skipped when it would be too fine to read.
    static func drawTileGrid(_ poly: [Point2], ctx: CGContext, vp: PlanViewport) {
        let pitch = 0.3
        guard poly.count >= 3, CGFloat(pitch) * vp.scale >= 2.5 else { return }
        let xs = poly.map(\.x), ys = poly.map(\.y)
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return }
        ctx.saveGState()
        ctx.addPath(polygonPath(poly, vp))
        ctx.clip()
        ctx.setStrokeColor(PlanStyle.tileLine.cgColor)
        ctx.setLineWidth(max(0.25, vp.scale * 0.006))
        var x = (x0 / pitch).rounded(.down) * pitch
        while x <= x1 {
            line(ctx, vp, Point2(x, y0), Point2(x, y1))
            x += pitch
        }
        var y = (y0 / pitch).rounded(.down) * pitch
        while y <= y1 {
            line(ctx, vp, Point2(x0, y), Point2(x1, y))
            y += pitch
        }
        ctx.restoreGState()
    }

    /// A small red arrow from `from` to `to`, as plans mark the way a stair climbs or a door slides.
    static func drawRedArrow(_ ctx: CGContext, _ vp: PlanViewport, from: Point2, to: Point2) {
        let len = from.distance(to: to)
        guard len > 1e-4 else { return }
        let d = (to - from) / len
        let n = d.perpendicular
        let head = min(0.09, len * 0.45)
        ctx.saveGState()
        ctx.setStrokeColor(PlanStyle.arrowRed.cgColor)
        ctx.setFillColor(PlanStyle.arrowRed.cgColor)
        ctx.setLineWidth(max(0.5, vp.scale * 0.012))
        ctx.setLineDash(phase: 0, lengths: [])
        line(ctx, vp, from, to - d * head)
        ctx.addPath(polygonPath([to, to - d * head + n * (head * 0.5), to - d * head - n * (head * 0.5)], vp))
        ctx.fillPath()
        ctx.restoreGState()
    }
}
