import CoreLocation
import SceneKit
import SwiftUI

/// Scan → check the 3D scan → address → site plan → what goes on the plan → the editor.
/// Every step is shown, with last time's choices already selected, and every step has a back button.
/// Calls `done` with the saved home to open it for editing, or nil if the scan was discarded.
struct ScanFlowView: View {
    /// The filming-permission tick made before the camera opened.
    var consent: FilmingConsent? = nil
    /// Started with Start: the address is known, so the steps after the scan use last time's choices.
    var quick: StartChoice? = nil
    /// The plan was finished and closed without opening the editor.
    var closed: (Project) -> Void = { _ in }
    /// The plan has just been made: anything that follows the scan (an inspection report) can start now.
    var prepared: (Project) -> Void = { _ in }
    /// Practice: the checked plan goes here instead of becoming a home. Nothing is saved.
    var practiceDone: (([Floor]) -> Void)? = nil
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
    /// The walk's video is being closed after the scan was approved.
    @State private var closingVideo = false
    /// The agent wants an inspection report from this walk too.
    @AppStorage("scanInspectionKind") private var inspectKindRaw = ""
    private var alsoInspect: Bool { practiceDone == nil && !inspectKindRaw.isEmpty }
    @State private var marks = 0
    @State private var roomCue: InspectionCue?
    @State private var cueUntil = Date.distantPast
    @State private var nextCueAt = Date.distantPast
    @State private var cueCounts: [String: Int] = [:]
    /// "Film the sticker on the oven, and any service tag", once per kind of appliance.
    @State private var applianceCue: ApplianceKind?
    @State private var appliancePicker = ApplianceCuePicker()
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
    /// "Walk back to where you started on this floor", asked once when Finish is tapped far from it.
    @State private var walkBack: WalkBack?
    private enum WalkBack { case floor, scan }
    // Press and hold to label.
    @State private var markText = ""
    @FocusState private var markFocused: Bool
    @StateObject private var dictation = SpokenNoteTaker()
    @AppStorage("scanHoldHintSeen") private var holdHintSeen = false
    /// "Tap anything to say what it is": shown (and said) once at the start of each scan.
    @State private var tapHintShown = false
    @State private var tapHintOn = false
    // Damage marked during an inspection scan.
    @State private var noting = false
    @State private var noteText = ""
    @State private var markedItem = ""
    @State private var flash = false
    @State private var renamingLevel: Int?
    @State private var levelText = ""
    @State private var namingOutdoor = false
    /// Outside on this visit: something has been named, so the "tap +" pill can go.
    @State private var outsideNamed = false
    /// "Named." shown for a few seconds after something outside is named.
    @State private var namedFlashUntil = Date.distantPast
    /// The outside line has been said out loud on this visit.
    @State private var outsideSpoken = false
    /// What the pill and the voice say outside: the app names things itself, or (no AI now) tap +.
    private var outsideLine: String { OutdoorSpotting.coachLine(aiWorking: session.outdoorAIWorking) }
    static let namedLine = "Named. Tap + for anything else outside."
    /// What the pill says for a few seconds after something outside is named ("Pool found" when the app named it).
    @State private var namedText = Self.namedLine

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
                case .scanning, .paused:
                    scanningChrome
                        .overlay {
                            // A question (glass, joinery, anything the scanner isn't sure of) or what the user
                            // tapped: a card in the middle. The scan carries on behind it.
                            if let ask = session.tapAsk {
                                TapNameCard(ask: ask, session: session)
                            } else if let outdoor = session.outdoorQuestion {
                                OutdoorQuestionCard(question: outdoor, session: session)
                            } else if let question = session.liveQuestion {
                                GlassQuestionCard(question: question, session: session)
                            }
                        }
                case .processing: processing
                case .review:
                    // The 3D scan is always shown to be checked before anything is made from it.
                    ScanReview(session: session, approved: approved, approve: approve, keepScanning: {
                        // Once approved the camera has gone and its rooms with it: never back to scanning from here.
                        if !approved { session.resume() }
                    })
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
                if practiceDone != nil {
                    // Practice keeps nothing.
                    session.video.finish { _ in ScanViewController.forgetPracticeScan() }
                    ScanViewController.forgetPracticeScan()
                    done(nil)
                    return
                }
                // The video is closed properly, not deleted, so a scan brought back keeps its walkthrough.
                session.video.finish { _ in }
                // Hidden, not deleted: it can be brought back from Homes for 7 days, until a new scan starts.
                ScanViewController.discardSoftly()
                done(nil)
            }
            Button("Keep scanning", role: .cancel) {}
        } message: {
            Text("You can bring it back from Homes until you start your next scan.")
        }
        .sheet(item: $siteChoice, onDismiss: { if step == .site { step = .options } }) { choice in
            // Lined up on its own page; closing it carries on to the next step.
            if let editor { SitePlanScreen(model: editor, initial: choice.source) }
        }
        .onAppear {
            // No live AI while scanning (heat): the inspection's checks run after Finish. The walk is
            // still filmed at 24 fps for the report.
            if alsoInspect { session.video.setInspection(true) }
            if let quick {
                let lines = quick.lines
                line1 = lines.0
                line2 = lines.1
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
        VStack(spacing: 0) {
            HStack {
                FloatingIconButton(system: "xmark", label: "Stop scan") { confirmCancel = true }
                Spacer()
                HStack(spacing: 8) {
                    Circle().fill(.white).frame(width: 8, height: 8)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(elapsed(ctx.date)).monospacedDigit()
                    }
                    if session.wallCount > 0 { Text("· \(session.wallCount) walls") }
                }
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(.black.opacity(0.55), in: Capsule())
                Spacer()
                CoachVoiceButton()
                if case .scanning = session.phase {
                    Button("Pause") { session.pause() }
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 44)
                        .background(.black.opacity(0.55), in: Capsule())
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)

            if case .scanning = session.phase {
                Group {
                    if session.roomDone {
                        // The walls just closed round the user (they turn solid green over the camera): said once a room.
                        Label("Room done", systemImage: "checkmark.circle.fill")
                            .font(.system(.subheadline, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 36)
                            .background(Color(red: 0, green: 0.902, blue: 0.463), in: Capsule())
                            .accessibilityLabel("Room done")
                    } else {
                        HStack(spacing: 2) {
                            Text("Walk every room")
                                .font(.system(.subheadline, weight: .semibold))
                            HelpDot(text: "Walk every room on every floor. Walls turn solid green when a room is done. Step onto balconies and into the yard as you go.", onDark: true)
                        }
                        .foregroundStyle(.white)
                        .padding(.leading, 14).padding(.trailing, 4)
                        .background(.black.opacity(0.55), in: Capsule())
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: session.roomDone)
                .padding(.top, 10)
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            levelPill
                            if session.floorQuestion != nil, session.floorQuestionFolded {
                                // The question, folded away after a while unanswered: one tap to say yes.
                                Button { session.answerFloor(true) } label: {
                                    darkTag(session.floorQuestionIsNew ? "New floor? Yes" : "Back on that floor? Yes", light: true)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        if listOpen { checklist }
                        if session.outside, session.outdoorMode == nil {
                            darkTag("Outside · recording the yard", light: true)
                            Button { session.sayInside() } label: { darkTag("I'm inside", light: false) }
                                .buttonStyle(.plain)
                        }
                        if let note = session.levelNote { darkTag(note, light: false) }
                        if let banner = session.floorBanner { FloorBannerTag(banner: banner) { session.undoFloorBanner() } }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
            }

            Spacer(minLength: 0)

            if case .paused(let message) = session.phase {
                VStack(spacing: 12) {
                    Text(message).font(.headline).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 2) {
                        Text(pausedShortLine).font(.footnote.weight(.semibold))
                        HelpDot(text: pausedHelp)
                    }
                    Button(CaptureGuard.carryOn) { session.resume() }.buttonStyle(PrimaryButton())
                        .disabled(!resumeAllowed)
                    Button(CaptureGuard.finishWithWhatsThere) { session.complete() }.buttonStyle(SecondaryButton())
                }
                .padding(20)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .padding(20)
            } else {
                scanningBottom
            }
        }
        .background {
            // A paused scan dims, so it is plain the camera has stopped.
            if case .paused = session.phase {
                Color.black.opacity(0.55).ignoresSafeArea()
            } else if session.trackingLost {
                // Lost its place: the picture dims a little so it is plain nothing is being added. Never dark:
                // the live picture is what helps the user point back where they were.
                Color.black.opacity(0.25).ignoresSafeArea()
            }
        }
        .overlay { damageGlow }
        .overlay {
            // The blink of a photo being taken.
            if flash { Color.white.opacity(0.85).ignoresSafeArea().allowsHitTesting(false).transition(.opacity) }
        }
        .onReceive(cueClock) { now in
            tickRoomCue(now)
        }
        .coachVoice(voiceLine, talking: userTalking)
        .onChange(of: session.outside) { _, out in
            // A new visit outside: the pill stays until something is named; the line is said once.
            outsideNamed = false
            namedFlashUntil = .distantPast
            if out, !outsideSpoken {
                outsideSpoken = true
                // Said once a visit: the app names things itself, or (no AI now) tap +.
                CoachSpeaker.shared.offerSpoken(outsideLine)
            } else if !out {
                outsideSpoken = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: OutdoorRecorder.namedNote)) { note in
            guard session.outside else { return }
            namedText = (note.userInfo?["line"] as? String) ?? Self.namedLine
            outsideNamed = true
            namedFlashUntil = Date().addingTimeInterval(4)
        }
        .onChange(of: session.wallCount) { _, count in
            // The scan is under way: "Tap anything to say what it is", once a scan, for a few seconds.
            if count >= 1, !tapHintShown {
                tapHintShown = true
                tapHintOn = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) { tapHintOn = false }
            }
            if count >= 4 {
                if session.level == 0 { groundDone = true } else { upperDone = true }
            }
        }
        .onChange(of: session.labelling) { _, id in
            // A mark was just dropped: its name is asked for straight away.
            if id != nil {
                markText = ""
                markFocused = true
                holdHintSeen = true
            }
        }
        .onChange(of: dictation.heard) { _, said in
            if session.labelling != nil, !said.isEmpty { markText = said.prefix(1).uppercased() + said.dropFirst() }
        }
    }

    /// Everything along the bottom of the scan screen: one card at a time, the map, a cue, Finish.
    private var scanningBottom: some View {
        VStack(spacing: 12) {
            if session.betweenFloors {
                betweenFloorsCard
            } else if session.trackingLost {
                // Finding its place after a pause: "Point at where you stopped", over the old map.
                if session.findingPlace { findingPlaceCard } else { lostCard }
            } else if let question = session.floorQuestion, !session.floorQuestionFolded {
                floorQuestionCard(question)
            } else if session.floorDone {
                FloorDoneCard(upper: session.level > 0 || noStairs, finish: {
                    session.floorDone = false
                    if missing.isEmpty { session.complete() } else { finishCheck = true }
                }, dismiss: { session.floorDone = false })
            } else if let thing = session.correcting {
                LiveFixCard(thing: thing, session: session)
            } else if let id = session.labelling {
                labelBar(id)
            } else if noting {
                damageNoteCard
            } else if alsoInspect, let prompt = session.damagePrompt {
                damageCard(prompt)
            }
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    if let tick = session.savedTick {
                        RoomSavedTick(text: tick)
                    } else if session.savedRooms > 0 {
                        // Always there: walking outside and back in never looks like the rooms were lost.
                        RoomSavedTick(text: "Saved ✓ \(session.savedRooms) room\(session.savedRooms == 1 ? "" : "s")", green: true)
                    }
                    ScanMiniMap(map: session.map)
                }
                .animation(.easeInOut(duration: 0.2), value: session.savedTick)
                Spacer()
                if !resting, session.labelling == nil, session.outdoorMode == nil, session.tapAsk == nil, !noting {
                    // The +: names what is in the middle of the camera. Outside it is how the pool, shed or
                    // clothesline gets on the site plan.
                    Button { session.nameMiddle() } label: {
                        Image(systemName: "plus")
                            .font(.system(.title2, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 52, height: 52)
                            .background(.white, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Name what is in the middle of the screen")
                }
                if alsoInspect, !resting, session.damagePrompt == nil, !noting, session.labelling == nil, session.outdoorMode == nil {
                    // One tap: a photo of what the camera is on, for the report.
                    Button("Mark") { markDamage("") }
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 18)
                        .frame(height: 44)
                        .background(.white, in: Capsule())
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            if resting {
                // One card at a time: the lost-place or next-floor card above says what to do.
                EmptyView()
            } else if session.findingPlace {
                findingPlaceCard
            } else if session.outside, session.outdoorMode == nil, !outsideNamed {
                // Outside: what needs a tap is never missable. Stays until something is named.
                coachPill(outsideLine)
            } else if session.outside, session.outdoorMode == nil, outsideNamed, Date() < namedFlashUntil {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    if ctx.date < namedFlashUntil { coachPill(namedText) }
                }
            } else if let done = session.tapConfirm {
                coachPill(done)
            } else if tapHintOn {
                // Once, at the start of each scan.
                coachPill(CoachCopy.tapToName)
            } else if !session.coach.isEmpty {
                coachPill(session.coach)
            } else if alsoInspect, let kind = applianceCue {
                coachPill(ApplianceCuePicker.text(kind))
            } else if alsoInspect, let cue = roomCue {
                // Quiet moments are used for the inspection's own reminders, and only ones that
                // fit the room the scanner can tell the user is in.
                coachPill(cue.text)
            } else if !holdHintSeen, session.wallCount >= 2 {
                coachPill("Tap anything to say what it is. Hold to add a name.")
            }
            if let warning = session.warning, warning != session.coach, session.heat == .fine, !resting { coachPill(warning) }
            if session.walkBackFirst, !resting {
                // Said once per floor, never a stop: the floor carries on either way.
                coachPill("Walk back to the pin first, then go upstairs.").allowsHitTesting(false)
            }
            if session.floorTip, !resting, session.outdoorMode == nil {
                // A tip, never a stop: it fades on its own.
                coachPill("Finish where you started on this floor.").allowsHitTesting(false)
            }
            if session.outdoorMode != nil {
                outdoorControls
            } else if let walkBack {
                walkBackCard(walkBack)
            } else if finishCheck {
                finishCard
            } else if session.labelling == nil {
                // Never blocked: the app finishes the plan and lists what it had to estimate.
                HStack(spacing: 10) {
                    scanMoreMenu
                    Button("Finish scan") {
                        if session.awayFromFloorStart { walkBack = .scan }
                        else if missing.isEmpty { session.complete() } else { finishCheck = true }
                    }
                    .buttonStyle(SecondaryButton())
                }
                .padding(.horizontal, 20)
            }
        }
        .padding(.bottom, 12)
    }

    /// One short line on the paused card; the rest is behind "?".
    private var pausedShortLine: String {
        guard session.heatPaused else { return "Saved" }
        return ThermalPolicy.canResume(session.heatLevel) ? "Cooled down" : "Still too hot"
    }

    private var pausedHelp: String {
        var lines: [String] = []
        if session.heatPaused {
            lines.append("To cool it down: " + ThermalPolicy.coolingTips.joined(separator: " "))
            lines.append(ThermalPolicy.savedAndResumeLine)
            lines.append(ThermalPolicy.canResume(session.heatLevel)
                         ? "It has cooled down. Carry on where you stopped."
                         : "Still very hot. Resume comes back as soon as it cools.")
        }
        lines.append("When you resume, point at where you stopped.")
        return lines.joined(separator: "\n\n")
    }

    /// The line the coach says out loud: the most important line on the screen, in the same order.
    private var voiceLine: String? {
        if case .paused = session.phase { return session.heatPaused ? ThermalPolicy.criticalLine : nil }
        if session.trackingLost { return CoachCopy.lost }
        if let banner = session.floorBanner { return banner.text }
        if session.floorDone { return CoachVoiceLines.floorDone(goUp: !(session.level > 0 || noStairs)) }
        if session.liveQuestion != nil { return CoachCopy.liveQuestion }
        if tapHintOn { return CoachCopy.tapToName }
        if alsoInspect, session.damagePrompt != nil { return CaptureCoach.areaTip }
        if !session.coach.isEmpty { return session.coach }
        if alsoInspect, let cue = roomCue { return cue.text }
        if session.walkBackFirst { return "Walk back to the pin first, then go upstairs." }
        if session.floorTip { return "Finish where you started on this floor." }
        return session.warning
    }

    /// Saying a note or naming something: the coach keeps quiet.
    private var userTalking: Bool { dictation.listening || session.labelling != nil || noting }

    /// The camera has lost its place, or the scanner is resting between floors.
    private var resting: Bool { session.trackingLost || session.betweenFloors }

    /// Shown while the camera doesn't know where it is. Nothing is added to the scan meanwhile.
    private var lostCard: some View {
        VStack(spacing: 10) {
            HStack(spacing: 2) {
                // Drawing has stopped: it carries on once the camera sees where it stopped.
                Text(ScanViewController.holdStillLine).font(.headline)
                HelpDot(text: lostHelp)
            }
            Text(CoachCopy.relocalize)
                .font(.subheadline).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if session.canContinueFromHere {
                Button("Continue from here") { session.continueFromHere() }.buttonStyle(PrimaryButton())
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 20)
    }

    private var lostHelp: String {
        var lines = ["Hold still, then point the phone back at where you just were."]
        if !session.lostReason.isEmpty { lines.append(session.lostReason) }
        if session.canContinueFromHere {
            lines.append("Continue from here: everything so far is kept. What you scan next is lined up with it automatically, and each floor stays separate.")
        }
        return lines.joined(separator: "\n\n")
    }

    /// "Looks like you're upstairs. Start First floor?" Nothing changes until Yes.
    private func floorQuestionCard(_ question: String) -> some View {
        VStack(spacing: 10) {
            Text(question).font(.headline).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            // Split levels and sunken rooms are the same floor; a loft or a basement is a floor of its own.
            let answers = FloorQuestion.choices(suggestedUp: session.floorQuestionUp)
            VStack(spacing: 8) {
                ForEach(answers, id: \.self) { answer in
                    if answer == answers.first {
                        Button(answer.rawValue) { session.pickFloor(answer) }.buttonStyle(PrimaryButton())
                    } else {
                        Button(answer.rawValue) { session.pickFloor(answer) }.buttonStyle(SecondaryButton())
                    }
                }
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 20)
    }

    /// After "Finish this floor": the scanner rests while the phone is carried to the next one.
    private var betweenFloorsCard: some View {
        VStack(spacing: 10) {
            HStack(spacing: 2) {
                Text("Floor saved").font(.headline)
                HelpDot(text: "Go to the next floor, then tap Start next floor. Floors are kept separate and lined up for you.")
            }
            Button("Start next floor") { session.startNextFloor() }.buttonStyle(PrimaryButton())
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 20)
    }

    private func darkTag(_ text: String, light: Bool) -> some View {
        Text(text)
            .font(.system(.caption, weight: .semibold))
            .foregroundStyle(light ? Color.black : Color.white)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(light ? Color.white : Color.black.opacity(0.6), in: Capsule())
    }

    // MARK: Press and hold to label

    /// Asks what the thing just held on is. The scan carries on behind it.
    private func labelBar(_ id: UUID) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("What is this?", text: $markText)
                    .focused($markFocused)
                    .submitLabel(.done)
                    .onSubmit { finishLabel(id) }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Button {
                    dictation.toggle()
                } label: {
                    Image(systemName: dictation.listening ? "mic.fill" : "mic")
                        .font(.system(.callout, weight: .semibold))
                        .foregroundStyle(dictation.listening ? Color.white : Color.black)
                        .frame(width: 40, height: 40)
                        .background(dictation.listening ? Color.black : Color(white: 0.95), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(dictation.listening ? "Stop listening" : "Say it")
                Button("Done") { finishLabel(id) }
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .background(.black, in: Capsule())
                    .buttonStyle(.plain)
            }
            HStack(spacing: 6) {
                ForEach(ScanMarkFiles.suggestions, id: \.self) { word in
                    Button(word) {
                        markText = word
                        finishLabel(id)
                    }
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .overlay(Capsule().stroke(Color.black.opacity(0.25)))
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                Button("Remove") {
                    dictation.stop()
                    markFocused = false
                    session.removeMark(id)
                }
                .font(.system(.footnote))
                .foregroundStyle(Color(white: 0.4))
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 20)
    }

    private func finishLabel(_ id: UUID) {
        dictation.stop()
        markFocused = false
        // With no name it is taken off again.
        session.labelMark(id, markText)
        markText = ""
    }

    // MARK: Damage (inspections)

    /// A soft glow over the part of the picture the live check thinks is damaged.
    @ViewBuilder private var damageGlow: some View {
        if alsoInspect, !noting, let box = session.damagePrompt?.box {
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.9), lineWidth: 2)
                    .shadow(color: .white.opacity(0.8), radius: 14)
                    .shadow(color: .white.opacity(0.5), radius: 6)
                    .frame(width: max(60, box.width * geo.size.width), height: max(60, box.height * geo.size.height))
                    .position(x: box.midX * geo.size.width, y: box.midY * geo.size.height)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    private func damageCard(_ prompt: ScanSession.DamagePrompt) -> some View {
        let thing = prompt.what.trimmingCharacters(in: .whitespaces).lowercased()
        return VStack(alignment: .leading, spacing: 10) {
            Text(thing.isEmpty ? "This looks damaged" : "This \(thing) looks damaged").font(.system(.subheadline, weight: .semibold))
            Text(prompt.box == nil ? "Move closer, then tap Mark to record it."
                                   : "Move closer so it fills the glowing box, then tap Mark to record it.")
                .font(.system(.footnote)).foregroundStyle(Color(white: 0.42))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Dismiss") { session.resolveDamage() }
                    .font(.system(.subheadline, weight: .semibold)).foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .overlay(Capsule().stroke(Color.black))
                    .buttonStyle(.plain)
                Button("Mark") { markDamage(thing) }
                    .font(.system(.subheadline, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(.black, in: Capsule())
                    .buttonStyle(.plain)
            }
        }
        .foregroundStyle(.black)
        .padding(14)
        .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 20)
    }

    /// Takes the photo (a marked moment of the scan's video) and offers a note. The scan carries on.
    private func markDamage(_ item: String) {
        session.video.markDamage(item: item)
        marks += 1
        markedItem = item
        noteText = ""
        session.resolveDamage()
        noting = true
        withAnimation(.easeOut(duration: 0.1)) { flash = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            withAnimation(.easeOut(duration: 0.3)) { flash = false }
        }
    }

    private var damageNoteCard: some View {
        let room = RoomCues.kind(fromSeen: session.nearby)?.title
        let parts = [room, markedItem.isEmpty ? nil : markedItem, "marked damaged"].compactMap { $0 }
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Photo saved").font(.system(.subheadline, weight: .semibold))
                Text(parts.joined(separator: " · ") + ". Keep scanning.")
                    .font(.system(.caption)).foregroundStyle(Color(white: 0.42))
            }
            HStack(spacing: 8) {
                TextField("Add a note (optional)", text: $noteText)
                    .submitLabel(.done)
                    .onSubmit { finishNote() }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Button("Done") { finishNote() }
                    .font(.system(.subheadline, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                    .background(.black, in: Capsule())
                    .buttonStyle(.plain)
            }
            Text("You can also add or change notes later in the report.")
                .font(.system(.caption)).foregroundStyle(Color(white: 0.6))
        }
        .foregroundStyle(.black)
        .padding(14)
        .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 20)
    }

    private func finishNote() {
        let text = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { session.video.noteLastDamage(text) }
        noteText = ""
        noting = false
    }

    // MARK: Room reminders

    /// A reminder that fits the room is shown for four seconds, at most twice per kind of room, with
    /// a gap between reminders. With no room known nothing room-specific is shown.
    private func tickRoomCue(_ now: Date) {
        guard alsoInspect, step == .capture, session.phase == .scanning else {
            if roomCue != nil { roomCue = nil }
            if applianceCue != nil { applianceCue = nil }
            return
        }
        // An appliance seen for the first time: its plate and service tag are asked for once.
        if roomCue == nil {
            let area: String? = session.outside ? (outsideNamed ? "outside" : nil) : ApplianceCuePicker.area(for: RoomCues.kind(fromSeen: session.nearby))
            // Outside, what the app saw (a hot water system, an air conditioner) counts too.
            let seen = session.outside ? session.nearby.union(OutdoorSpotting.applianceWords(Array(session.outdoorSeen))) : session.nearby
            let shown = appliancePicker.update(seen: seen, area: area, time: now.timeIntervalSinceReferenceDate)
            if shown != applianceCue {
                if let kind = shown {
                    CoachSpeaker.shared.offerSpoken(ApplianceCuePicker.text(kind))
                } else {
                    nextCueAt = now.addingTimeInterval(10)
                }
                applianceCue = shown
            }
            if applianceCue != nil { return }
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

    // MARK: Floor pill and whole-house checklist

    /// The floor the phone is on, worked out from its height. Opens the checklist.
    private var levelPill: some View {
        Text(session.outside && session.outdoorMode == nil ? "Outside" : session.levelName)
            .font(.system(.footnote, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(.black.opacity(0.55), in: Capsule())
            .accessibilityLabel("Floor: \(session.levelName)")
    }

    /// Everything that isn't the next step while scanning: floors and outdoor areas, one tap away.
    private var scanMoreMenu: some View {
        Menu {
            Section("Floors") {
                Button(listOpen ? "Hide floor checklist" : "Floor checklist", systemImage: "checklist") {
                    withAnimation(.easeInOut(duration: 0.15)) { listOpen.toggle() }
                }
                Button("Next floor", systemImage: "arrow.up") { listOpen = false; session.stepFloor(up: true) }
                    .disabled(resting)
                Button("Previous floor", systemImage: "arrow.down") { listOpen = false; session.stepFloor(up: false) }
                    .disabled(resting)
                // The dependable way up a staircase the camera can't follow.
                Button("Finish this floor", systemImage: "checkmark.circle") {
                    listOpen = false
                    if session.awayFromFloorStart { walkBack = .floor } else { session.finishFloor() }
                }
                .disabled(resting)
                if session.betweenFloors {
                    Button("Start next floor", systemImage: "arrow.up.square") { session.startNextFloor() }
                }
            }
            Section("Outside") {
                // Rarely needed: outside is recorded by itself and the app finds most glass doors.
                Menu("Outline a balcony or deck…") {
                    Button("Walk the edge") { listOpen = false; session.startOutdoor(.walk) }
                    Button("Tap the corners") { listOpen = false; session.startOutdoor(.corners) }
                }
                Button("Mark glass…") { listOpen = false; session.startOutdoor(.glass) }
            }
        } label: {
            Text("More")
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 20)
                .frame(minHeight: 54)
                .background(.black.opacity(0.6), in: Capsule())
        }
        .accessibilityLabel("More: floors and outdoor areas")
    }

    /// What a whole-house scan should cover. Ticks come from the scan; a row can also be marked "none here".
    private var checklist: some View {
        VStack(alignment: .leading, spacing: 7) {
            listRow("Ground floor", groundDone ? .done : .todo, toggle: nil)
            listRow("Stairs", session.stairsMarked ? .done : (noStairs ? .none : .todo)) { noStairs.toggle() }
            listRow("Upstairs", (session.levelCount > 1 && upperDone) ? .done : (noStairs ? .none : .todo), toggle: nil)
            listRow("Outdoor areas", (session.outdoorCount > 0 || session.outside) ? .done : (noOutdoor ? .none : .todo)) { noOutdoor.toggle() }
            listRow("Back where this floor started", session.backAtFloorStart ? .done : .todo, toggle: nil)
            Text("When you reach another floor the app asks; tap Yes. Tap a row to mark it as not here. Floors and outdoor areas are under More.")
                .font(.system(.caption)).opacity(0.7).fixedSize(horizontal: false, vertical: true)
            if session.knownLevels.count > 1 {
                Divider().overlay(Color.white.opacity(0.25))
                ForEach(session.knownLevels) { level in
                    if renamingLevel == level.id {
                        HStack(spacing: 6) {
                            TextField("Floor name", text: $levelText)
                                .font(.system(.footnote))
                                .padding(.horizontal, 8).frame(height: 30)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .foregroundStyle(.black)
                            Button("Save") {
                                session.renameLevel(level.id, to: levelText.trimmingCharacters(in: .whitespaces))
                                renamingLevel = nil
                            }
                            .font(.system(.caption, weight: .semibold)).buttonStyle(.plain)
                        }
                    } else {
                        Menu {
                            Button("Show on the map") { session.showLevel(level.id) }
                            Button("Rename") {
                                levelText = level.name
                                renamingLevel = level.id
                            }
                            ForEach(session.knownLevels.filter { $0.id != level.id }) { other in
                                Button("Part of \(other.name)") { session.mergeLevel(level.id, into: other.id) }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: session.mapLevel == level.id ? "map.fill" : "square.stack.3d.up")
                                Text(level.name)
                                Image(systemName: "ellipsis").font(.system(.caption))
                            }
                            .font(.system(.footnote))
                        }
                    }
                }
            }
            Button("Close") { withAnimation(.easeInOut(duration: 0.15)) { listOpen = false } }
                .font(.system(.footnote, weight: .semibold)).buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .frame(maxWidth: 270, alignment: .leading)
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
            .font(.system(.footnote))
            .opacity(tick == .none ? 0.6 : 1)
        }
        .buttonStyle(.plain)
        .disabled(toggle == nil)
    }

    /// What a whole-house scan still lacks, in plain words. Finishing is never blocked.
    private var missing: [String] {
        var out: [String] = []
        if let line = CoverageGaps.finishLine(count: session.missingWalls, near: session.gapPlace) { out.append(line + " (red dashes on the map)") }
        if !session.stairsMarked && !noStairs { out.append("No stairs or upper floor captured. If there are none, carry on.") }
        if session.outdoorCount == 0 && !session.outside && !noOutdoor { out.append("No outdoor areas captured (balcony, deck, yard)") }
        return out
    }

    /// Asked once: this floor closes on its own start, never on another floor's. Finishing upstairs is fine.
    private func walkBackCard(_ kind: WalkBack) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Walk back to where you started on this floor").font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Text("Ending near this floor's start keeps its walls lined up. Then tap Finish again.")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Keep scanning") { walkBack = nil }.buttonStyle(SecondaryButton())
                Button("Finish anyway") {
                    walkBack = nil
                    switch kind {
                    case .floor: session.finishFloor()
                    case .scan: if missing.isEmpty { session.complete() } else { finishCheck = true }
                    }
                }
                .buttonStyle(PrimaryButton())
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 20)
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

    private func scanChip(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.system(.subheadline, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(.black.opacity(0.6), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// A scan paused for heat can resume as soon as the phone is below critical; any other pause at once.
    private var resumeAllowed: Bool {
        !session.heatPaused || ThermalPolicy.canResume(session.heatLevel)
    }

    private var findingPlaceCard: some View {
        VStack(spacing: 10) {
            if let view = session.lastView {
                Image(uiImage: view).resizable().scaledToFit().frame(maxHeight: 180)
                    .opacity(0.55).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel("What the camera saw before the pause")
            }
            HStack(spacing: 2) {
                Text(CoachCopy.relocalize).font(.headline)
                HelpDot(text: "The app is finding its place so new rooms join the old ones. Every room so far is kept."
                        + (session.placeLost ? "\n\nOr wait: after 20 seconds it carries on by itself. What you scan next is fitted to the rest when the plan is built." : ""))
            }
            if session.placeLost {
                Button("Continue from here") { session.startNewPart() }.buttonStyle(SecondaryButton())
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
            .font(.system(.callout, weight: .semibold))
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
        if let practiceDone {
            // Practice: on to the pretend Ready screen; the scan's files are deleted there.
            session.video.finish { _ in ScanViewController.forgetPracticeScan() }
            session.cancel()
            approved = true
            practiceDone(session.preview)
            return
        }
        if !approved {
            guard !closingVideo else { return }
            closingVideo = true
            // The camera isn't needed any more.
            session.cancel()
            approved = true
            // Close the video of the walk first, so the home takes the whole video and the camera's path
            // (Watch in the editor, stairs from the video) and it can become an inspection.
            session.video.finish { _ in
                closingVideo = false
                afterApprove()
            }
            return
        }
        afterApprove()
    }

    private func afterApprove() {
        step = .address
        if quick != nil, editor == nil { quickFinish() }
    }

    /// Start knew the address: the plan is made at once with last time's site plan and choices,
    /// and the plan style of the last plan of this address. The site step is shown only when its
    /// plan needs lining up, or the choices have never been made.
    private func quickFinish() {
        saveAddress()
        guard let editor, !saveFailed else { return }
        matchEarlierPlan(editor)
        let wanted = store.rememberedSiteSource
        sitePick = siteSources.contains(where: { $0.source == wanted }) ? wanted : SiteSource.none
        sitePickSet = true
        guard store.hasRememberedChoices, sitePick == SiteSource.none || sitePick == SiteSource.walk else { return }
        continueFromSite()
        finishChoices(editor)
    }

    /// A repeat visit: the plan is drawn in the style and brand of the last plan of this address.
    private func matchEarlierPlan(_ editor: EditorModel) {
        let key = ConditionReport.addressKey(PropertyStore.address(of: editor.project))
        guard !key.isEmpty else { return }
        let earlier = store.projects.filter { p in
            p.id != editor.project.id && !p.isSample && ConditionReport.addressKey(PropertyStore.address(of: p)) == key
        }
        guard let prior = earlier.max(by: { $0.updatedAt < $1.updatedAt }) else { return }
        editor.editProject { p in
            p.template = prior.template
            p.brandID = prior.brandID
            p.styleOverrides = prior.styleOverrides
        }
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
                    Text("The plan couldn't be made yet. The scan is kept on this iPhone. If it's nearly full, free up some space, then tap Continue again.").foregroundStyle(.red).font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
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
        // The camera's map of the place stays with the home, so it can be carried on another day.
        ScanViewController.keepHomeMap(for: project.id, transform: session.planTransform)
        ProjectStore.adoptScanVideo(for: project.id)
        // What was recorded outside becomes the yard on the site plan, in the background.
        ProjectStore.adoptOutdoor(for: project.id)
        YardBuilder.shared.run(project.id, store: store)
        var made = project
        // What was held on and named during the scan goes on the plan where it was.
        ProjectStore.adoptScanMarks(for: project.id)
        let asMade = made
        ScanMarkImporter.apply(scanJSON: json, to: &made)
        var kept: [String] = []
        // Apple walls draws the stairs RoomPlan saw, and only those.
        if made.builtWith != .appleWalls {
            _ = made.faithfulStep("the stairs from the video", anchors: ProjectStore.faithfulAnchors(made.id), log: &kept) {
                (p: inout Project) -> Int in ProjectStore.applyVideoStairs(&p).count
            }
        }
        session.reviewNotes += kept
        if !session.reviewNotes.isEmpty {
            var record = made.scanDiagnostic ?? ScanDiagnostic()
            record.notes = (record.notes ?? []) + session.reviewNotes
            made.scanDiagnostic = record
        }
        if made != asMade { store.save(made) }
        // With no address yet, the spot is kept so the address can be filled in once there is a connection.
        if made.addressLine1.isEmpty, made.site.latitude == nil, let lat = placeLatitude, let lon = placeLongitude {
            made.site.latitude = lat
            made.site.longitude = lon
            store.save(made)
        }
        editor = EditorModel(project: made, store: store)
        // Built-in features the scanner doesn't report are looked for in the video, in the background.
        FeatureSpotter.shared.run(made.id, store: store)
        // The AI looks over the plan and fixes what it is sure about, as soon as there is signal.
        PlanAICheck.shared.run(made.id, store: store)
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
    // The model comes first: the questions wait under one small chip.
    @State private var view = Mode.model
    @State private var fixing: Fix?
    /// Questions passed over with Skip.
    @State private var skipped: Set<String> = []
    /// Drawing problems the user has answered ("Keep it", "Leave it"): not asked again here.
    @State private var accepted: Set<String> = []
    /// Next was tapped with a question still open: it is brought forward with "Answer this first".
    @State private var nudge = false
    /// "Yes" to a balcony: how to add it, in one line, without leaving this screen.
    @State private var outdoorHint = false
    /// A scan with hardly any walls can't become a plan: the user is told and kept on the scan.
    private var tooLittle: Bool {
        !approved && !CaptureGuard.enoughToPlan(walls: session.preview.reduce(0) { $0 + $1.walls.count })
    }

    enum Mode: String, CaseIterable, Identifiable {
        case scan = "Scan", model = "Model", plan = "Plan"
        var id: String { rawValue }
    }

    struct Fix: Identifiable {
        var id: UUID
        var floor: Int
        var name: String
    }

    /// Rooms the app had to estimate, but only ones drawn on the plan: never a room that can't be seen.
    private var approximate: [(id: UUID, floor: Int, name: String)] {
        session.preview.enumerated().flatMap { i, f in
            f.approximateRooms
                .filter { !$0.isHiddenOnPlan && !$0.isVoid && !$0.isOutdoorArea && f.polygon(of: $0).count >= 3 }
                .map { (id: $0.id, floor: i, name: ApproximateText.name($0)) }
        }
    }

    /// The part of the plan the question on show is about: the plan opens on it, outlined in red.
    private var focus: CheckSpot? { CheckCard.next(questions, skipped: skipped)?.spot }

    private var roomCount: Int { session.preview.reduce(0) { $0 + $1.rooms.count } }
    private var outsideDoors: Int { session.preview.reduce(0) { $0 + $1.doorsToNowhere().count } }
    private var meshChecks: [PlanChecksBox.Row] { PlanChecksBox.rows(in: session.preview) }
    @State private var saidNoOutdoor = false
    /// What the automatic tidy did to this scan's plan, and the plan before it, for Undo.
    @State private var tidiedNotes: [String] = []
    @State private var beforeTidy: [Floor]?
    /// The plan as last tidied, so a plan that grew (Keep scanning) is tidied again.
    @State private var lastTidied: [Floor]?
    /// When the review opened, for the scan's notes: how long it took and how often Skip was used.
    @State private var openedAt = Date()
    /// Questions answered here, so no more than `mostQuestions` are ever put to the user.
    @State private var answered = 0
    /// At most this many questions are asked; the app settles the rest itself.
    static let mostQuestions = SettledQuestions.most
    /// Questions left unanswered from the scan are asked once more, on top of those (three at most).
    @State private var liveAllowance = 0

    /// Drawing problems that stop "Looks right": walls crossing, a part turned, rooms on top of each
    /// other, furniture far outside the walls.
    private var blockers: [PlanIssue] {
        session.preview.flatMap { PlanQuality.check($0) }.filter { $0.isBlocker && !accepted.contains($0.id) }
    }

    /// The plan was already finished by the same guarded steps as every home (PlanPipeline): nothing more is
    /// run here, so the review shows exactly what the scan gave. What those steps did is kept for the notes.
    private func tidyPreview() {
        guard session.preview != lastTidied else { return }
        tidiedNotes = session.pipelineNotes
        lastTidied = session.preview
    }

    var body: some View {
        // The plan or model is the main thing: the header and the question card take only what they need.
        VStack(spacing: 0) {
            reviewHeader
                .fixedSize(horizontal: false, vertical: true)
            reviewViewer
            reviewActions
                .fixedSize(horizontal: false, vertical: true)
        }
        .background(Theme.paper.ignoresSafeArea())
        .onAppear {
            // Tidied before it is looked at: a part turned a few degrees, doubled walls, overshoots.
            tidyPreview()
            liveAllowance = min(3, session.liveLeftovers.count)
            if focus != nil { view = .plan }
        }
        .onChange(of: session.preview) { _, _ in tidyPreview() }
        // A question about a spot on the plan shows the plan, on that level, with the spot outlined.
        .onChange(of: CheckCard.next(questions, skipped: skipped)?.id) { _, _ in
            if focus != nil { view = .plan }
        }
        // Skipping a room's size question takes the app's estimate, so it isn't asked again later.
        .onChange(of: skipped) { _, now in
            for id in now where id.hasPrefix("approx-") { acceptEstimate(String(id.dropFirst("approx-".count))) }
        }
        .sheet(item: $fixing) { fix in
            FixRoomSheet(session: session, fix: fix)
                .presentationDetents([.medium])
        }
        .onChange(of: blockers.map(\.id)) { _, _ in nudge = false }
    }

    @ViewBuilder private var reviewHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text("Check your scan").font(Theme.title(22)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                // One ring for what is left; tapping it goes on to the next question.
                ProgressRing(label: "Plan", percent: poorLevels ? min(40, ProgressPercent.plan(rooms: roomCount, openQuestions: questions.count))
                                                                : ProgressPercent.plan(rooms: roomCount, openQuestions: questions.count)) {
                    if let first = questions.first { withAnimation(.easeInOut(duration: 0.15)) { _ = skipped.insert(first.id) } }
                }
            }
            Text(summary).font(.footnote).foregroundStyle(Theme.muted).lineLimit(2)
            // Flagged, never silently fixed: one calm line naming the problem, and a rescan of that room.
            if let flag = PlanFlag.issue(session.preview) {
                HStack(spacing: 8) {
                    Text(flag.text).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Rescan this room") {
                        session.coach = "Walk that room again, slowly, along every wall"
                        keepScanning()
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .underline()
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 10)

        Picker("View", selection: $view) {
            ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    private var reviewViewer: some View {
        Group {
            switch view {
            case .scan: ScanSceneView(content: .mesh(session.meshData))
            case .model:
                // Built from the plan's levels, so every floor is there, stacked with a gap.
                if session.preview.contains(where: { !$0.walls.isEmpty }) {
                    ReviewLevelsModel(floors: session.preview.filter { !$0.walls.isEmpty })
                } else {
                    ScanSceneView(content: .model(session.usdz))
                }
            case .plan: ReviewLevelsPlan(floors: $session.preview, focus: focus)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white)
    }

    private func levelName(_ id: UUID) -> String? {
        session.preview.count > 1 ? session.preview.first(where: { $0.id == id })?.name : nil
    }

    /// The questions, most important first: drawing problems, rooms the scanner couldn't finish, an
    /// outside door with nothing beyond it, then what the mesh showed that really needs a yes or no.
    private var questions: [CheckQuestion] {
        var out: [CheckQuestion] = []
        if !tooLittle {
            for issue in blockers {
                out.append(blockerQuestion(issue))
            }
        }
        // What the scanner asked about and was never answered. Anything answered or corrected while
        // scanning is already on the plan and isn't asked again.
        for ask in session.liveLeftovers.prefix(3) {
            out.append(leftoverQuestion(ask))
        }
        // Outdoor features the app saw and never named: one tap on the guess confirms each. Any not reached
        // here stay on the site plan marked to check (More › Questions in the editor).
        for q in session.outdoorLeftovers.prefix(3) {
            out.append(outdoorLeftoverQuestion(q))
        }
        for room in approximate {
            out.append(approximateQuestion(id: room.id, floor: room.floor, name: room.name))
        }
        if outsideDoors > 0, session.outdoorCount == 0, !saidNoOutdoor {
            out.append(outdoorQuestion)
        }
        for row in meshChecks where row.needsAnswer && !namedWhileScanning(row) {
            out.append(CheckQuestion.meshRow(row, keep: keepRow, remove: removeRow))
        }
        // Three at most in all (questions left from the scan included), answered or skipped; Next lets the
        // app answer the rest, and anything still open is under More › Questions in the editor.
        let room = max(0, Self.mostQuestions - answered - skipped.count)
        // A level that did not scan well is always asked about first, whatever else is open.
        return poorScanQuestions + out.filter { !skipped.contains($0.id) }.prefix(room).map(counted)
    }

    /// A level that failed the scan-quality check: never shown as ready. One card, "Rescan the first floor"
    /// and a small "Use it anyway".
    private var poorScanQuestions: [CheckQuestion] {
        guard !tooLittle else { return [] }
        var out: [CheckQuestion] = []
        for (i, f) in session.preview.enumerated() where !f.walls.isEmpty && f.needsRescan {
            out.append(poorScanQuestion(index: i, floor: f))
        }
        return out
    }

    private func poorScanQuestion(index i: Int, floor f: Floor) -> CheckQuestion {
        var answers: [CheckAnswer] = []
        if !approved {
            answers.append(CheckAnswer(title: RescanText.button(f), primary: true, action: {
                session.coach = "Rescan the \(f.name.lowercased()): walk each room again, slowly"
                keepScanning()
            }))
        }
        answers.append(CheckAnswer(title: RescanText.useAnyway, small: true, action: {
            guard session.preview.indices.contains(i) else { return }
            session.preview[i].scanAccepted = true
            lastTidied = session.preview
        }))
        let level = session.preview.count > 1 ? " · \(f.name)" : ""
        return CheckQuestion(id: "rescan-\(f.id)", text: RescanText.title + level, detail: RescanText.detail(f.scanScore), answers: answers)
    }

    /// Ready stays shut while a level must be rescanned (or used anyway).
    private var poorLevels: Bool { !poorScanQuestions.isEmpty }

    /// A question the scanner asked while scanning that was never answered, with its own answers.
    private func leftoverQuestion(_ ask: ScanSession.LiveAsk) -> CheckQuestion {
        let q = ask.question
        var answers = q.choices.enumerated().map { pair in
            CheckAnswer(title: pair.element, primary: pair.offset == 0, action: {
                session.answerLeftover(ask, pair.element)
                lastTidied = session.preview
            })
        }
        if q.isGlass {
            answers.append(CheckAnswer(title: LiveGlass.notSure, small: true, action: {
                session.answerLeftover(ask, LiveGlass.notSure)
            }))
        }
        var picture: CheckSpot?
        if ask.axes == session.mainAxes,
           let floor = session.preview.first(where: { $0.level == ask.level }) ?? session.preview.first {
            picture = CheckSpot(floor: floor, at: session.planTransform.apply(q.beyond ?? q.thing.spot))
        }
        // One short line and the choices: the picture shows which one.
        return CheckQuestion(id: q.id, text: q.text, detail: nil, answers: answers, spot: picture)
    }

    /// An outdoor feature the app saw and never named: the guess (one tap), two likely others, and "Not there".
    private func outdoorLeftoverQuestion(_ q: OutdoorQuestion) -> CheckQuestion {
        var answers = q.choices.prefix(3).enumerated().map { pair in
            CheckAnswer(title: pair.element, primary: pair.offset == 0, action: {
                session.answerOutdoorLeftover(q, pair.element)
            })
        }
        answers.append(CheckAnswer(title: OutdoorSpotting.notThere, small: true, action: {
            session.answerOutdoorLeftover(q, OutdoorSpotting.notThere)
        }))
        return CheckQuestion(id: "outdoor-\(q.id.uuidString)", text: q.text, detail: "Seen on your walk outside.", answers: answers)
    }

    /// A room the user named while scanning is settled: the mesh's question about it isn't asked.
    private func namedWhileScanning(_ row: PlanChecksBox.Row) -> Bool {
        guard session.preview.indices.contains(row.floor),
              let roomID = session.preview[row.floor].checks?.first(where: { $0.id == row.id })?.roomID else { return false }
        let floor = session.preview[row.floor]
        guard let room = floor.rooms.first(where: { $0.id == roomID }) else { return false }
        let poly = floor.polygon(of: room)
        guard poly.count >= 3 else { return false }
        return session.corrections.contains { c in
            guard c.axes == session.mainAxes else { return false }
            let spots = [c.target == .room ? c.spot : nil, c.beyond].compactMap { $0 }
            return spots.contains { Geometry.contains(poly, session.planTransform.apply($0)) }
        }
    }

    /// The same question, its answers counted as they are tapped.
    private func counted(_ question: CheckQuestion) -> CheckQuestion {
        var q = question
        q.answers = question.answers.map { answer in
            var a = answer
            let act = answer.action
            a.action = {
                answered += 1
                act()
            }
            return a
        }
        return q
    }

    /// The level and the spot a drawing problem is about, for its picture.
    private func spot(floor id: UUID, at point: Point2) -> CheckSpot? {
        session.preview.first { $0.id == id }.map { CheckSpot(floor: $0, at: point) }
    }

    private func approximateQuestion(id: UUID, floor: Int, name: String) -> CheckQuestion {
        var answers: [CheckAnswer] = []
        answers.append(CheckAnswer(title: "Yes, it's right", primary: true, action: { acceptEstimate(id.uuidString) }))
        answers.append(CheckAnswer(title: "Type the size", action: { fixing = Fix(id: id, floor: floor, name: name) }))
        if !approved {
            answers.append(CheckAnswer(title: "Scan it again", small: true, action: {
                session.coach = "Scan \(name): point at each wall, floor to ceiling"
                keepScanning()
            }))
        }
        var picture: CheckSpot?
        if session.preview.indices.contains(floor), let room = session.preview[floor].rooms.first(where: { $0.id == id }) {
            let poly = session.preview[floor].polygon(of: room)
            if poly.count >= 3 { picture = CheckSpot(floor: session.preview[floor], at: Geometry.centroid(poly), room: id) }
        }
        return CheckQuestion(id: "approx-\(id)", text: "\(name) wasn't fully scanned. Is its size right?",
                             detail: "Its size is the app's estimate, outlined in red on the plan.", answers: answers, spot: picture)
    }

    /// The room's estimated size stands: it is no longer an estimate, here or later in the editor.
    private func acceptEstimate(_ idString: String) {
        guard let id = UUID(uuidString: idString),
              let f = session.preview.firstIndex(where: { $0.rooms.contains { $0.id == id && $0.isApproximate } }) else { return }
        var floors = session.preview
        floors[f].confirmRoom(id)
        if let r = floors[f].rooms.firstIndex(where: { $0.id == id }) { floors[f].rooms[r].isApproximate = false }
        session.preview = floors
        lastTidied = session.preview
    }

    private var outdoorQuestion: CheckQuestion {
        let text = outsideDoors == 1 ? "Is there a balcony or deck outside this door?"
                                     : "Is there a balcony or deck outside these \(outsideDoors) doors?"
        return CheckQuestion(id: "outdoor", text: text, answers: [
            CheckAnswer(title: "No", action: { saidNoOutdoor = true }),
            CheckAnswer(title: "Yes", primary: true, action: {
                saidNoOutdoor = true
                outdoorHint = true
            }),
        ])
    }

    /// A drawing problem as a question with plain answers, each of which settles it in one tap.
    private func blockerQuestion(_ issue: PlanIssue) -> CheckQuestion {
        let text = issue.text + (levelName(issue.floorID).map { " · \($0)" } ?? "")
        let answers = blockerAnswers(issue)
        return CheckQuestion(id: "issue-" + issue.id, text: text, answers: answers, spot: spot(floor: issue.floorID, at: issue.location))
    }

    private func blockerAnswers(_ issue: PlanIssue) -> [CheckAnswer] {
        let remove = { (f: inout Floor) in _ = f.removeForIssue(issue) }
        let lineUp = { (f: inout Floor) in _ = f.lineUpForIssue(issue) }
        let leave = { (_: inout Floor) in }
        switch issue.kind {
        case .strayItem:
            return [CheckAnswer(title: "Remove it", primary: true, action: { settle(issue, remove) }),
                    CheckAnswer(title: "Keep it", action: { settle(issue) { f in f.pinIcons(issue.iconIDs) } })]
        case .crossingWalls:
            return [CheckAnswer(title: "Join them", primary: true, action: { settle(issue, lineUp) }),
                    CheckAnswer(title: "Remove shorter", action: { settle(issue, remove) })]
        case .overlappingRooms:
            return [CheckAnswer(title: "Redraw them", primary: true, action: { settle(issue, lineUp) }),
                    CheckAnswer(title: "Remove smaller", action: { settle(issue, remove) })]
        case .badRoomShape:
            // Never "Remove it": that took the whole room away. Redrawn from its walls, or left to fix by hand.
            return [CheckAnswer(title: "Redraw it", primary: true, action: { settle(issue, lineUp) }),
                    CheckAnswer(title: "Leave it", action: { settle(issue, leave) })]
        case .oversizedRoom:
            return [CheckAnswer(title: "Leave it open", primary: true, action: { settle(issue, remove) }),
                    CheckAnswer(title: "Keep it", action: { settle(issue) { f in f.confirmWalls(issue.wallIDs) } })]
        case .isolatedPiece, .strayWall, .strayDivider:
            return [CheckAnswer(title: "Remove it", primary: true, action: { settle(issue, remove) }),
                    CheckAnswer(title: "Keep it", action: { settle(issue, leave) })]
        case .turnedPart:
            return [CheckAnswer(title: "Square it", primary: true, action: { settle(issue, lineUp) }),
                    CheckAnswer(title: "Leave it", action: { settle(issue, leave) })]
        default:
            return [CheckAnswer(title: "Fix it", primary: true, action: { settle(issue, lineUp) }),
                    CheckAnswer(title: "Leave it", action: { settle(issue, leave) })]
        }
    }

    /// Carries out an answer on the issue's level, then counts the question as answered: if the same
    /// problem is still there afterwards, the user's answer stands and it isn't asked again.
    private func settle(_ issue: PlanIssue, _ change: (inout Floor) -> Void) {
        guard let i = session.preview.firstIndex(where: { $0.id == issue.floorID }) else { return }
        view = .plan
        change(&session.preview[i])
        let ids = Set(issue.wallIDs + issue.roomIDs + issue.iconIDs)
        var answered = accepted
        answered.insert(issue.id)
        for left in PlanQuality.check(session.preview[i]) where left.isBlocker && left.kind == issue.kind {
            if !Set(left.wallIDs + left.roomIDs + left.iconIDs).isDisjoint(with: ids) { answered.insert(left.id) }
        }
        accepted = answered
        lastTidied = session.preview
        nudge = false
    }

    private func keepRow(_ row: PlanChecksBox.Row) {
        guard session.preview.indices.contains(row.floor) else { return }
        session.preview[row.floor].keepCheck(row.id)
    }

    private func removeRow(_ row: PlanChecksBox.Row) {
        guard session.preview.indices.contains(row.floor) else { return }
        session.preview[row.floor].removeCheck(row.id)
        if let target = row.target, let t = session.preview.firstIndex(where: { $0.id == target }) {
            Floor.combine(&session.preview, at: row.floor, into: t)
        }
    }

    private var reviewActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            CheckCard(questions: questions, skipped: $skipped, nudge: nil, compact: true)
            if tooLittle {
                Text(CaptureGuard.tooLittle).font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if outdoorHint, !approved {
                Text("To add the balcony or deck, tap Keep scanning, go outside, then More › Outline a balcony or deck.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if !approved {
                    // The only way back to the camera from here. Every room scanned so far is kept.
                    Button("Keep scanning") { keepScanning() }
                        .buttonStyle(SecondaryButton(height: 44))
                        .frame(maxWidth: 150)
                }
                primaryAction
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .animation(.easeInOut(duration: 0.15), value: skipped)
    }

    /// "Looks good → Ready" when nothing needs fixing: one tap, the app's answers stand for any
    /// question left. With a drawing problem still open it is "Next", which settles it the app's way.
    private var primaryAction: some View {
        Button(blockers.isEmpty ? Self.looksGood : "Next") { next() }
            .buttonStyle(PrimaryButton(height: 44))
            .disabled(tooLittle || poorLevels)
            .opacity(tooLittle || poorLevels ? 0.4 : 1)
    }

    /// Never sends anyone back: anything not answered gets the app's own answer (the first, bold
    /// one), and how the review went is kept with the scan.
    private func next() {
        var settled = 0
        if !tooLittle {
            for _ in 0..<30 {
                guard let issue = blockers.first, let answer = blockerAnswers(issue).first(where: \.primary) else { break }
                let left = blockers.count
                answer.action()
                settled += 1
                if blockers.count >= left { accepted.insert(issue.id) }
            }
        }
        // Settled here is settled for good: the editor never asks about it again. So is the mesh's question
        // about a room the user named while scanning (nothing on the plan is changed for it).
        let named = meshChecks.filter { $0.needsAnswer && namedWhileScanning($0) }.map { "mesh-\($0.id)" }
        SettledQuestions.remember(accepted.union(named))
        let seconds = Int(Date().timeIntervalSince(openedAt).rounded())
        session.reviewNotes = ["Review: \(seconds) s, Skip tapped \(skipped.count) time\(skipped.count == 1 ? "" : "s"), "
            + "\(accepted.count) answered or settled on Next (\(settled) by the app), \(tidiedNotes.count) fixed before asking"]
            + tidiedNotes.map { "Review auto: " + $0 }
        approve()
    }

    static let looksGood = "Looks good → Ready"

    private var summary: String {
        // The same figure, worded the same, as the plan and the sheet show (NLA for an office, internal size for a home).
        let head = Project.headlineArea(session.preview, commercial: PropertyType.remembered == .commercial)
        let levels = session.preview.count
        let what = head.label == "Internal" ? "inside" : head.label
        // A home's other areas follow the headline figure: "plus 8 m² balcony and 36 m² garage".
        let extras = Project.areaExtras(session.preview, commercial: PropertyType.remembered == .commercial).map { ", \($0)" } ?? ""
        return "\(roomCount) room\(roomCount == 1 ? "" : "s") on \(levels) level\(levels == 1 ? "" : "s"), about \(PlanNumbers.area(head.area)) \(what)\(extras)."
    }
}

/// Fix one room the scanner couldn't complete: scan just that room, or type its size.
private struct FixRoomSheet: View {
    @ObservedObject var session: ScanSession
    var fix: ScanReview.Fix
    @Environment(\.dismiss) private var dismiss
    @State private var width = ""
    @State private var depth = ""
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("The scanner couldn't complete this room, so its size is the app's estimate. Type its real size.")
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    TextField("Width m", text: $width).keyboardType(.decimalPad).fieldStyle()
                    TextField("Depth m", text: $depth).keyboardType(.decimalPad).fieldStyle()
                    Button("Set") { apply() }
                        .font(.system(.callout, weight: .semibold))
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
                if floors.count > 1 {
                    // Levels sit side by side, each under its own name: never one over another.
                    context.draw(Text(floor.name).font(.system(size: 11, weight: .semibold)).foregroundColor(.black),
                                 at: CGPoint(x: rect.midX, y: 12))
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
        StepPage(number: 3, title: "What goes on the plan?", detail: "Stairs and walls are always drawn. You can change these any time. These choices are remembered for your next scan.", back: back) {
            VStack(spacing: 12) {
                toggleRow("toilet", PlanItemGroups.fixedTitle, PlanItemGroups.fixedDetail,
                          isOn: Binding(get: { model.project.showFixtures }, set: { v in model.editProject { $0.showFixtures = v } }))
                toggleRow("bed.double", PlanItemGroups.movableTitle, PlanItemGroups.movableDetail,
                          isOn: Binding(get: { model.project.showFurniture }, set: { v in model.editProject { $0.showFurniture = v } }))
                // Redrawn the moment a switch changes.
                FloorPreview(floors: model.project.floors, template: model.project.template,
                             showFixtures: model.project.showFixtures, showFurniture: model.project.showFurniture)
                    .id("\(model.project.showFixtures)-\(model.project.showFurniture)")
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
                                .font(.system(.title3, weight: .semibold))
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
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(title).font(Theme.title(28))
                        if !detail.isEmpty { HelpDot(text: detail) }
                    }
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
        self.font(.system(.body))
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


/// A small "Room 4 saved" over the map, for a moment after each room's capture is saved.
struct RoomSavedTick: View {
    var text: String
    /// In the scan's green, the colour of the outline drawn over rooms already saved.
    var green = false

    var body: some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(green ? Color(red: 0, green: 0.902, blue: 0.463) : .white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.black.opacity(0.6), in: Capsule())
            .transition(.opacity)
            .accessibilityLabel(text)
    }
}
