import SceneKit
import SwiftUI

/// Scan → review the 3D scan → address → site plan → fixtures and furniture → the plan.
/// Calls `done` with the saved home, or nil if the scan was discarded.
struct ScanFlowView: View {
    var done: (Project?) -> Void
    @EnvironmentObject private var store: ProjectStore
    @StateObject private var session = ScanSession()
    @State private var step = Step.capture
    @State private var editor: EditorModel?
    @State private var siteChoice: SiteChoice?
    @State private var confirmCancel = false
    @State private var confirmFinishWithGaps = false
    @State private var line1 = ""
    @State private var line2 = ""
    @State private var saveFailed = false

    enum Step { case capture, address, site, options }

    struct SiteChoice: Identifiable {
        var source: SiteSource
        var id: String { source.rawValue }
    }

    var body: some View {
        ZStack {
            ScanCameraView(session: session).ignoresSafeArea()
            switch step {
            case .capture:
                switch session.phase {
                case .scanning, .paused: scanningChrome
                case .processing: processing
                case .review:
                    ScanReview(session: session, approve: approve, keepScanning: { session.resume() })
                case .failed(let message): failure(message)
                }
            case .address:
                addressStep
            case .site:
                siteStep
            case .options:
                if let editor { OptionsStep(model: editor) { finish(editor) } }
            }
        }
        .statusBarHidden(step == .capture && session.phase == .scanning)
        .animation(.easeInOut(duration: 0.2), value: step)
        .confirmationDialog("Stop this scan?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Discard scan", role: .destructive) {
                session.cancel()
                // Only this explicit choice lets go of the saved scan.
                ScanViewController.markPartialUsed()
                done(nil)
            }
            Button("Keep scanning", role: .cancel) {}
        } message: {
            Text("What you've scanned so far will be lost.")
        }
        .alert(gapTitle, isPresented: $confirmFinishWithGaps) {
            Button("Keep scanning", role: .cancel) {}
            Button("Finish anyway and check") { session.complete() }
        } message: {
            Text("Close them before you leave the house. Point the phone at each wall that's missing, floor to ceiling, until its lines appear.")
        }
        .sheet(item: $siteChoice, onDismiss: { step = .options }) { choice in
            if let editor { SitePlanScreen(model: editor, initial: choice.source) }
        }
        .onAppear {
            session.place.onPlace = { a, b, _ in
                if line1.isEmpty { line1 = a }
                if line2.isEmpty { line2 = b }
            }
        }
    }

    // MARK: Scanning

    private var scanningChrome: some View {
        VStack {
            HStack {
                FloatingIconButton(system: "xmark", label: "Stop scan") { confirmCancel = true }
                Spacer()
                HStack(spacing: 8) {
                    Circle().fill(.white).frame(width: 8, height: 8)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(elapsed(ctx.date)).monospacedDigit()
                    }
                    if session.wallCount > 0 { Text("· \(session.wallCount) walls") }
                    if session.gapCount > 0 { Text("· \(session.gapCount) gap\(session.gapCount == 1 ? "" : "s")") }
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(.black.opacity(0.55), in: Capsule())
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)

            Spacer()

            if case .paused(let message) = session.phase {
                VStack(spacing: 12) {
                    Text(message).font(.headline).multilineTextAlignment(.center)
                    Text(CoachCopy.relocalize).foregroundStyle(.secondary)
                    Button("Resume scanning") { session.resume() }.buttonStyle(PrimaryButton())
                    Button("Finish with what I have") { session.complete() }.buttonStyle(SecondaryButton())
                }
                .padding(20)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .padding(20)
            } else {
                VStack(spacing: 14) {
                    if !session.coach.isEmpty { coachPill(session.coach) }
                    if let warning = session.warning, warning != session.coach { coachPill(warning) }
                    Button("Finish scan") {
                        // Tell the user about gaps while they are still at the house.
                        if session.gapCount > 0 { confirmFinishWithGaps = true } else { session.complete() }
                    }
                        .buttonStyle(SecondaryButton())
                        .padding(.horizontal, 20)
                }
                .padding(.bottom, 12)
            }
        }
    }

    private func coachPill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(.black.opacity(0.55), in: Capsule())
    }

    private func elapsed(_ now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(session.startedAt)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private var processing: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text("Joining up the rooms…").font(.headline)
        }
        .padding(30)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle").font(.largeTitle)
            Text(message).multilineTextAlignment(.center)
            Button("Resume scanning") { session.resume() }.buttonStyle(PrimaryButton())
            Button("Discard") { confirmCancel = true }.buttonStyle(SecondaryButton())
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(20)
    }

    private var gapTitle: String {
        "\(session.gapCount) gap\(session.gapCount == 1 ? "" : "s") still open"
    }

    private func approve() {
        // The camera isn't needed any more.
        session.cancel()
        step = .address
    }

    // MARK: Address

    private var addressStep: some View {
        StepPage(number: 1, title: "Address", detail: "Printed on the plan and used to find the satellite image.") {
            VStack(spacing: 12) {
                TextField("Street address", text: $line1)
                    .textContentType(.fullStreetAddress)
                    .fieldStyle()
                TextField("Suburb, state, postcode", text: $line2)
                    .textContentType(.addressCityAndState)
                    .fieldStyle()
                if saveFailed {
                    Text("The plan couldn't be built from this scan.").foregroundStyle(.red).font(.footnote)
                }
            }
        } actions: {
            Button("Next") { saveAddress() }.buttonStyle(PrimaryButton())
        }
    }

    private func saveAddress() {
        if let editor {
            let a = line1, b = line2
            editor.editProject { $0.addressLine1 = a; $0.addressLine2 = b }
            step = .site
            return
        }
        guard let json = session.scanJSON,
              let project = store.createProject(scanJSON: json, usdz: session.usdz, mesh: session.meshData,
                                                floors: session.preview,
                                                addressLine1: line1.trimmingCharacters(in: .whitespaces),
                                                addressLine2: line2.trimmingCharacters(in: .whitespaces)) else {
            saveFailed = true
            return
        }
        // The scan is a home now; the safety copy is no longer needed.
        ScanViewController.markPartialUsed()
        editor = EditorModel(project: project, store: store)
        step = .site
    }

    // MARK: Site

    private var siteStep: some View {
        StepPage(number: 2, title: "Site plan", detail: "Put the home on its block. You can change this later.") {
            VStack(spacing: 12) {
                choiceRow("globe.asia.australia", "Satellite", "Aerial image for the address, to scale") {
                    siteChoice = SiteChoice(source: .satellite)
                }
                .disabled(line1.isEmpty)
                choiceRow("photo", "Drone photo", "A straight-down photo of the block") {
                    siteChoice = SiteChoice(source: .photo)
                }
            }
        } actions: {
            Button("No site plan") { step = .options }.buttonStyle(SecondaryButton())
        }
    }

    private func choiceRow(_ symbol: String, _ title: String, _ detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title2).frame(width: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.footnote).foregroundStyle(Theme.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
            }
            .padding(16)
            .cardStyle()
        }
        .buttonStyle(.plain)
    }

    private func finish(_ editor: EditorModel) {
        editor.saveNow()
        done(editor.project)
    }
}

