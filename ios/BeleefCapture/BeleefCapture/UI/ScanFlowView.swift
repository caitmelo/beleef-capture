import CoreLocation
import SceneKit
import SwiftUI

/// Scan → check the scan (only if a room was estimated) → address → the finished plan, ready to share.
/// The first scan also asks about the site plan and what goes on the plan; later scans reuse those choices.
/// Calls `done` with the saved home to open it for editing, or nil if the scan was discarded.
struct ScanFlowView: View {
    /// The filming-permission tick made before the camera opened.
    var consent: FilmingConsent? = nil
    /// The plan was finished and closed without opening the editor.
    var closed: (Project) -> Void = { _ in }
    /// The plan has just been made: anything that follows the scan (an inspection report) can start now.
    var prepared: (Project) -> Void = { _ in }
    var done: (Project?) -> Void
    @EnvironmentObject private var store: ProjectStore
    @StateObject private var session = ScanSession()
    @State private var step = Step.capture
    @State private var editor: EditorModel?
    @State private var siteChoice: SiteChoice?
    @State private var confirmCancel = false
    @State private var line1 = ""
    /// Where the phone was, kept even when the address couldn't be looked up (no connection).
    @State private var placeLatitude: Double?
    @State private var placeLongitude: Double?
    @State private var line2 = ""
    @State private var saveFailed = false
    /// The agent wants an inspection report from this walk too.
    @AppStorage("scanInspectionKind") private var inspectKindRaw = ""
    private var alsoInspect: Bool { !inspectKindRaw.isEmpty }
    @State private var marks = 0

    enum Step { case capture, address, site, options, finished }

