import SwiftUI

/// The walls read so far, from above, on the scan screen. Tap to make it bigger.
/// White lines are walls, red dots are wall ends that don't meet anything yet, and the white dot
/// with a wedge is the phone and the way it faces.
struct ScanMiniMap: View {
    var map: ScanMap
    @State private var large = false

    private static let red = Color(red: 0.95, green: 0.25, blue: 0.2)

    var body: some View {
        let side: CGFloat = large ? 260 : 120
        Canvas { context, size in
            draw(&context, size: size)
        }
        .frame(width: side, height: side)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.25)))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { large.toggle() } }
        .accessibilityLabel(label)
        .accessibilityHint("Tap to change the map's size")
    }

    private var label: String {
        if map.walls.isEmpty { return "Map: no walls yet" }
        let gaps = (map.loose.count + 1) / 2
        return gaps == 0 ? "Map: \(map.walls.count) walls, no gaps" : "Map: \(map.walls.count) walls, \(gaps) gaps"
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        var points: [CGPoint] = []
        for w in map.walls {
            points.append(w.a)
            points.append(w.b)
        }
        if let phone = map.phone { points.append(phone) }
        guard let first = points.first else { return }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        // Never zoom in closer than a 4 m square, so the first wall doesn't fill the map.
        let spanX = max(maxX - minX, 4), spanY = max(maxY - minY, 4)
        let margin: CGFloat = 14
        let scale = min((size.width - margin * 2) / spanX, (size.height - margin * 2) / spanY)
        let midX = (minX + maxX) / 2, midY = (minY + maxY) / 2
        func place(_ p: CGPoint) -> CGPoint {
            CGPoint(x: size.width / 2 + (p.x - midX) * scale, y: size.height / 2 + (p.y - midY) * scale)
        }

        var wallPath = Path()
        for w in map.walls {
            wallPath.move(to: place(w.a))
            wallPath.addLine(to: place(w.b))
        }
        context.stroke(wallPath, with: .color(.white), style: StrokeStyle(lineWidth: large ? 3 : 2, lineCap: .round))

        let dot: CGFloat = large ? 4.5 : 3
        for p in map.loose {
            let c = place(p)
            context.fill(Path(ellipseIn: CGRect(x: c.x - dot, y: c.y - dot, width: dot * 2, height: dot * 2)), with: .color(Self.red))
        }

        if let phone = map.phone {
            let c = place(phone)
            let reach: CGFloat = large ? 26 : 16
            var wedge = Path()
            wedge.move(to: c)
            wedge.addArc(center: c, radius: reach, startAngle: .radians(map.facing - 0.45), endAngle: .radians(map.facing + 0.45), clockwise: false)
            wedge.closeSubpath()
            context.fill(wedge, with: .color(.white.opacity(0.35)))
            let r: CGFloat = large ? 5 : 4
            context.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(.white))
        }
    }
}
