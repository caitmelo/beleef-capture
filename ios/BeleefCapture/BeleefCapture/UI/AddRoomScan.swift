import SwiftUI

/// "Add to this scan" on a home's card: the home to open straight onto the camera.
enum AddToScanLaunch {
    static var next: UUID?
}

/// Scans one more room for a home that already has a plan, then lets the user line the new
/// piece up over the plan and add it. Nothing already on the plan is changed.
struct AddRoomScan: View {
    @ObservedObject var model: EditorModel
    /// A part of the first scan that couldn't be placed by itself: skip the camera and go straight to lining it up.
    var waiting: LoosePiece? = nil
    /// Set to add what is scanned as a separate building (a granny flat, a studio) with this name,
    /// placed where it is lined up, in place of joining it to the level being edited.
    var asBuilding: String? = nil
    /// "Rescan the first floor": what is scanned replaces the level being edited; every other level is kept.
    var replacingLevel = false
    /// "Rescan Bed 1 (30 s)": the room's guessed walls go and the walls scanned now take their place.
    var rescanRoom: UUID? = nil
    var close: () -> Void
    @StateObject private var session = ScanSession()
    @State private var piece: Floor?
    @State private var angle = 0.0
    @State private var offset = Point2.zero
    @State private var dragFrom: Point2?
    @State private var turnFrom: Double?
    @State private var problem: String?
    /// How the new part was placed by itself, if it was.
    @State private var placedBy: String?

    var body: some View {
        ZStack {
            if let piece {
                lineUp(piece)
            } else if waiting == nil {
                ScanCameraView(session: session).ignoresSafeArea()
                scanning
            }
        }
        .onAppear {
            guard let waiting, piece == nil else { return }
            let found = waiting.floor
            if let mine = model.floor.bounds, let theirs = found.bounds {
                let width = theirs.max.x - theirs.min.x
                offset = Point2(mine.max.x + 0.6 + width / 2 - found.middle.x, (mine.min.y + mine.max.y) / 2 - found.middle.y)
            }
            piece = found
        }
        .onChange(of: session.phase) { _, phase in
            if phase == .review { take() }
        }
    }

    // MARK: Scanning