// MARK: - 3D review

/// The scan as captured, checked while the user is still at the house. Scan shows the raw LiDAR shape,
/// Model shows RoomPlan's walls and furniture, Plan shows the floor plan and any gaps in it.
/// The scan can't be approved until every level closes into rooms with sizes, and the user has
/// confirmed that every room is there.
private struct ScanReview: View {
    @ObservedObject var session: ScanSession
    var approve: () -> Void
    var keepScanning: () -> Void
    @State private var view = Mode.scan
    @State private var allRoomsConfirmed = false

    enum Mode: String, CaseIterable, Identifiable {
        case scan = "Scan", model = "Model", plan = "Plan"
        var id: String { rawValue }
    }

    private var measured: Bool { !session.preview.isEmpty && session.preview.allSatisfy { $0.isMeasured } }
    private var assumed: Int { session.preview.reduce(0) { $0 + $1.assumedWallCount } }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(measured ? "Before you leave" : "The walls don't close yet").font(Theme.title(24))
                Text(summary).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 20)

            Picker("View", selection: $view) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Group {
                switch view {
                case .scan: ScanSceneView(content: .mesh(session.meshData))
                case .model: ScanSceneView(content: .model(session.usdz))
                case .plan: GapPlanView(floors: $session.preview)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white)

            VStack(alignment: .leading, spacing: 10) {
                if measured {
                    if assumed > 0 {
                        Label("\(assumed) wall\(assumed == 1 ? " was" : "s were") filled in by the app (dashed). Check \(assumed == 1 ? "it" : "them") against the house now.",
                              systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ScrollView {
                        Text(roomList).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 84)
                    if allRoomsConfirmed {
                        Button("Looks right") { approve() }.buttonStyle(PrimaryButton())
                        Button("Keep scanning") { keepScanning() }.buttonStyle(SecondaryButton())
                    } else {
                        Text("Is every room here?").font(.headline)
                        Button("Yes, all rooms") { allRoomsConfirmed = true }.buttonStyle(PrimaryButton())
                        Button("I missed a room") { keepScanning() }.buttonStyle(SecondaryButton())
                    }
                } else {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.footnote.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Keep scanning and point the phone at each red gap. Or tap two red dots on the plan to join them.")
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Keep scanning") { keepScanning() }.buttonStyle(PrimaryButton())
                    Button("Close gaps for me") { closeGaps() }.buttonStyle(SecondaryButton())
                    // Shown, but locked: the plan has no measurements yet.
                    Button("Looks right") {}.buttonStyle(SecondaryButton()).disabled(true).opacity(0.4)
                }
            }
            .padding(20)
        }
        .background(Theme.paper.ignoresSafeArea())
        .onAppear { if !measured { view = .plan } }
        .onChange(of: session.preview) { _, _ in
            // Any change to the plan needs the room check again.
            allRoomsConfirmed = false
            if !measured { view = .plan }
        }
    }

    private var summary: String {
        let rooms = session.preview.reduce(0) { $0 + $1.rooms.count }
        let area = session.preview.reduce(0) { $0 + $1.internalArea }
        let levels = session.preview.count
        if measured {
            return "\(rooms) room\(rooms == 1 ? "" : "s") on \(levels) level\(levels == 1 ? "" : "s"), about \(MeasureFormat.area(area)) inside. Check it against the house."
        }
        return "Rooms can only be measured once their walls join up. Fix this now, while you're still here."
    }

    /// What is stopping the plan being measured, across every level.
    private var problem: String {
        let gaps = session.preview.reduce(0) { $0 + ($1.openEnds.count + 1) / 2 }
        if gaps > 0 {
            return "\(gaps) gap\(gaps == 1 ? "" : "s") in the walls. Rooms can't be measured until \(gaps == 1 ? "it's" : "they're") closed."
        }
        return "No closed rooms were found, so there is nothing to measure. Keep scanning and walk the edge of each room."
    }

    /// "Ground Floor, 9 rooms: Living 4.6 x 4.5m, …"
    private var roomList: String {
        session.preview.map { floor in
            let rooms = floor.rooms.map { room -> String in
                let name = room.name.isEmpty ? room.kind.title : room.name
                guard let s = floor.size(of: room) else { return name }
                return "\(name) \(PlanText.size(s.length, s.width))"
            }
            return "\(floor.name), \(rooms.count) room\(rooms.count == 1 ? "" : "s"): " + rooms.joined(separator: ", ")
        }
        .joined(separator: "\n")
    }

    private func closeGaps() {
        var floors = session.preview
        for i in floors.indices where floors[i].needsClosing { floors[i].autoClose(maxGap: 6) }
        session.preview = floors
        view = .plan
    }
}

