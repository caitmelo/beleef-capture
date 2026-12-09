import SwiftUI

/// The walls read so far, from above, on the scan screen. Tap to make it bigger.
/// White lines are walls, red dashes are walls not scanned yet (open ends), and the white dot
/// with a wedge is the phone and the way it faces.
struct ScanMiniMap: View {
    var map: ScanMap
    @State private var large = false

    private static let red = Color(red: 0.95, green: 0.25, blue: 0.2)

    private static func point(_ p: CGPoint) -> Point2 { Point2(Double(p.x), Double(p.y)) }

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
        return gaps == 0 ? "Map: \(map.walls.count) walls, no gaps" : "Map: \(map.walls.count) walls, \(gaps) walls not scanned"
    }

    /// The walls of the level being shown: those standing within 1.3 m of its floor.
    private var shownWalls: [ScanMap.Wall] {
        guard let floor = map.floorY else { return map.walls }
        return map.walls.filter { abs($0.foot - floor) < 1.3 }
    }

    /// A green pin with a white ring: where this floor's walk began.
    private func drawPin(_ context: inout GraphicsContext, at c: CGPoint) {
        let r: CGFloat = large ? 7 : 5
        let ring = Path(ellipseIn: CGRect(x: c.x - r - 2, y: c.y - r - 2, width: (r + 2) * 2, height: (r + 2) * 2))
        context.fill(ring, with: .color(.white))
        let dot = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        context.fill(dot, with: .color(Color(red: 0.2, green: 0.75, blue: 0.4)))
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        let walls = shownWalls
        var points: [CGPoint] = []
        for w in walls {
            points.append(w.a)
            points.append(w.b)
        }
        points.append(contentsOf: map.tracing)
        if let phone = map.phone { points.append(phone) }
        if let start = map.start { points.append(start) }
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
        for w in walls {
            wallPath.move(to: place(w.a))
            wallPath.addLine(to: place(w.b))
        }
        context.stroke(wallPath, with: .color(.white), style: StrokeStyle(lineWidth: large ? 3 : 2, lineCap: .round))

        // An outdoor area being walked or tapped out, in green.
        if map.tracing.count >= 2 {
            var trace = Path()
            trace.move(to: place(map.tracing[0]))
            for p in map.tracing.dropFirst() { trace.addLine(to: place(p)) }
            context.stroke(trace, with: .color(Color(red: 0.4, green: 0.9, blue: 0.5)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 3]))
        }

        // Walls not scanned yet: red dashes from each open wall end to the end it most likely meets,
        // or carrying the wall on a little. Shown for the level on the map only.
        let looseHere = map.floorY == nil ? map.loose : map.loose.filter { p in
            walls.contains { w in (abs(w.a.x - p.x) < 0.01 && abs(w.a.y - p.y) < 0.01) || (abs(w.b.x - p.x) < 0.01 && abs(w.b.y - p.y) < 0.01) }
        }
        let gaps = CoverageGaps.lines(loose: looseHere.map(Self.point),
                                      walls: walls.map { (Self.point($0.a), Self.point($0.b)) })
        var gapPath = Path()
        for g in gaps {
            gapPath.move(to: place(CGPoint(x: g.a.x, y: g.a.y)))
            gapPath.addLine(to: place(CGPoint(x: g.b.x, y: g.b.y)))
        }
        context.stroke(gapPath, with: .color(Self.red), style: StrokeStyle(lineWidth: large ? 3 : 2, lineCap: .round, dash: [4, 4]))

        // The floor's start: finish the floor back here.
        if let start = map.start { drawPin(&context, at: place(start)) }

        // Things the user has labelled.
        for mark in map.marks {
            let c = place(mark)
            let r: CGFloat = large ? 5 : 3.5
            let dot = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            context.fill(dot, with: .color(.black))
            context.stroke(dot, with: .color(.white), lineWidth: 1.5)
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

/// "Now scanning First floor" at the top of the scan screen, with Undo when the app started the floor.
struct FloorBannerTag: View {
    var banner: ScanSession.FloorBanner
    var undo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "stairs").font(.system(size: 13, weight: .semibold))
            Text(banner.text).font(.system(size: 14, weight: .semibold))
            if banner.from != nil {
                Button("Undo", action: undo)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(.white, in: Capsule())
                    .buttonStyle(.plain)
                    .accessibilityHint("Keeps scanning on the floor you came from")
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 14)
        .padding(.trailing, banner.from == nil ? 14 : 6)
        .frame(minHeight: 40)
        .background(Color(red: 0.12, green: 0.45, blue: 0.25).opacity(0.92), in: Capsule())
    }
}

/// Back at the floor's pin with the floor walked: go upstairs, or finish if this is the top floor.
struct FloorDoneCard: View {
    /// An upper floor (or a home with no stairs): Finish is the likely next step.
    var upper: Bool
    var finish: () -> Void
    var dismiss: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text(upper ? "Floor done ✓" : "Floor done ✓ — now go upstairs").font(.headline)
                .multilineTextAlignment(.center)
            Text(upper ? "Tap Finish scan, or go up if there's another floor."
                       : "The app starts the next floor by itself. No upstairs? Tap Finish scan.")
                .font(.subheadline).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Keep scanning", action: dismiss).buttonStyle(SecondaryButton())
                Button("Finish scan", action: finish).buttonStyle(PrimaryButton())
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 20)
    }
}
