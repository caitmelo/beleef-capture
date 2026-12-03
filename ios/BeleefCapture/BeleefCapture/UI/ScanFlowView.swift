import CoreLocation
import SceneKit
import SwiftUI

/// Scan → check the 3D scan → address → site plan → what goes on the plan → the editor.
/// Every step is shown, with last time's choices already selected, and every step has a back button.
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
    /// The site plan picked on the site step. Starts on what was chosen last time.
    @State private var sitePick = SiteSource.none
    @State private var sitePickSet = false
    /// The scan was approved: the camera has gone, so coming back to the check can't scan more.
    @State private var approved = false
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
    @State private var roomCue: InspectionCue?
    @State private var cueUntil = Date.distantPast
    @State private var nextCueAt = Date.distantPast
    @State private var cueCounts: [String: Int] = [:]
    private let cueClock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    /// The last thing named outside with "Mark here", shown for a moment as confirmation.
    @State private var yardMarked: String?
    // The whole-house checklist on the scan screen.
    @State private var listOpen = false
    @State private var groundDone = false
    @State private var upperDone = false
    @State private var noStairs = false
    @State private var noOutdoor = false
    /// 0 not answered, 1 scanned, 2 none here.
    @State private var garage = 0
    @State private var finishCheck = false
    @State private var pickingOutdoor = false
    @State private var namingOutdoor = false

    enum Step { case capture, address, site, options }

    /// One row of the site step.
    struct SiteOption: Identifiable {
        var source: SiteSource
        var title: String
        var detail: String
        var id: String { source.rawValue }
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
                    // The 3D scan is always shown to be checked before anything is made from it.
                    ScanReview(session: session, approved: approved, approve: approve, keepScanning: { session.resume() })
                case .failed(let message): failure(message)
                }
            case .address:
                addressStep
            case .site:
                siteStep
            case .options:
                if let editor { OptionsStep(model: editor, back: { step = .site }) { finishChoices(editor) } }
            }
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
            // Lined up on its own page; closing it carries on to the next step.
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
                        .fixedSize(horizontal: false, vertical: true)
                    if session.heat != .fine {
                        Text("To cool it down: take the case off, keep it out of the sun and wait a minute or two.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("When you resume, point at somewhere you already scanned so the app finds its place.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(session.heat == .hot ? "Resume anyway" : "Resume scanning") { session.resume() }.buttonStyle(PrimaryButton())
                    Button("Finish with what I have") { session.complete() }.buttonStyle(SecondaryButton())
                }
                .padding(20)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .padding(20)
            } else {
                VStack(spacing: 12) {
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 8) {
                            if session.levelCount > 1 { levelSwitcher }
                            ScanMiniMap(map: session.map)
                        }
                        Spacer()
                        checklist
                    }
                    .padding(.horizontal, 20)
                    if session.findingPlace {
                        findingPlaceCard
                    } else if session.heat == .warm {
                        heatCard
                    } else if session.damageCue {
                        coachPill(InspectionCue.damage.text)
                    } else if !session.coach.isEmpty {
                        coachPill(session.coach)
                    } else if alsoInspect, let cue = roomCue {
                        // Quiet moments are used for the inspection's own reminders, and only ones that
                        // fit the room the scanner can tell the user is in.
                        coachPill(cue.text)
                    }
                    if let warning = session.warning, warning != session.coach, session.heat == .fine { coachPill(warning) }
                    if session.outdoorMode != nil {
                        outdoorControls
                    } else if session.climbing {
                        coachPill("Walk the stairs slowly, then tap when you're on the next floor")
                        Button("I'm on the next floor") { session.arrivedOnLevel() }
                            .buttonStyle(SecondaryButton())
                            .padding(.horizontal, 20)
                    } else if finishCheck {
                        finishCard
                    } else {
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
                        if session.outside, session.outdoorMode == nil { yardStrip }
                        HStack(spacing: 8) {
                            scanChip("pause.fill", "Pause") { session.pause() }
                            scanChip("arrow.up.right", "Upstairs") { session.changeLevel(1) }
                            if session.level > 0 { scanChip("arrow.down.right", "Downstairs") { session.changeLevel(-1) } }
                            scanChip("sun.max", "Outdoor area") { pickingOutdoor = true }
                        }
                        .padding(.horizontal, 20)
                        if pickingOutdoor {
                            HStack(spacing: 8) {
                                scanChip("figure.walk", "Walk the edge") { pickingOutdoor = false; session.startOutdoor(.walk) }
                                scanChip("scope", "Tap the corners") { pickingOutdoor = false; session.startOutdoor(.corners) }
                                scanChip("xmark", "Cancel") { pickingOutdoor = false }
                            }
                            .padding(.horizontal, 20)
                        }
                        // Never blocked: the app finishes the plan and lists what it had to estimate.
                        Button("Finish scan") {
                            if missing.isEmpty { session.complete() } else { finishCheck = true }
                        }
                        .buttonStyle(SecondaryButton())
                        .padding(.horizontal, 20)
                    }
                }
                .padding(.bottom, 12)
            }
        }
        .background {
            // A paused scan dims, so it is plain the camera has stopped.
            if case .paused = session.phase { Color.black.opacity(0.55).ignoresSafeArea() }
        }
        .onReceive(cueClock) { now in tickRoomCue(now) }
        .onChange(of: session.wallCount) { _, count in
            if count >= 4 {
                if session.level == 0 { groundDone = true } else { upperDone = true }
            }
        }
    }

    // MARK: Room reminders

    /// A reminder that fits the room is shown for four seconds, at most twice per kind of room, with
    /// a gap between reminders. With no room known nothing room-specific is shown.
    private func tickRoomCue(_ now: Date) {
        guard alsoInspect, step == .capture, session.phase == .scanning else {
            if roomCue != nil { roomCue = nil }
            return
        }
        if roomCue != nil {
            if now >= cueUntil {
                roomCue = nil
                nextCueAt = now.addingTimeInterval(10)
            }
            return
        }
        guard now >= nextCueAt, let kind = RoomCues.kind(fromSeen: session.nearby) else { return }
        for cue in RoomCues.cues(for: kind) {
            let key = kind.rawValue + "." + cue.rawValue
            if (cueCounts[key] ?? 0) >= 2 { continue }
            cueCounts[key] = (cueCounts[key] ?? 0) + 1
            roomCue = cue
            cueUntil = now.addingTimeInterval(4)
            return
        }
    }

    /// Outside: the yard is being recorded by itself. Naming things as you pass is optional.
    private var yardStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "sun.max.fill")
                    Text(yardMarked.map { "\($0) marked" } ?? "Outside · recording the yard")
                }
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(.black.opacity(0.6), in: Capsule())
                ForEach(["Pool", "Garden bed", "Shed", "Paving", "Driveway", "Other"], id: \.self) { kind in
                    Button {
                        session.markYard(kind)
                        yardMarked = kind
                    } label: {
                        Text(kind).font(.system(size: 12)).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(.black.opacity(0.45), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
    }

    // MARK: Whole-house checklist

    /// What a whole-house scan should cover. Ticks come from the scan; a row can also be marked "none here".
    private var checklist: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { listOpen.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "checklist")
                    Text("\(doneCount) of 6")
                    Image(systemName: listOpen ? "chevron.down" : "chevron.up").font(.caption2.weight(.bold))
                }
                .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(.plain)
            if listOpen {
                listRow("Ground floor", groundDone ? .done : .todo, toggle: nil)
                listRow("Stairs", session.stairsMarked ? .done : (noStairs ? .none : .todo)) { noStairs.toggle() }
                listRow("Upstairs", (session.levelCount > 1 && upperDone) ? .done : (noStairs ? .none : .todo), toggle: nil)
                listRow("Outdoor areas", session.outdoorCount > 0 ? .done : (noOutdoor ? .none : .todo)) { noOutdoor.toggle() }
                listRow("Garage", garage == 1 ? .done : (garage == 2 ? .none : .todo)) { garage = (garage + 1) % 3 }
                listRow("Back at the front door", session.backAtStart ? .done : .todo, toggle: nil)
                Text("Tap a row to mark it as not here.").font(.system(size: 10)).opacity(0.7)
                // Rarely needed: the app finds most glass doors itself.
                Button("Mark glass…") { session.startOutdoor(.glass) }
                    .font(.system(size: 12)).buttonStyle(.plain).opacity(0.8)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .frame(maxWidth: 170, alignment: .trailing)
    }

    private enum Tick { case todo, done, none }

    private func listRow(_ title: String, _ tick: Tick, toggle: (() -> Void)?) -> some View {
        Button {
            toggle?()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: tick == .done ? "checkmark.circle.fill" : (tick == .none ? "minus.circle" : "circle"))
                Text(title).strikethrough(tick == .none)
            }
            .font(.system(size: 13))
            .opacity(tick == .none ? 0.6 : 1)
        }
        .buttonStyle(.plain)
        .disabled(toggle == nil)
    }

    private var doneCount: Int {
        var n = 0
        if groundDone { n += 1 }
        if session.stairsMarked || noStairs { n += 1 }
        if (session.levelCount > 1 && upperDone) || noStairs { n += 1 }
        if session.outdoorCount > 0 || noOutdoor { n += 1 }
        if garage != 0 { n += 1 }
        if session.backAtStart { n += 1 }
        return n
    }

    /// What a whole-house scan still lacks, in plain words. Finishing is never blocked.
    private var missing: [String] {
        var out: [String] = []
        if session.gapCount > 0 { out.append("\(session.gapCount) gap\(session.gapCount == 1 ? "" : "s") in the walls (red dots on the map)") }
        if !session.stairsMarked && !noStairs { out.append("No stairs or upper floor captured. Tap Upstairs before you climb, or mark Stairs as not here.") }
        if session.outdoorCount == 0 && !noOutdoor { out.append("No outdoor areas captured (balcony, deck, courtyard)") }
        if garage == 0 { out.append("Garage not ticked") }
        if !session.backAtStart { out.append("You haven't come back to where you started. Finishing at the front door makes the plan more accurate.") }
        return out
    }

    private var finishCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Before you finish").font(.headline)
            ForEach(missing, id: \.self) { line in
                Label(line, systemImage: "exclamationmark.circle").font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button("Keep scanning") { finishCheck = false }.buttonStyle(SecondaryButton())
                Button("Finish anyway") { finishCheck = false; session.complete() }.buttonStyle(PrimaryButton())
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 20)
    }

    private var levelSwitcher: some View {
        HStack(spacing: 6) {
            ForEach(0..<session.levelCount, id: \.self) { level in
                Button(level == 0 ? "G" : "\(level)") { session.showLevel(level) }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(session.mapLevel == level ? Color.black : Color.white)
                    .frame(width: 30, height: 26)
                    .background(session.mapLevel == level ? Color.white : Color.black.opacity(0.6), in: Capsule())
            }
        }
        .accessibilityLabel("Level shown on the map")
    }

    private func scanChip(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(.black.opacity(0.6), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var heatCard: some View {
        VStack(spacing: 10) {
            Text("The iPhone is getting hot").font(.headline)
            Text("Pause for a minute or two. Nothing is lost, and you carry on from where you stopped.")
                .font(.footnote).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button("Pause to cool down") { session.pause("Paused to cool down. Your scan is saved.") }.buttonStyle(PrimaryButton())
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 20)
    }

    private var findingPlaceCard: some View {
        VStack(spacing: 10) {
            Text("Point at somewhere you already scanned").font(.headline).multilineTextAlignment(.center)
            Text("The app is finding its place so new rooms join the old ones.")
                .font(.footnote).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if session.placeLost {
                Button("Can't find it. Carry on anyway") { session.startNewPart() }.buttonStyle(SecondaryButton())
                Text("What you scan next is kept as its own part and fitted to the plan afterwards.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 20)
    }

    /// Walking or tapping out a balcony, deck or courtyard the scanner can't see as a room.
    private var outdoorControls: some View {
        VStack(spacing: 10) {
            if namingOutdoor {
                coachPill("What is it?")
                HStack(spacing: 8) {
                    scanChip("square", "Balcony") { saveOutdoor("balcony") }
                    scanChip("square", "Deck") { saveOutdoor("deck") }
                }
                HStack(spacing: 8) {
                    scanChip("square", "Courtyard") { saveOutdoor("patio") }
                    scanChip("square", "Terrace") { saveOutdoor("alfresco") }
                }
                .padding(.bottom, 2)
            } else {
                if session.outdoorMode == .walk {
                    coachPill("Walk right round the edge, back to where you started")
                } else if session.outdoorMode == .glass {
                    coachPill(session.outdoorPoints.isEmpty ? "Aim the + at the floor at one end of the glass" : "Now the other end of the glass")
                    Button("Mark this end") { session.addOutdoorCorner() }.buttonStyle(PrimaryButton())
                } else {
                    coachPill("Aim the + at each corner on the floor, then tap Add corner (\(session.outdoorPoints.count))")
                    Button("Add corner") { session.addOutdoorCorner() }.buttonStyle(PrimaryButton())
                }
                HStack(spacing: 8) {
                    scanChip("xmark", "Cancel") { session.finishOutdoor(nil) }
                    if session.outdoorMode != .glass {
                        scanChip("checkmark", "Done") {
                            if session.outdoorPoints.count >= 3 { namingOutdoor = true } else { session.finishOutdoor(nil) }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .overlay(alignment: .top) {
            // The aiming mark for tapping corners sits in the middle of the screen.
            if session.outdoorMode == .corners || session.outdoorMode == .glass, !namingOutdoor {
                Image(systemName: "plus").font(.system(size: 30, weight: .light)).foregroundStyle(.white)
                    .shadow(radius: 2)
                    .offset(y: -UIScreen.main.bounds.height * 0.42)
                    .allowsHitTesting(false)
            }
        }
    }

    private func saveOutdoor(_ kind: String) {
        namingOutdoor = false
        noOutdoor = false
        session.finishOutdoor(kind)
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
        if !approved {
            // Close the video of the walk before the camera goes, so it can become an inspection.
            session.video.finish { _ in }
            // The camera isn't needed any more.
            session.cancel()
            approved = true
        }
        step = .address
    }

    // MARK: Address

    private var addressStep: some View {
        StepPage(number: 1, title: "Where is it?",
                 detail: "Filled from your location. Printed on the plan.",
                 back: { step = .capture }) {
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
            step = .site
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
        // What was recorded outside becomes the yard on the site plan, in the background.
        ProjectStore.adoptOutdoor(for: project.id)
        YardBuilder.shared.run(project.id, store: store)
        var made = project
        // With no address yet, the spot is kept so the address can be filled in once there is a connection.
        if made.addressLine1.isEmpty, made.site.latitude == nil, let lat = placeLatitude, let lon = placeLongitude {
            made.site.latitude = lat
            made.site.longitude = lon
            store.save(made)
        }
        editor = EditorModel(project: made, store: store)
        // The choices made last time are already selected on the next two steps.
        step = .site
    }

    // MARK: Site

    /// The site plans on offer for this home, in the order shown.
    private var siteSources: [SiteOption] {
        var list = [
            SiteOption(source: SiteSource.satellite, title: "Satellite", detail: "Aerial image for the address, to scale"),
            SiteOption(source: SiteSource.photo, title: "Drone photo", detail: "A straight-down photo of the block"),
        ]
        if LotGeometry.addressIsNSW(line1 + " " + line2) ?? true {
            list.append(SiteOption(source: SiteSource.lot, title: "Lot boundary (NSW)", detail: "The block's outline from the NSW land records"))
        }
        if let id = editor?.project.id, ProjectStore.hasOutdoor(id) {
            list.append(SiteOption(source: SiteSource.walk, title: "Your walk outside", detail: "The yard as you filmed it on this scan"))
        }
        list.append(SiteOption(source: SiteSource.none, title: "No site plan", detail: "Floor plan only"))
        return list
    }

    private var siteStep: some View {
        StepPage(number: 2, title: "Site plan", detail: "Shown beside the floor plan on the sheet.",
                 back: { step = .address }) {
            VStack(spacing: 12) {
                ForEach(siteSources) { option in
                    siteRow(option.source, option.title, option.detail)
                }
                NeedsInternetNote(queued: "Satellite and the lot boundary are fetched when you're back online. A drone photo works now.")
            }
        } actions: {
            Button("Continue") { continueFromSite() }.buttonStyle(PrimaryButton())
        }
        .onAppear {
            guard !sitePickSet else { return }
            sitePickSet = true
            // Last time's choice is already selected, so this step is one tap.
            let wanted = store.rememberedSiteSource
            sitePick = siteSources.contains(where: { $0.source == wanted }) ? wanted : SiteSource.none
            if sitePick == SiteSource.none, let id = editor?.project.id, ProjectStore.hasOutdoor(id), !store.hasRememberedChoices {
                sitePick = SiteSource.walk
            }
        }
    }

    private func siteRow(_ source: SiteSource, _ title: String, _ detail: String) -> some View {
        let needsAddress = (source == SiteSource.satellite || source == SiteSource.lot) && line1.isEmpty
        return Button {
            sitePick = source
        } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundStyle(Theme.ink)
                    Text(needsAddress ? "Needs the address. Go back to add it." : detail)
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
                Spacer()
                ZStack {
                    Circle().stroke(Theme.ink, lineWidth: 2).frame(width: 22, height: 22)
                    if sitePick == source { Circle().fill(Theme.ink).frame(width: 10, height: 10) }
                }
            }
            .padding(16)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(sitePick == source ? Theme.ink : Theme.line, lineWidth: sitePick == source ? 2 : 1))
        }
        .buttonStyle(.plain)
        .disabled(needsAddress)
        .opacity(needsAddress ? 0.5 : 1)
        .accessibilityAddTraits(sitePick == source ? .isSelected : [])
    }

    /// Satellite, a drone photo and the lot boundary are lined up on their own page, then the flow carries on.
    private func continueFromSite() {
        guard let editor else { return }
        switch sitePick {
        case .none:
            editor.editProject { $0.site.showOnPlan = false }
            step = .options
        case .walk:
            // The yard is drawn from the walk in the background and appears on the sheet when ready.
            editor.editProject { p in
                if p.site.source == SiteSource.none { p.site.source = SiteSource.walk }
                p.site.showOnPlan = true
            }
            step = .options
        case .satellite, .photo, .lot:
            siteChoice = SiteChoice(source: sitePick)
        }
    }

    /// The first scan's choices are kept for every scan after it.
    private func finishChoices(_ editor: EditorModel) {
        editor.saveNow()
        store.rememberChoices(from: editor.project)
        // "Make the floor plan": straight into the editor, with the labelled, measured plan.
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
    /// Already approved once (the user came back from the address): the camera has gone.
    var approved = false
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
    private var outsideDoors: Int { session.preview.reduce(0) { $0 + $1.doorsToNowhere().count } }
    private var meshChecks: [PlanChecksBox.Row] { PlanChecksBox.rows(in: session.preview) }
    @State private var saidNoOutdoor = false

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
                if !meshChecks.isEmpty {
                    // What the mesh showed: already on the plan, one tap to keep or take off.
                    PlanChecksBox(rows: meshChecks, keep: { row in
                        guard session.preview.indices.contains(row.floor) else { return }
                        session.preview[row.floor].keepCheck(row.id)
                    }, remove: { row in
                        guard session.preview.indices.contains(row.floor) else { return }
                        session.preview[row.floor].removeCheck(row.id)
                    })
                }
                if outsideDoors > 0, session.outdoorCount == 0, !saidNoOutdoor {
                    // An outside door with nothing drawn beyond it usually opens onto a balcony or deck.
                    VStack(alignment: .leading, spacing: 8) {
                        Text(outsideDoors == 1 ? "Is there a balcony or deck outside this door?"
                                               : "Is there a balcony or deck outside these \(outsideDoors) doors?")
                            .font(.subheadline.weight(.semibold))
                        Text("The scanner can't see outdoor areas. Walk the edge and it is added to the plan.")
                            .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 10) {
                            Button("No") { saidNoOutdoor = true }.buttonStyle(SecondaryButton())
                            Button("Add outdoor area") {
                                session.coach = "Go outside, tap Outdoor area, then walk its edge"
                                keepScanning()
                            }
                            .buttonStyle(PrimaryButton())
                        }
                    }
                    .padding(14)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line))
                }
                Button("Looks right") { approve() }.buttonStyle(PrimaryButton())
                if !approved {
                    Button("Keep scanning") { keepScanning() }.buttonStyle(SecondaryButton())
                }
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
        let open = session.preview.reduce(0) { $0 + $1.openEnds.count }
        let tail = open == 0 ? "Every room has a size."
            : "\(open) wall end\(open == 1 ? " is" : "s are") still open: the app won't guess a wall across a wide gap. Keep scanning there, or close it on the plan."
        return "\(roomCount) room\(roomCount == 1 ? "" : "s") on \(levels) level\(levels == 1 ? "" : "s"), about \(MeasureFormat.area(area)) inside. Turn it with one finger. \(tail)"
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
    var back: () -> Void
    var finish: () -> Void

    var body: some View {
        StepPage(number: 3, title: "What goes on the plan?", detail: "You can change these any time.", back: back) {
            VStack(spacing: 12) {
                toggleRow("toilet", "Fixtures", "Toilet, bath, basin, shower, cooktop, laundry",
                          isOn: Binding(get: { model.project.showFixtures }, set: { v in model.editProject { $0.showFixtures = v } }))
                toggleRow("bed.double", "Furniture", "Beds, sofas, tables, desks, cars",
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
    /// The step before this one. Every step after the scan can be stepped back from.
    var back: (() -> Void)? = nil
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let back {
                        Button(action: back) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(Theme.ink)
                                .frame(width: 44, height: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Back")
                        .padding(.bottom, -10)
                    }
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