    /// Nothing was estimated and the choices are already known, so there is nothing to check.
    private var skipsReview: Bool {
        store.hasRememberedChoices && !session.preview.contains { !$0.approximateRooms.isEmpty }
    }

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
                    if skipsReview {
                        processing
                    } else {
                        ScanReview(session: session, approve: approve, keepScanning: { session.resume() })
                    }
                case .failed(let message): failure(message)
                }
            case .address:
                addressStep
            case .site:
                siteStep
            case .options:
                if let editor { OptionsStep(model: editor) { finishChoices(editor) } }
            case .finished:
                if let editor {
                    FinishedPlanStep(model: editor, edit: { finish(editor) }, close: {
                        editor.saveNow()
                        closed(editor.project)
                    })
                }
            }
        }
        .onChange(of: step) { _, now in
            if now == .finished, let editor {
                editor.saveNow()
                prepared(editor.project)
            }
        }
        .onChange(of: session.phase) { _, phase in
            if phase == .review, step == .capture, skipsReview { approve() }
        }
        .statusBarHidden(step == .capture && session.phase == .scanning)
        .animation(.easeInOut(duration: 0.2), value: step)
        .confirmationDialog("Stop this scan?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Discard scan", role: .destructive) {
                session.cancel()
                session.video.discard()
                // Only this explicit choice lets go of the saved scan.
                ScanViewController.markPartialUsed()
                done(nil)
            }
            Button("Keep scanning", role: .cancel) {}
        } message: {
            Text("What you've scanned so far will be lost.")
        }
        .sheet(item: $siteChoice, onDismiss: { if step == .site { step = .options } }) { choice in
            if let editor { SitePlanScreen(model: editor, initial: choice.source) }
        }
        .onAppear {
            if alsoInspect {
                session.video.setLive(InspectionAI.liveChecker(server: UserDefaults.standard.string(forKey: InspectionAI.serverKey) ?? ""))
            }
            session.place.onPlace = { a, b, where_ in
                if line1.isEmpty { line1 = a }
                if line2.isEmpty { line2 = b }
                placeLatitude = where_.latitude
                placeLongitude = where_.longitude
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
                    HStack {
                        ScanMiniMap(map: session.map)
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    if session.damageCue {
                        coachPill(InspectionCue.damage.text)
                    } else if !session.coach.isEmpty {
                        coachPill(session.coach)
                    } else if alsoInspect {
                        // Quiet moments are used for the inspection's own reminders.
                        TimelineView(.periodic(from: .now, by: 9)) { ctx in
                            let turn = Int(ctx.date.timeIntervalSince(session.startedAt) / 9) % 3
                            if turn == 1 { coachPill(InspectionCue.cupboards.text) }
                            if turn == 2 { coachPill("Point at the floor and ceiling") }
                        }
                    }
                    if let warning = session.warning, warning != session.coach { coachPill(warning) }
                    if alsoInspect {
                        Button {
                            session.video.mark()
                            marks += 1
                        } label: {
                            Label(marks == 0 ? "Mark this" : "Mark this (\(marks))", systemImage: "flag.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(.black.opacity(0.6), in: Capsule())
                        }
                        .padding(.horizontal, 20)
                    }
                    // Never blocked: the app finishes the plan and lists what it had to estimate.
                    Button("Finish scan") { session.complete() }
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

    private func approve() {
        // Close the video of the walk before the camera goes, so it can become an inspection.
        session.video.finish { _ in }
        // The camera isn't needed any more.
        session.cancel()
        step = .address
    }

    // MARK: Address

    private var addressStep: some View {
        StepPage(number: 1, total: store.hasRememberedChoices ? 1 : 3, title: "Address",
                 detail: "Printed on the plan and used to find the satellite image.") {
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
            Button("Continue") { saveAddress() }.buttonStyle(PrimaryButton())
        }
    }

    private func saveAddress() {
        if let editor {
            let a = line1, b = line2
            editor.editProject { $0.addressLine1 = a; $0.addressLine2 = b }
            step = store.hasRememberedChoices ? .finished : .site
            return
        }
        guard let json = session.scanJSON,
              let project = store.createProject(scanJSON: json, usdz: session.usdz, mesh: session.meshData,
                                                floors: session.preview,
                                                addressLine1: line1.trimmingCharacters(in: .whitespaces),
                                                addressLine2: line2.trimmingCharacters(in: .whitespaces),
                                                consent: consent) else {
            saveFailed = true
            return
        }
        // The scan is a home now; the safety copy is no longer needed.
        ScanViewController.markPartialUsed()
        ProjectStore.adoptScanVideo(for: project.id)
        var made = project
        // With no address yet, the spot is kept so the address can be filled in once there is a connection.
        if made.addressLine1.isEmpty, made.site.latitude == nil, let lat = placeLatitude, let lon = placeLongitude {
            made.site.latitude = lat
            made.site.longitude = lon
            store.save(made)
        }
        editor = EditorModel(project: made, store: store)
        // The choices made last time are already on the plan, so later scans go straight to it.
        step = store.hasRememberedChoices ? .finished : .site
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
                if LotGeometry.addressIsNSW(line1 + " " + line2) ?? true {
                    choiceRow("square.dashed", "Lot boundary (NSW)", "The block's outline from the NSW land records") {
                        siteChoice = SiteChoice(source: .lot)
                    }
                    .disabled(line1.isEmpty)
                }
                NeedsInternetNote(queued: "Satellite and the lot boundary are fetched when you're back online. A drone photo works now.")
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

    /// The first scan's choices are kept for every scan after it.
    private func finishChoices(_ editor: EditorModel) {
        editor.saveNow()
        store.rememberChoices(from: editor.project)
        step = .finished
    }

    private func finish(_ editor: EditorModel) {
        editor.saveNow()
        done(editor.project)
    }
}

// MARK: - 3D review

/// The scan as captured, checked while the user is still at the house. Scan shows the raw LiDAR shape,
/// Model shows RoomPlan's walls and furniture, Plan shows the floor plan.
/// Saving is never blocked: the app has already finished the plan, and a red box lists any room it
/// had to estimate. Each can be scanned by itself or given a typed size, or left as it is.
private struct ScanReview: View {
    @ObservedObject var session: ScanSession
    var approve: () -> Void
    var keepScanning: () -> Void
    @State private var view = Mode.scan
    @State private var fixing: Fix?

    enum Mode: String, CaseIterable, Identifiable {
        case scan = "Scan", model = "Model", plan = "Plan"
        var id: String { rawValue }
    }

    struct Fix: Identifiable {
        var id: UUID
        var floor: Int
        var name: String
    }

    private var approximate: [(id: UUID, floor: Int, name: String)] {
        session.preview.enumerated().flatMap { i, f in
            f.approximateRooms.map { (id: $0.id, floor: i, name: ApproximateText.name($0)) }
        }
    }

    private var roomCount: Int { session.preview.reduce(0) { $0 + $1.rooms.count } }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Check your scan").font(Theme.title(24))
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
                case .plan: ReviewPlanView(floors: session.preview)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white)

            VStack(alignment: .leading, spacing: 10) {
                if !approximate.isEmpty {
                    ApproximateBox(rooms: approximate, roomCount: roomCount) { id, floor in
                        if let room = approximate.first(where: { $0.id == id }) {
                            fixing = Fix(id: id, floor: floor, name: room.name)
                        }
                    }
                }
                Button("Save") { approve() }.buttonStyle(PrimaryButton())
                Button("Keep scanning") { keepScanning() }.buttonStyle(SecondaryButton())
            }
            .padding(20)
        }
        .background(Theme.paper.ignoresSafeArea())
        .onAppear { if !approximate.isEmpty { view = .plan } }
        .sheet(item: $fixing) { fix in
            FixRoomSheet(session: session, fix: fix, scanRoom: {
                fixing = nil
                session.coach = "Scan \(fix.name): point at each wall, floor to ceiling"
                keepScanning()
            })
            .presentationDetents([.medium])
        }
    }

    private var summary: String {
        let area = session.preview.reduce(0) { $0 + $1.internalArea }
        let levels = session.preview.count
        return "\(roomCount) room\(roomCount == 1 ? "" : "s") on \(levels) level\(levels == 1 ? "" : "s"), about \(MeasureFormat.area(area)) inside. Every room has a size."
    }
}

/// Fix one room the scanner couldn't complete: scan just that room, or type its size.
private struct FixRoomSheet: View {
    @ObservedObject var session: ScanSession
    var fix: ScanReview.Fix
    var scanRoom: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var width = ""
    @State private var depth = ""
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("The scanner couldn't complete this room, so its size is the app's estimate.")
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Scan this room") { scanRoom() }.buttonStyle(PrimaryButton())
                Text("Walk in, or stand at the door, and scan only this room. It joins the rest of the plan.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
                Text("Or enter its size").font(.headline)
                HStack(spacing: 10) {
                    TextField("Width m", text: $width).keyboardType(.decimalPad).fieldStyle()
                    TextField("Depth m", text: $depth).keyboardType(.decimalPad).fieldStyle()
                    Button("Set") { apply() }
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18).frame(height: 50)
                        .background(Theme.ink, in: Capsule())
                }
                if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
                Spacer(minLength: 0)
            }
            .padding(20)
            .navigationTitle(fix.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard session.preview.indices.contains(fix.floor),
              let room = session.preview[fix.floor].rooms.first(where: { $0.id == fix.id }) else { return }
        let poly = session.preview[fix.floor].polygon(of: room)
        guard poly.count >= 3 else { return }
        let xs = poly.map(\.x), ys = poly.map(\.y)
        width = String(format: "%.2f", xs.max()! - xs.min()!)
        depth = String(format: "%.2f", ys.max()! - ys.min()!)
    }

    private func apply() {
        guard let w = MetresField.parse(width), let d = MetresField.parse(depth), w >= 0.3, d >= 0.3,
              session.preview.indices.contains(fix.floor) else {
            problem = "Enter both sizes in metres."
            return
        }
        var floors = session.preview
        guard floors[fix.floor].setRoomExtent(fix.id, horizontal: true, to: w),
              floors[fix.floor].setRoomExtent(fix.id, horizontal: false, to: d) else {
            problem = "Couldn't resize this room. Save, then tap one of its walls on the plan and type the length."
            return
        }
        floors[fix.floor].confirmRoom(fix.id)
        session.preview = floors
        // Kept, so the size survives if more is scanned before saving.
        session.enteredSizes[fix.name] = (width: w, depth: d)
        dismiss()
    }
}