    private var scanning: some View {
        VStack(spacing: 14) {
            HStack {
                FloatingIconButton(system: "xmark", label: "Cancel") { stop(); close() }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            Spacer()
            switch session.phase {
            case .processing, .review:
                pill("Working out the room…")
            case .failed(let message):
                pill(message)
                Button("Close") { stop(); close() }.buttonStyle(SecondaryButton()).padding(.horizontal, 20)
            case .paused(let message):
                pill(message)
                Button("Resume scanning") { session.resume() }.buttonStyle(SecondaryButton()).padding(.horizontal, 20)
            case .scanning:
                HStack {
                    ScanMiniMap(map: session.map)
                    Spacer()
                }
                .padding(.horizontal, 20)
                pill(session.coach.isEmpty ? scanHint : session.coach)
                Button(replacingLevel ? "Finish this floor" : "Finish this room") { session.complete() }
                    .buttonStyle(SecondaryButton())
                    .padding(.horizontal, 20)
            }
        }
        .padding(.bottom, 12)
    }

    private var scanHint: String {
        if replacingLevel { return "Walk every room of this floor: each wall, floor to ceiling" }
        if rescanRoom != nil { return "Scan just this room: each wall, floor to ceiling" }
        return "Scan just the room to add: each wall, floor to ceiling"
    }

    private func pill(_ text: String) -> some View {
        Text(text)
            .font(.system(.callout, weight: .semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(.black.opacity(0.55), in: Capsule())
            .padding(.horizontal, 20)
    }

    /// The camera, its video and its safety copy are not needed for an added room.
    private func stop() {
        session.video.discard()
        session.cancel()
        ScanViewController.markPartialUsed()
    }

    private func take() {
        // The biggest level of the new scan is the room.
        let floors = session.preview.filter { !$0.walls.isEmpty }
        guard var found = floors.max(by: { $0.internalArea < $1.internalArea }) else {
            stop()
            problem = "Nothing was scanned."
            close()
            return
        }
        stop()
        // Apple walls: the room's walls as scanned, never squared or repaired.
        if !found.isAppleWalls { found.repairScan() }
        // Carrying on the home another day: where the camera found its place on the first scan, it goes exactly
        // there; otherwise by the door it shares with the plan. Either way it is checked on the line-up screen.
        if !replacingLevel, rescanRoom == nil, asBuilding == nil {
            if session.homeFound == true, let home = ScanViewController.homeTransform(for: model.project.id) {
                let p = AddToScan.placement(of: found, scanned: session.planTransform, home: home)
                angle = p.angle
                offset = p.offset
                placedBy = "Found its place on the first scan. Check it, then Add to plan."
                piece = found
                return
            }
            if let p = AddToScan.doorPlacement(of: found, onto: model.floor) {
                angle = p.angle
                offset = p.offset
                placedBy = "Placed by the door it shares with the plan. Check it, then Add to plan."
                piece = found
                return
            }
        }
        if replacingLevel {
            // The new floor goes where the old one was, to be lined up with the levels above and below.
            offset = model.floor.middle - found.middle
            piece = found
            return
        }
        // Start beside the plan, so it is easy to see and drag into place.
        if let mine = model.floor.bounds, let theirs = found.bounds {
            let width = theirs.max.x - theirs.min.x
            offset = Point2(mine.max.x + 0.6 + width / 2 - found.middle.x, (mine.min.y + mine.max.y) / 2 - found.middle.y)
        }
        piece = found
    }

    // MARK: Lining up

    private func viewport(_ piece: Floor, in size: CGSize) -> PlanViewport {
        var lo = model.floor.bounds?.min ?? .zero, hi = model.floor.bounds?.max ?? Point2(1, 1)
        // Room for the piece to sit beside the plan on any side.
        let reach = max(1.0, max((piece.bounds?.max.x ?? 1) - (piece.bounds?.min.x ?? 0), (piece.bounds?.max.y ?? 1) - (piece.bounds?.min.y ?? 0)))
        lo = Point2(lo.x - reach - 1, lo.y - reach - 1)
        hi = Point2(hi.x + reach + 1, hi.y + reach + 1)
        return PlanViewport.fit(min: lo, max: hi, in: CGRect(origin: .zero, size: size), margin: 12)
    }

    private func lineUp(_ piece: Floor) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(lineUpTitle).font(Theme.title(24)).foregroundStyle(Theme.ink)
                Text(placedBy ?? "Drag the dark room onto the plan where it belongs. Turn it with two fingers or the buttons. It clicks onto nearby corners.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)

            GeometryReader { geo in
                let vp = viewport(piece, in: geo.size)
                Canvas { context, size in
                    // The plan as it is, in grey.
                    for wall in model.floor.walls {
                        guard let ends = model.floor.ends(of: wall) else { continue }
                        var path = Path()
                        path.move(to: vp.screen(ends.0))
                        path.addLine(to: vp.screen(ends.1))
                        context.stroke(path, with: .color(Color(white: 0.62)), lineWidth: 3)
                    }
                    // The new room, in black.
                    for wall in piece.walls {
                        guard let ends = piece.ends(of: wall) else { continue }
                        var path = Path()
                        path.move(to: vp.screen(piece.placed(ends.0, angle: angle, offset: offset)))
                        path.addLine(to: vp.screen(piece.placed(ends.1, angle: angle, offset: offset)))
                        context.stroke(path, with: .color(Theme.ink), lineWidth: 3)
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture()
                        .onChanged { g in
                            let start = dragFrom ?? offset
                            dragFrom = start
                            let s = Double(vp.scale)
                            offset = Point2(start.x + Double(g.translation.width) / s, start.y + Double(g.translation.height) / s)
                        }
                        .onEnded { _ in
                            dragFrom = nil
                            offset = model.floor.snap(for: piece, angle: angle, offset: offset)
                        }
                )
                .simultaneousGesture(
                    RotationGesture()
                        .onChanged { value in
                            let start = turnFrom ?? angle
                            turnFrom = start
                            angle = start + value.radians
                        }
                        .onEnded { _ in
                            turnFrom = nil
                            // Rooms are nearly always square to each other.
                            let step = Double.pi / 12
                            angle = (angle / step).rounded() * step
                            offset = model.floor.snap(for: piece, angle: angle, offset: offset)
                        }
                )
            }
            .background(Color.white)

            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Button("Turn left") { turn(-Double.pi / 2, piece) }.buttonStyle(SecondaryButton())
                    Button("Turn right") { turn(Double.pi / 2, piece) }.buttonStyle(SecondaryButton())
                }
                Button(replacingLevel ? "Use this floor" : "Add to plan") {
                    let a = angle, o = offset
                    if replacingLevel {
                        model.edit { $0.replaceWithRescan(piece, angle: a, offset: o) }
                        model.show("Floor rescanned. The other floors are as they were.")
                        close()
                        return
                    }
                    if let room = rescanRoom {
                        model.edit { $0.rescanRoom(room, with: piece, angle: a, offset: o) }
                        model.show("Room rescanned.")
                        close()
                        return
                    }
                    if let asBuilding {
                        // Its own level, in its own building, where it was placed beside the house.
                        var level = Floor(name: asBuilding, level: 0)
                        level.building = asBuilding
                        _ = level.merge(piece, angle: a, offset: o)
                        model.editProject { $0.floors.append(level) }
                        model.show("\(asBuilding) added. It has its own plan and shows on the site plan.")
                        close()
                        return
                    }
                    model.edit { _ = $0.merge(piece, angle: a, offset: o) }
                    if let waiting { model.placedLoosePiece(waiting.id) }
                    model.show(waiting == nil ? "Room added." : "Added to the plan.")
                    close()
                }
                .buttonStyle(PrimaryButton())
                Button("Cancel") { close() }
                    .font(.system(.callout, weight: .medium)).foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            .padding(20)
        }
        .background(Theme.paper.ignoresSafeArea())
    }

    private var lineUpTitle: String {
        if replacingLevel { return "Line up the rescanned floor" }
        if rescanRoom != nil { return "Line up the rescanned room" }
        return waiting == nil ? "Line up the new room" : "Line up this part of the scan"
    }

    private func turn(_ by: Double, _ piece: Floor) {
        angle += by
        offset = model.floor.snap(for: piece, angle: angle, offset: offset)
    }
}