/// The floor plan on the review, with its gaps in red. Tap one red dot, then another, to join them.
private struct GapPlanView: View {
    @Binding var floors: [Floor]
    @State private var picked: Pick?

    struct Pick: Equatable {
        var floor: Int
        var end: UUID
    }

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                for (i, floor) in floors.enumerated() {
                    guard let vp = viewport(i, in: size) else { continue }
                    context.withCGContext { cg in
                        var options = PlanDrawOptions()
                        options.minimumFontSize = 8
                        options.markGaps = true
                        options.markAssumed = true
                        if let picked, picked.floor == i { options.pickedEnd = picked.end }
                        PlanRenderer.draw(floor, in: cg, viewport: vp, style: .make(.mono, accent: .black), options: options)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in handle(tap.location, in: geo.size) })
        }
    }

    private func viewport(_ i: Int, in size: CGSize) -> PlanViewport? {
        guard floors.indices.contains(i), let b = floors[i].bounds, !floors.isEmpty else { return nil }
        let gap: CGFloat = 16
        let width = (size.width - gap * CGFloat(floors.count - 1)) / CGFloat(floors.count)
        let rect = CGRect(x: CGFloat(i) * (width + gap), y: 0, width: width, height: size.height)
        return PlanViewport.fit(min: b.min, max: b.max, in: rect, margin: 24)
    }

    private func handle(_ location: CGPoint, in size: CGSize) {
        // The nearest red dot to the tap, on any level.
        var hit: (Pick, CGFloat)?
        for i in floors.indices {
            guard let vp = viewport(i, in: size) else { continue }
            for end in floors[i].openEnds {
                let p = vp.screen(end.position)
                let d = hypot(p.x - location.x, p.y - location.y)
                if d <= 30, hit == nil || d < hit!.1 { hit = (Pick(floor: i, end: end.vertexID), d) }
            }
        }
        guard let tapped = hit?.0 else {
            picked = nil
            return
        }
        if let first = picked, first.floor == tapped.floor, first.end != tapped.end {
            var copy = floors
            copy[first.floor].joinEnds(first.end, tapped.end)
            floors = copy
            picked = nil
        } else {
            picked = tapped
        }
    }
}