/// The floor plan on the review. Rooms the app had to estimate are outlined in red.
private struct ReviewPlanView: View {
    var floors: [Floor]

    var body: some View {
        Canvas { context, size in
            guard !floors.isEmpty else { return }
            let gap: CGFloat = 16
            let width = (size.width - gap * CGFloat(floors.count - 1)) / CGFloat(floors.count)
            for (i, floor) in floors.enumerated() {
                guard let b = floor.bounds else { continue }
                let rect = CGRect(x: CGFloat(i) * (width + gap), y: 0, width: width, height: size.height)
                let vp = PlanViewport.fit(min: b.min, max: b.max, in: rect, margin: 24)
                context.withCGContext { cg in
                    var options = PlanDrawOptions()
                    options.minimumFontSize = 8
                    options.markAssumed = true
                    PlanRenderer.draw(floor, in: cg, viewport: vp, style: .make(.mono, accent: .black), options: options)
                }
            }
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
        // A turntable: it spins and tilts but can never be rolled over or taken under the floor.
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.minimumVerticalAngle = 15
        view.defaultCameraController.maximumVerticalAngle = 85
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
            Text("These choices are remembered for your next scan.").font(.footnote).foregroundStyle(Theme.muted)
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
    /// How many steps there are. With one, the "Step 1 of 1" line is left out.
    var total: Int = 3
    var title: String
    var detail: String
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if total > 1 {
                        Text("Step \(number) of \(total)").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    }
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