/// SceneKit view of either the LiDAR mesh or RoomPlan's USDZ.
private struct ScanSceneView: UIViewRepresentable {
    enum Content {
        case mesh(Data?)
        case model(Data?)
    }
    var content: Content

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .white
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        load(into: view)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}

    private func load(into view: SCNView) {
        let scene: SCNScene
        switch content {
        case .mesh(let data):
            scene = SCNScene()
            if let data, let node = MeshArchive.node(from: data) { scene.rootNode.addChildNode(node) }
        case .model(let data):
            if let data {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("review-\(UUID().uuidString).usdz")
                try? data.write(to: url)
                scene = (try? SCNScene(url: url)) ?? SCNScene()
            } else {
                scene = SCNScene()
            }
        }
        scene.background.contents = UIColor.white
        view.scene = scene
        // Look down at the whole home from above and to one side.
        let (lo, hi) = scene.rootNode.boundingBox
        let center = SCNVector3((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2)
        let size = max(hi.x - lo.x, hi.z - lo.z, 4)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 40
        camera.camera?.zFar = 500
        camera.position = SCNVector3(center.x - size * 0.5, center.y + size * 1.1, center.z + size * 0.9)
        camera.look(at: center)
        scene.rootNode.addChildNode(camera)
        view.pointOfView = camera
        view.defaultCameraController.target = center
    }
}

// MARK: - Fixtures and furniture

private struct OptionsStep: View {
    @ObservedObject var model: EditorModel
    var finish: () -> Void

    var body: some View {
        StepPage(number: 3, title: "On the plan", detail: "Choose what the scan puts on the plan. You can switch these any time.") {
            VStack(spacing: 12) {
                toggleRow("toilet", "Fixtures", "Toilet, bath, basin, cooktop, fridge, washer",
                          isOn: Binding(get: { model.project.showFixtures }, set: { v in model.editProject { $0.showFixtures = v } }))
                toggleRow("bed.double", "Furniture", "Beds, sofas, tables and desks, chairs, TV",
                          isOn: Binding(get: { model.project.showFurniture }, set: { v in model.editProject { $0.showFurniture = v } }))
                FloorPreview(floors: model.project.floors, template: model.project.template,
                             showFixtures: model.project.showFixtures, showFurniture: model.project.showFurniture)
                    .frame(height: 240)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line))
            }
        } actions: {
            Button("Make the floor plan") { finish() }.buttonStyle(PrimaryButton())
        }
    }

    private func toggleRow(_ symbol: String, _ title: String, _ detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title3).frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.footnote).foregroundStyle(Theme.muted)
                }
            }
        }
        .tint(Theme.ink)
        .padding(16)
        .cardStyle()
    }
}

// MARK: - Shared

/// One page of the after-scan steps.
struct StepPage<Content: View, Actions: View>: View {
    var number: Int
    var title: String
    var detail: String
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Step \(number) of 3").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    Text(title).font(Theme.title(28))
                    Text(detail).foregroundStyle(Theme.muted)
                    content
                }
                .padding(20)
            }
            VStack(spacing: 10) { actions }.padding(20)
        }
        .background(Theme.paper.ignoresSafeArea())
    }
}

extension View {
    func fieldStyle() -> some View {
        self.font(.system(size: 17))
            .padding(.horizontal, 14)
            .frame(height: 50)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))
    }
}

/// Static preview of each level, side by side.
struct FloorPreview: View {
    var floors: [Floor]
    var template: PlanTemplate = .colour
    var showFixtures = true
    var showFurniture = true

    var body: some View {
        Canvas { context, size in
            guard !floors.isEmpty else { return }
            let gap: CGFloat = 16
            let width = (size.width - gap * CGFloat(floors.count - 1)) / CGFloat(floors.count)
            for (i, floor) in floors.enumerated() {
                guard let b = floor.bounds else { continue }
                let rect = CGRect(x: CGFloat(i) * (width + gap), y: 0, width: width, height: size.height)
                let vp = PlanViewport.fit(min: b.min, max: b.max, in: rect, margin: 20)
                context.withCGContext { cg in
                    var options = PlanDrawOptions()
                    options.minimumFontSize = 8
                    options.showFixtures = showFixtures
                    options.showFurniture = showFurniture
                    PlanRenderer.draw(floor, in: cg, viewport: vp, style: .make(template, accent: .black), options: options)
                }
            }
        }
    }
}
