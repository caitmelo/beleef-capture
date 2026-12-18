import CoreMotion
import ARKit
import AVFoundation
import RealityKit
import RoomPlan
import SwiftUI
import UIKit

/// What the scan screen shows. Owned by SwiftUI, driven by ScanViewController.
@MainActor
final class ScanSession: ObservableObject {
    enum Phase: Equatable {
        case scanning
        case paused(String)
        /// Building the plan from what was scanned so far.
        case processing
        /// The preview is ready. The user can resume or save.
        case review
        case failed(String)
    }

    @Published var phase: Phase = .scanning
    @Published var coach = CoachCopy.move
    @Published var warning: String?
    @Published var wallCount = 0
    /// Wall ends the scan hasn't joined to anything yet, counted live while scanning.
    @Published var looseEndCount = 0
    /// Gaps in the walls, as the user would count them.
    var gapCount: Int { (looseEndCount + 1) / 2 }
    /// "Room 4 saved", for a moment after each room's capture is saved.
    @Published var savedTick: String?
    /// For a moment when the walls of the room being scanned first close round the user: "Room done".
    @Published var roomDone = false
    /// Rooms saved so far in this scan: always shown while scanning, so a room never looks lost.
    @Published var savedRooms = 0
    /// Where most of the walls not yet scanned are ("the kitchen"), for the line before Finish.
    @Published var gapPlace: String?
    /// Walls not scanned yet across every room so far: open wall ends paired up.
    var missingWalls: Int { (map.loose.count + 1) / 2 }
    @Published var startedAt = Date()
    /// The walls read so far, seen from above, for the small map on the scan screen.
    @Published var map = ScanMap()
    /// Plan preview built from the scan so far.
    @Published var preview: [Floor] = []
    /// The LiDAR shape of the home, for the 3D review.
    @Published var meshData: Data?
    /// The finished scan, ready to save as a home.
    private(set) var scanJSON: Data?
    private(set) var usdz: Data?

    let place = PlaceStore()
    /// The video of this scan, for an inspection report from the same walk.
    let video = ScanVideoRecorder()
    /// A frame just looked like it shows damage. Clears itself after a few seconds.
    @Published var damageCue = false

    /// What the scanner has recognised within a few metres of the phone (RoomPlan's names: "bed",
    /// "oven", "toilet"…), so reminders can fit the room the user is in.
    @Published var nearby: Set<String> = []
    /// How warm the phone is. Only `hot` (critical) shows anything: the scan pauses itself and saves.
    enum Heat: Equatable { case fine, warm, hot }
    @Published var heat = Heat.fine
    /// The phone's own thermal step, for the heat ladder.
    @Published var heatLevel = HeatLevel.nominal
    /// The ladder's line for the scan screen, or nil. Only critical has one.
    @Published var heatLine: String?
    /// The scan paused itself because the phone got critical. Resume is offered as soon as it is below critical.
    @Published var heatPaused = false
    /// The camera is trying to find its place again after a pause.
    @Published var findingPlace = false
    /// "Add to this scan": nil when not carrying on a home; false while (or after failing) looking for the
    /// home's saved map; true once the camera found its place on it (AddToScan).
    @Published var homeFound: Bool?
    /// It has been trying for a while: offer to carry on as a separate part.
    @Published var placeLost = false
    /// What the camera saw just before the pause, shown faintly so the user can point back at it.
    @Published var lastView: UIImage?
    /// The level being scanned (0 is where the scan started), and how many there are so far.
    @Published var level = 0
    @Published var levelCount = 1
    /// The level the small map shows.
    @Published var mapLevel = 0
    /// Between "Going upstairs" and "I'm on the next floor".
    @Published var climbing = false
    @Published var stairsMarked = false
    /// An outdoor area being walked or tapped out, and the corners so far (metres, from above).
    enum OutdoorMode: Equatable {
        case walk, corners
        /// Two taps along the foot of a glass wall or door the scanner can't see.
        case glass
    }
    @Published var outdoorMode: OutdoorMode?
    @Published var outdoorPoints: [CGPoint] = []
    @Published var outdoorCount = 0

    // Set by the view controller.
    /// True while the phone is outside: the yard is being recorded for the site plan.
    @Published var outside = false
    /// True once the phone has come back to where the scan began.
    @Published var backAtStart = false
    /// Each floor has its own start point (the scan start on the first floor, the moment a new floor
    /// is confirmed on the others). True once the phone is back at this floor's start.
    @Published var backAtFloorStart = false
    /// More than a few metres from where this floor started.
    @Published var awayFromFloorStart = false
    /// "Finish where you started on this floor." for a few seconds as each floor starts.
    @Published var floorTip = false
    var onYardMark: (String) -> Void = { _ in }

    // Floor tracking: the floor is worked out from the phone's height, with nothing to tap.
    struct KnownLevel: Identifiable, Equatable {
        var id: Int
        var name: String
    }
    /// What the pill on the scan screen reads: "Ground floor", "Stairs", "First floor".
    @Published var levelName = FloorTracker.defaultName(0)
    @Published var knownLevels: [KnownLevel] = [KnownLevel(id: 0, name: FloorTracker.defaultName(0))]
    /// "First floor: new level started", shown for a moment.
    @Published var levelNote: String?
    /// "Now scanning First floor" with a one-tap Undo, when the app started a floor by itself.
    struct FloorBanner: Equatable {
        var text: String
        var level: Int
        /// The floor it came from: Undo folds the new floor back into this one. Nil for no Undo.
        var from: Int?
    }
    @Published var floorBanner: FloorBanner?
    /// "Undo" on the banner: the floor the app started is part of the one before after all.
    func undoFloorBanner() {
        guard let banner = floorBanner, let from = banner.from else { return }
        floorBanner = nil
        mergeLevel(banner.level, into: from)
    }
    /// Back at this floor's pin with the floor walked: "Floor done ✓". Cleared on the next floor.
    @Published var floorDone = false
    /// Heading upstairs before coming back to the pin: "Walk back to the pin first", for a moment.
    @Published var walkBackFirst = false
    /// The camera has not known where it is for over a second: nothing is being added to the scan.
    @Published var trackingLost = false
    /// Why, in plain words, when the camera says.
    @Published var lostReason = ""
    /// It has been lost long enough to offer carrying on from here as a new part.
    @Published var canContinueFromHere = false
    /// "Finish this floor" was tapped: the scanner is resting until "Start next floor".
    @Published var betweenFloors = false
    var onContinueHere: () -> Void = {}
    var onFinishFloor: () -> Void = {}
    var onStartNextFloor: () -> Void = {}
    var onSayInside: () -> Void = {}
    /// Carries on from where the phone is now, as a new part that is lined up when the plan is built.
    func continueFromHere() { onContinueHere() }
    /// Saves this floor and rests the scanner while the phone is carried to the next one.
    func finishFloor() { onFinishFloor() }
    func startNextFloor() { onStartNextFloor() }
    /// The user says they are indoors: stops the yard recording that was started by mistake.
    func sayInside() { onSayInside() }
    var onRenameLevel: (Int, String) -> Void = { _, _ in }
    var onMergeLevel: (Int, Int) -> Void = { _, _ in }
    func renameLevel(_ level: Int, to name: String) { onRenameLevel(level, name) }
    /// Treats `level` as part of `other` (the app guessed a floor that isn't one).
    func mergeLevel(_ level: Int, into other: Int) { onMergeLevel(level, other) }

    /// "Looks like you're upstairs. Start First floor?": the floor tracker only suggests; nothing
    /// changes until Yes.
    @Published var floorQuestion: String?
    /// Left unanswered for a while: the card folds down into a small chip on the floor pill.
    @Published var floorQuestionFolded = false
    @Published var floorQuestionIsNew = true
    /// Which way the tracker thinks the phone went (nil: not known): orders the card's answers.
    @Published var floorQuestionUp: Bool?
    var onFloorAnswer: (Bool) -> Void = { _ in }
    var onFloorPick: (FloorQuestion.Answer) -> Void = { _ in }
    /// "Same floor (a few steps)", "Upstairs" or "Downstairs" on the floor question.
    func pickFloor(_ answer: FloorQuestion.Answer) { onFloorPick(answer) }
    var onStepFloor: (Bool) -> Void = { _ in }
    func answerFloor(_ yes: Bool) { onFloorAnswer(yes) }
    /// "Next floor" / "Previous floor" from the floor pill.
    func stepFloor(up: Bool) { onStepFloor(up) }

    // Live labels: what the room scanner sees, named over the camera. Tap one to correct it; when the
    // scanner can't tell, one small question at a time. No AI and no network: RoomPlan's own live result.
    @Published var correcting: LiveThing?
    @Published var liveQuestion: LiveQuestion? {
        didSet {
            if liveQuestion?.id != oldValue?.id {
                liveQuestionShot = nil
                liveQuestionTyping = false
            }
        }
    }
    /// "Something else…" was tapped on the question card and a name is being typed: it is not taken away.
    @Published var liveQuestionTyping = false
    /// A small picture of what the open question is about, its outline drawn on (QuestionShot): shown at the top
    /// of the card so the user knows which thing is meant. One at a time, dropped when the question goes.
    struct QuestionPicture {
        var id: String
        var image: UIImage
    }
    @Published var liveQuestionShot: QuestionPicture?
    /// The picture for this question, once it is made.
    func shot(for question: LiveQuestion) -> UIImage? {
        liveQuestionShot?.id == question.id ? liveQuestionShot?.image : nil
    }
    @Published var corrections: [ScanCorrection] = []
    struct LiveAsk: Equatable {
        var question: LiveQuestion
        var axes: Int
        var level: Int
    }
    /// Questions asked while scanning and never answered: asked once more on the review.
    @Published var liveLeftovers: [LiveAsk] = []

    // Outside, the app names what it sees by itself (see OutdoorSpotting); one centred card when it isn't sure.
    @Published var outdoorQuestion: OutdoorQuestion? {
        didSet { if outdoorQuestion?.id != oldValue?.id { outdoorTyping = false } }
    }
    /// "Something else…" was tapped on the outdoor card: it stays up while the name is typed.
    @Published var outdoorTyping = false
    /// The app can name things outside by itself now. When not (no key, offline, too hot), the coach asks for + as before.
    @Published var outdoorAIWorking = false
    /// Outdoor features seen and never named: one tap each on the review.
    @Published var outdoorLeftovers: [OutdoorQuestion] = []
    /// Outdoor kinds seen this scan ("Hot water system", "Gas meter"): an inspection on the same walk uses them.
    @Published var outdoorSeen: Set<String> = []
    var onOutdoorAnswer: (OutdoorQuestion, String) -> Void = { _, _ in }
    var onOutdoorLeftover: (OutdoorQuestion, String) -> Void = { _, _ in }
    /// An answer on the outdoor card: a name, "Not there", or (off the lot) yes or next door.
    func answerOutdoor(_ question: OutdoorQuestion, _ answer: String) { onOutdoorAnswer(question, answer) }
    /// An answer on the review to an outdoor feature left unnamed.
    func answerOutdoorLeftover(_ question: OutdoorQuestion, _ answer: String) { onOutdoorLeftover(question, answer) }
    /// How a point in the scan's first axes lands on the review's plan, and which axes those are.
    var planTransform = PlanTransform()
    var mainAxes = 0
    var onCorrect: (LiveThing, String, String, Point2?) -> Void = { _, _, _, _ in }
    var onLiveQuestionGone: () -> Void = {}
    func correct(_ thing: LiveThing, as label: String, source: String = "tap", beyond: Point2? = nil) {
        onCorrect(thing, label, source, beyond)
    }
    /// The answer to a glass question: the plan takes it as the user's label; "Not sure" only settles it.
    func answerGlass(_ question: LiveQuestion, _ answer: String) {
        correct(question.thing, as: LiveGlass.label(forAnswer: answer) ?? "", source: "glass", beyond: question.beyond)
        if liveQuestion?.id == question.id { liveQuestion = nil }
    }

    /// The answer to a question the app asked by itself (not glass): stored the same way as a tap on the thing.
    /// "Not sure" only settles it, so it is not asked again.
    func answerQuestion(_ question: LiveQuestion, _ answer: String) {
        if question.isGlass {
            answerGlass(question, answer)
        } else {
            switch TapName.stored(answer, for: .thing(question.thing)) {
            case .label(let label): correct(question.thing, as: label, source: "question", beyond: question.beyond)
            case .keep, .mark(_): correct(question.thing, as: "", source: "question")
            }
        }
        if liveQuestion?.id == question.id { liveQuestion = nil }
        if MarkCatalog.tidy(answer) != MarkCatalog.tidy(TapName.notSure) { confirm(answer) }
    }

    /// A name typed after "Something else…" on a question card ("Folding door"): the thing gets that name, the
    /// same as tapping it and typing the name.
    func answerQuestionTyped(_ question: LiveQuestion, _ words: String) {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let label = question.typedLabel(text) {
            correct(question.thing, as: label, source: question.isGlass ? "glass" : "question", beyond: question.beyond)
        } else {
            correct(question.thing, as: "", source: "question")
        }
        if liveQuestion?.id == question.id { liveQuestion = nil }
        confirm(text)
    }

    // "Tap anything to say what it is": the card for what was tapped, and a short "Marked as …" after.
    struct TapAsk: Equatable, Identifiable {
        var id = UUID()
        var hit: TapHit
        var menu: TapName.Menu
        var choices: TapChoices
    }
    @Published var tapAsk: TapAsk?
    @Published var tapConfirm: String?
    var onTapAnswer: (TapAsk, String) -> Void = { _, _ in }
    var onTapSomethingElse: (TapAsk) -> Void = { _ in }
    /// A choice (or a typed name) for what was tapped.
    func answerTap(_ ask: TapAsk, _ answer: String) { onTapAnswer(ask, answer) }
    /// "Something else…" on a bare point: a named mark, with the usual naming bar (type or say it).
    func tapSomethingElse(_ ask: TapAsk) { onTapSomethingElse(ask) }
    func cancelTap() { tapAsk = nil }
    var onNameMiddle: () -> Void = {}
    /// The + on the scan screen: names what is in the middle of the camera (inside or out).
    func nameMiddle() { onNameMiddle() }

    /// "Marked as Pantry" for a couple of seconds.
    func confirm(_ answer: String) {
        let words = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        let line = MarkCatalog.tidy(words) == MarkCatalog.tidy(LiveLabels.notThere) ? "Removed" : "Marked as " + words
        tapConfirm = line
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if self?.tapConfirm == line { self?.tapConfirm = nil }
        }
    }

    /// The question card was closed without an answer.
    func skipLiveQuestion() {
        liveQuestion = nil
        onLiveQuestionGone()
    }

    /// An answer on the review to a question left from the scan: kept in the scan file (so every rebuild
    /// has it) and applied to the plan being reviewed.
    func answerLeftover(_ ask: LiveAsk, _ answer: String) {
        // A glass answer means the plan's word for it ("Sliding door" is a sliding glass door); "Not sure" changes nothing.
        var label = answer
        if ask.question.isGlass {
            guard let said = LiveGlass.label(forAnswer: answer) else {
                liveLeftovers.removeAll { $0.question.id == ask.question.id }
                return
            }
            label = said
        } else {
            // The same words as a tap on the thing; "Not sure" changes nothing.
            guard case .label(let said) = TapName.stored(answer, for: .thing(ask.question.thing)) else {
                liveLeftovers.removeAll { $0.question.id == ask.question.id }
                return
            }
            label = said
        }
        let c = ScanCorrection.of(ask.question.thing, label: label, axes: ask.axes, level: ask.level, source: "review",
                                  beyond: ask.question.beyond)
        ScanCorrections.record(c, into: &corrections)
        liveLeftovers.removeAll { $0.question.id == ask.question.id }
        if let json = scanJSON, let changed = ScanCorrections.adding(c, toScanJSON: json) {
            scanJSON = changed
            ScanViewController.savePending(json: changed, usdz: usdz)
        }
        guard ask.axes == mainAxes else { return }
        let order = preview.indices.sorted { a, b in
            (preview[a].level == ask.level ? 0 : 1) < (preview[b].level == ask.level ? 0 : 1)
        }
        for i in order {
            if preview[i].applyCorrection(c, transform: planTransform) { break }
        }
    }

    // Press and hold on the camera view to label something.
    /// The mark just dropped, waiting for its name.
    @Published var labelling: UUID?
    @Published var markCount = 0
    var onMarkLabel: (UUID, String) -> Void = { _, _ in }
    var onMarkRemove: (UUID) -> Void = { _ in }
    func labelMark(_ id: UUID, _ label: String) { onMarkLabel(id, label) }
    func removeMark(_ id: UUID) { onMarkRemove(id) }

    // Damage the live check thinks it can see (inspections only).
    struct DamagePrompt: Equatable {
        var what: String
        /// Where in the camera view, as fractions from the top left. Nil when the check gave no box.
        var box: CGRect?
    }
    @Published var damagePrompt: DamagePrompt?
    var onDamageResolved: () -> Void = {}
    /// The prompt was dismissed or marked: the same spot is not prompted again.
    func resolveDamage() {
        damagePrompt = nil
        onDamageResolved()
    }
    /// Names what the phone is standing at outside ("Pool", "Shed").
    func markYard(_ kind: String) { onYardMark(kind) }

    var onComplete: () -> Void = {}
    var onResume: () -> Void = {}
    var onCancel: () -> Void = {}
    var onPause: (String) -> Void = { _ in }
    var onNewPart: () -> Void = {}
    var onLevel: (Int) -> Void = { _ in }
    var onArrived: () -> Void = {}
    var onOutdoorStart: (OutdoorMode) -> Void = { _ in }
    var onOutdoorCorner: () -> Void = {}
    var onOutdoorFinish: (String?) -> Void = { _ in }
    var onShowLevel: (Int) -> Void = { _ in }
    /// Shows another level on the small map.
    func showLevel(_ level: Int) { onShowLevel(level) }

    /// Stops the camera so the phone can cool or the user can take a break. Everything so far is saved.
    func pause(_ message: String = "Paused. Your scan is saved.") { onPause(message) }
    /// The camera can't find its place: carry on as a separate part, lined up on the plan afterwards.
    func startNewPart() { onNewPart() }
    /// "Going upstairs" (+1) or "Going downstairs" (−1).
    func changeLevel(_ by: Int) { onLevel(by) }
    func arrivedOnLevel() { onArrived() }
    func startOutdoor(_ mode: OutdoorMode) { onOutdoorStart(mode) }
    func addOutdoorCorner() { onOutdoorCorner() }
    /// Saves the outdoor area as this kind ("balcony", "deck", "patio", "alfresco"), or drops it with nil.
    func finishOutdoor(_ kind: String?) { onOutdoorFinish(kind) }

    /// Sizes typed on the review for rooms the scanner couldn't complete, by room name.
    var enteredSizes: [String: (width: Double, depth: Double)] = [:]
    /// How the review went (time, Skips, what the app settled), kept in the scan's notes.
    var reviewNotes: [String] = []
    /// What the automatic steps did to the plan, and every step put back because it would undo the scan.
    var pipelineNotes: [String] = []

    func complete() { onComplete() }
    func resume() { onResume() }
    func cancel() { onCancel() }

    func finished(json: Data, usdz: Data?) {
        scanJSON = json
        self.usdz = usdz
        // On disk straight away, so nothing is lost if the app closes before the home is saved.
        ScanViewController.savePending(json: json, usdz: usdz)
        // Apple walls (the walls, doors and windows exactly as scanned) unless Settings → Plan cleanup says otherwise.
        let mode = PlanMode.current
        let built = ScanPlan.build(json, mode: mode)
        planTransform = built?.transform ?? PlanTransform()
        // The app finishes the plan itself, so every room has a size before anyone leaves the house. Every
        // automatic step is checked against what the scanner saw (FaithfulGuard); a step that would undo it
        // is put back and noted.
        let commercial = PropertyType.remembered == .commercial
        // An apartment: the building's corridor outside the front door is not part of the unit.
        let apartment = PropertyType.remembered == .apartment
        let out = built.map { ScanPlan.finish($0, mode: mode, commercial: commercial, apartment: apartment) }
        var floors = out?.floors ?? []
        pipelineNotes = out?.notes ?? []
        for i in floors.indices {
            // Rooms named while scanning keep the user's name, whatever the mesh thought.
            built?.applyUserRooms(to: &floors[i])
            // A size typed on the review survives scanning a bit more.
            for (name, size) in enteredSizes {
                guard let room = floors[i].rooms.first(where: { ApproximateText.name($0) == name && $0.isApproximate }) else { continue }
                if floors[i].setRoomExtent(room.id, horizontal: true, to: size.width),
                   floors[i].setRoomExtent(room.id, horizontal: false, to: size.depth) {
                    floors[i].confirmRoom(room.id)
                }
            }
        }
        preview = floors
        phase = preview.isEmpty ? .failed("No walls were read. Resume and walk the edge of each room.") : .review
    }

    /// RoomPlan's structure, wrapped with what we know about the capture. `pieces` are stretches that
    /// lost their place and have their own axes; `notes` are the capture's own counts and extras
    /// (outdoor areas, stair paths).
    /// The rooms as scanned, without Apple's joiner: each room's walls, doors, windows and objects are already in
    /// the one camera session's coordinates, so the plan builder reads them like a joined structure.
    nonisolated static func wrapRooms(_ rooms: [CapturedRoom], heading: Double?, notes: [String: Any] = [:]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var list: [Any] = []
        for room in rooms {
            guard let data = try? encoder.encode(room), let json = try? JSONSerialization.jsonObject(with: data) else { continue }
            list.append(json)
        }
        guard !list.isEmpty else { throw CocoaError(.coderInvalidValue) }
        var meta: [String: Any] = [
            "captureMethod": "roomplan-lidar",
            "deviceModel": UIDevice.current.model,
            "capturedAt": ISO8601DateFormatter().string(from: Date()),
        ]
        if let heading { meta["cameraFacingHeadingDeg"] = heading }
        for (key, value) in notes { meta[key] = value }
        let root: [String: Any] = ["structure": ["rooms": list], "beleef": meta]
        return try JSONSerialization.data(withJSONObject: root)
    }

    nonisolated static func wrap(structure: CapturedStructure, heading: Double?,
                                 pieces: [(structure: CapturedStructure, level: Int, extras: [String: Any])] = [],
                                 notes: [String: Any] = [:]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let body = try JSONSerialization.jsonObject(with: try encoder.encode(structure))
        var meta: [String: Any] = [
            "captureMethod": "roomplan-lidar",
            "deviceModel": UIDevice.current.model,
            "capturedAt": ISO8601DateFormatter().string(from: Date()),
        ]
        if let heading { meta["cameraFacingHeadingDeg"] = heading }
        for (key, value) in notes { meta[key] = value }
        var root: [String: Any] = ["structure": body, "beleef": meta]
        var extra: [[String: Any]] = []
        for piece in pieces {
            guard let data = try? encoder.encode(piece.structure),
                  let json = try? JSONSerialization.jsonObject(with: data) else { continue }
            var item: [String: Any] = ["structure": json, "level": piece.level]
            for (key, value) in piece.extras { item[key] = value }
            extra.append(item)
        }
        if !extra.isEmpty { root["pieces"] = extra }
        return try JSONSerialization.data(withJSONObject: root)
    }
}

/// What the small map on the scan screen draws: walls from above, in metres, in the scan's own axes.
struct ScanMap: Equatable {
    struct Wall: Equatable {
        var a: CGPoint
        var b: CGPoint
        /// Height of the wall's foot, so the map can show one level at a time.
        var foot: CGFloat = 0
    }
    var walls: [Wall] = []
    /// Floor height of the level to show, or nil to show every wall.
    var floorY: CGFloat?
    var phoneY: CGFloat = 0
    /// An outdoor area being traced.
    var tracing: [CGPoint] = []
    /// Wall ends that don't meet anything yet.
    var loose: [CGPoint] = []
    var phone: CGPoint?
    /// Things the user has labelled, as dots.
    var marks: [CGPoint] = []
    /// Where the walk of the floor on the map started: finish each floor back at this pin.
    var start: CGPoint?
    /// The way the camera faces, as an angle on the map (radians, from +x towards +y).
    var facing: Double = 0
}

/// Writes the mid-scan safety copy, one at a time, away from the camera.
private let scanCheckpointQueue = DispatchQueue(label: "scan.checkpoint", qos: .utility)

/// One continuous RoomPlan capture for the whole home, stairs and upper levels included.
///
/// A single ARSession is shared by RoomPlan and an ARView that draws the LiDAR mesh as a fine
/// white wireframe. RoomCaptureView is not used, so there are no object boxes or wall outlines.
/// Adapted from the earlier CaptureViewController.
final class ScanViewController: UIViewController, RoomCaptureSessionDelegate, ARSessionDelegate {
    let session: ScanSession
    private let arSession = ARSession()
    private lazy var roomSession = RoomCaptureSession(arSession: arSession)
    private var arView: ARView!
    private let meshRoot = AnchorEntity(world: matrix_identity_float4x4)
    /// The green LiDAR mesh, one piece per ARMeshAnchor: its wireframe and its light fill, on entities that
    /// follow the anchor. Pieces are kept and updated one or two at a time, never all torn down and redrawn
    /// together: redrawing the whole mesh once a second made the camera look like a video buffering
    /// (Caitlin, 18 Dec 2026).
    private final class MeshPiece {
        let wire = ModelEntity()
        let fill = ModelEntity()
        var builtAt: CFTimeInterval = 0
        var faces = -1
    }
    private var meshPieces: [UUID: MeshPiece] = [:]
    /// Whether the mesh is hidden for a moment (the camera lost its place briefly): hidden, not cleared.
    private var meshHidden = false
    private var displayLink: CADisplayLink?
    /// The last good picture, held over the camera while it restarts (a new room or floor, a resume), so
    /// the screen never goes black. Taken off as soon as the camera shows a picture again.
    private let coverView = UIImageView()
    private var coveredAt: CFTimeInterval?
    private var coverStamp: TimeInterval = 0
    private var coverTimer: Timer?
    private var coverSaid = false
    /// Until when a cover is part of a quiet restart (a room cut, a scanner error carried on): it says nothing.
    private var quietCoverUntil: CFTimeInterval = 0
    /// Since when the camera has been unsure where it is, for drawing: a blip shorter than `overlayGrace` keeps what
    /// is drawn over the camera (clearing and redrawing it on every blip made the screen flicker).
    private var weakSince: CFTimeInterval?
    private static let overlayGrace: CFTimeInterval = 0.6
    /// Watches the picture closely for a few seconds after a quiet cut or restart (`watchQuietly`).
    private var blackGuard: Timer?
    private var blackGuardUntil: CFTimeInterval = 0
    private lazy var coverContext = CIContext()
    private var lastGoodPicture: UIImage?
    private var lastGoodAt: CFTimeInterval = 0
    private var blackSince: CFTimeInterval?
    /// Said when the camera takes more than a moment to come back.
    static let holdStillLine = "Hold still, finding your place"
    private var cachedTriangles: [LidarMesh.Triangle] = []
    private var lastWireAt: TimeInterval = 0
    private var meshAttempts = 0
    private var lastMeshAttempt: TimeInterval = 0
    private var occlusionOn = false
    private var askedForLabels = false
    /// The floor-plan grid of floor, ceiling and glass, read from the mesh as the scan goes.
    private let meshGrid = MeshGridRecorder()

    /// Records the yard while the phone is outside.
    private let yard = OutdoorRecorder()
    /// Outside: names the pool, the shed and the clothesline by itself.
    private let outdoorAI = OutdoorNamer()
    private var lastOutdoorStep: CFTimeInterval = 0
    /// The scan mark made for each named outdoor sighting.
    private var sightingMarks: [UUID: UUID] = [:]
    /// The live labels over the camera, and the questions asked when the scanner can't tell.
    private let labeller = LiveLabeller()
    /// Seconds between reads of the room scanner's live result for the labels; nil is off (critical heat).
    private var liveEvery: Double? = 0.5
    private var lastLiveRead: CFTimeInterval = 0
    private var lastAskCheck: CFTimeInterval = 0
    /// When each thing RoomPlan reported (object, wall, door, window, opening, room) was first and last
    /// seen, in seconds into the scan video: the editor plays the video at that moment. Saved as `beleef.seenAt`.
    private var seenAt: [UUID: [Double]] = [:]
    /// Seconds into the video when the current room's capture started.
    private var stretchVideoStart: Double = 0
    /// Every live question asked, with the axes and floor it was asked on.
    private var liveAsks: [ScanSession.LiveAsk] = []
    /// Things pressed and held on to label, and the part of the scan each belongs to.
    private var marks: [ScanMark] = []
    private var markParts: [UUID: Int] = [:]
    private var markPins: [UUID: UILabel] = [:]
    private var tracker: FloorTracker = {
        var t = FloorTracker()
        // Floors are started by the app itself after a real climb: a banner says so, with Undo.
        t.askFirst = false
        return t
    }()
    /// Each floor's walk: back at its pin after covering it is "Floor done".
    private var floorLoop = FloorLoop()
    /// When the current floor question first appeared, and where the phone was then.
    private var questionAt: CFTimeInterval = 0
    private var lastHere = SIMD3<Float>(0, 0, 0)
    private var scanBegan = CACurrentMediaTime()
    /// Where damage was prompted and then dismissed or marked, so it isn't prompted twice.
    private var damageSpots: [SIMD3<Float>] = []
    private var damageSpot: SIMD3<Float>?
    private var rooms: [CapturedRoom] = []
    /// Which part each stretch belongs to. Part 0 is the scan's own axes; a later part started
    /// after the camera lost its place has axes of its own and is fitted back when the plan is built.
    private var roomParts: [Int] = []
    private var part = 0
    /// The level each part was started on.
    private var partLevels: [Int] = [0]
    private var breakOnNextStart = false
    /// Which set of axes each part was scanned in. A new part after a floor change keeps the axes;
    /// one after the camera lost its place has axes of its own.
    private var partAxes: [Int] = [0]
    private var axes = 0
    /// Compass heading of each set of axes' −Z, for lining a floor in its own axes up with the rest.
    private var axesHeadings: [Int: Double] = [:]
    /// The next start is a new part on a new floor, in the same axes.
    private var levelCutOnNextStart = false
    /// The room scanner is resting because the camera lost its place (or between floors). The camera
    /// itself is still running.
    private var roomResting = false
    /// The part each stretch that is being ended belongs to, in order. The room scanner hands a
    /// stretch back a moment after it is stopped, by which time a new part may have begun.
    private var endingParts: [Int] = []
    /// Whether each stretch being ended was captured outside, in the same order as `endingParts`.
    private var endingOutdoor: [Bool] = []
    /// Whether the stretch now running began with the phone outside.
    private var stretchOutdoor = false
    /// Stretches captured outside (indexes into `rooms`): kept apart from the house so a walk through the
    /// yard can never scramble the plan. Saved with the scan for the site plan.
    private var outdoorRooms = Set<Int>()
    /// Whether the phone was outside at the last frame, to cut the stretch when it goes out or comes in.
    private var wasOutside = false
    private var keepSafetyCopy = false
    private var lostSince: CFTimeInterval?
    private var lastTrackingProblem: CFTimeInterval = 0
    /// When the phone last reached a new floor (or started one). Tracking is at its weakest at the top of the
    /// stairs, so for a while after this the room scanner rests at the first sign of a lost place.
    private var levelChangedAt: CFTimeInterval = 0
    private var stretchBegan: CFTimeInterval = 0
    /// Room by room: each room is its own short capture on the one camera session.
    private var stretchWatch = StretchWatch()
    /// How far the phone has turned lately, and the corners of this capture's walls: a capture that is due is cut
    /// at a turn or a corner, never partway along a wall.
    private var turnWatch = TurnWatch()
    private var roomCorners: [Point2] = []
    /// The next start is a new room after an automatic cut: nothing on screen changes but a small tick.
    private var quietRestart = false
    /// Captures restarted in a row after the room scanner stopped with an error.
    private var errorRestarts = 0
    /// Doors and openings of the room being captured, seen from above.
    private var doorCentres: [Point2] = []
    /// The box around the walls of the room being captured.
    private var roomBox: (min: Point2, max: Point2)?
    /// Glass (a window or glass door) within two metres in front of the phone.
    private var glassAhead = false
    /// What the room scanner last saw: object names and where they are, for "near the kitchen".
    private var objectSpots: [(at: Point2, name: String)] = []
    private var cueBudget = CueBudget()
    /// Named objects of earlier rooms, kept when the next room starts.
    private var earlierSpots: [(at: Point2, name: String)] = []
    private var fusion = HeightFusion()
    private var axesJustReset = false
    private let altimeter = CMAltimeter()
    private var altimeterOn = false
    private var baro: Double?
    /// The barometer's reading when each level was first stood on, to see if it agrees with a climb.
    private var levelBaro: [Int: Double] = [:]
    /// The user said "I'm inside": outside is not guessed again until the floor or the part changes.
    private var saidInside = false
    private var restartAfterEnd = false
    private var stretches = 0
    /// What the floor tracker decided, in order, for the scan record ("Report a problem").
    private var levelLog: [String] = []
    private var frameBreaks = 0
    private var thermalPauses = 0
    private var relocalised = 0
    private var findingSince: CFTimeInterval?
    /// Floor height of each level, from where the phone was when the user said they had arrived.
    private var levelFloors: [Int: Float] = [:]
    private var stairPath: [SIMD3<Float>] = []
    private var stairPaths: [(points: [SIMD3<Float>], from: Int)] = []
    private var outdoorPath: [SIMD3<Float>] = []
    private var outdoorAreas: [(points: [SIMD3<Float>], level: Int, kind: String, walked: Bool, part: Int)] = []
    private var lowPower = false
    /// Seconds between wireframe redraws: once a second, every 3 s when the phone is hot.
    private var wireEvery: Double = ThermalPolicy.coolRedraw
    /// Seconds between mesh-grid updates from the heat ladder; nil is off.
    private var meshEvery: Double? = 2
    /// The heat log: every 10 s while scanning, with what was running. Saved in the scan file and the checkpoint.
    private var thermalLog: [HeatLogEntry] = []
    private var heatTimer: Timer?
    private var scanStartedAt: Date?
    /// When this continuous stretch of scanning began (reset by every pause).
    private var scanningSince: CFTimeInterval?
    /// Paused (by the user, heat, a call or the battery) with the camera kept running lightly: the screen
    /// stays on and dimmed so it can't lock and stop the camera.
    private var pausedAwake = false
    /// Where the phone last stood while the camera knew where it was, in the current axes.
    private var lastGoodPose: ScanPose?
    /// The next start is a new part because the camera could not find its old place: the walls on the
    /// small map are carried into the new axes from where the phone stopped.
    private var carryOnNextStart = false
    private var carrying: (walls: [ScanMap.Wall], from: ScanPose)?
    /// The camera format asked for this stretch (once per stretch, as RoomPlan sets its own when it starts).
    private var formatAsked = false
    private var lastMapPhoneAt: CFTimeInterval = 0
    /// Set before the scan screen opens to carry on the scan saved when the app closed.
    static var resumeSavedScanNext = false
    /// Set before the scan screen opens to carry on a home another day: its saved map of the place.
    static var homeMapNext: ARWorldMap?
    private var homeMapMode = false
    private var running = false
    private var cancelled = false
    private var lastGapCheck: CFTimeInterval = 0
    /// When what has been scanned so far was last written to disk, in case the app is closed mid-scan.
    private var lastCheckpoint: CFTimeInterval = 0
    /// The camera's map of the place, kept so a resume after the camera was stopped (screen lock, app
    /// in the background) can find its place against it.
    private var savedWorldMap: ARWorldMap?
    /// True when the camera itself was stopped; a resume then starts it with the saved map.
    private var arWasStopped = false
    private var lastMapAt: CFTimeInterval = 0
    private var lastPhoneAt: CFTimeInterval = 0
    /// Walls from stretches of the walk that have already ended (after a pause or "Keep scanning").
    private var earlierSegments: [ScanMap.Wall] = []
    private var completing = false
    private var interrupted = false
    private var origin: SIMD3<Float>?
    private var floorStarts = FloorStarts()
    private var lastCamera: SIMD3<Float>?
    private var lastStamp: TimeInterval?
    private var speed: Float = 0
    private var trackingNormal = false
    private var shownTip = false
    private var tipUntil: Date?
    private var instruction: RoomCaptureSession.Instruction = .normal
    private var observers: [NSObjectProtocol] = []
    private var viewport = CGSize.zero
    private var heading: Double?
    /// Running sum of compass readings taken all through the scan, as a direction (east, north part),
    /// each weighted by how sure the compass was. One reading indoors can be well out; many are not.
    private var headingSum = (x: 0.0, y: 0.0)
    private var headingSeen = 0

    init(session: ScanSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private lazy var wireMaterial = UnlitMaterial(color: LidarMesh.scanColour)
    /// The rooms already saved: a green outline of their walls, drawn until the end of the scan, so
    /// walking out and back in never looks like anything was lost.
    private lazy var savedMaterial = UnlitMaterial(color: LidarMesh.scanColour)
    private var savedEntities: [ModelEntity] = []
    /// The walls of the room being scanned: a thin white outline while it is still open, solid green walls
    /// and a green floor once they close round the user ("Room done", once a room).
    private var liveWallEntities: [ModelEntity] = []
    private var lastLiveWallsAt: CFTimeInterval = 0
    private var roomDoneWatch = RoomDoneWatch()
    /// Rooms that have closed around the user this stretch (outlines on the floor, in metres). A wall on one
    /// of them stays green after the user walks on, so a wall already captured never looks undone again.
    private var doneOutlines: [[Point2]] = []
    private lazy var liveOpenMaterial = UnlitMaterial(color: .white)
    private lazy var liveEdgeMaterial = UnlitMaterial(color: LidarMesh.scanColour)
    private lazy var liveWallMaterial: UnlitMaterial = {
        var m = UnlitMaterial(color: LidarMesh.scanColour)
        m.blending = .transparent(opacity: .init(scale: 0.42))
        return m
    }()
    private lazy var liveFloorMaterial: UnlitMaterial = {
        var m = UnlitMaterial(color: LidarMesh.scanColour)
        m.blending = .transparent(opacity: .init(scale: 0.22))
        return m
    }()
    /// What the saved outline was drawn from (rooms, axes), so it is redrawn only when that changes.
    private var savedDrawn: (rooms: Int, axes: Int) = (-1, -1)
    /// The light green over scanned surfaces (it used to follow the view and was redrawn every second).
    private lazy var fillMaterial: UnlitMaterial = {
        var m = UnlitMaterial(color: LidarMesh.scanColour)
        m.blending = .transparent(opacity: .init(scale: LidarMesh.fillOpacity))
        return m
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        arView = ARView(frame: view.bounds, cameraMode: .ar, automaticallyConfigureSession: false)
        arView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        arView.environment.background = .cameraFeed()
        arView.renderOptions.formUnion([.disableMotionBlur, .disableDepthOfField, .disablePersonOcclusion])
        // Bind the one session before the view is on screen so ARView never starts its own.
        arView.session = arSession
        arView.scene.addAnchor(meshRoot)
        view.addSubview(arView)
        coverView.frame = view.bounds
        coverView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.isHidden = true
        coverView.isUserInteractionEnabled = false
        view.addSubview(coverView)
        labeller.overlay.frame = view.bounds
        labeller.overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(labeller.overlay)
        labeller.overlay.onTap = { [weak self] id in self?.tappedLabel(id) }
        labeller.onAI = { [weak self] c in
            guard let self, self.running else { return false }
            let kept = ScanCorrections.recordAI(c, into: &self.session.corrections)
            if kept { self.redrawLabels() }
            return kept
        }
        roomSession.delegate = self

        session.onComplete = { [weak self] in self?.complete() }
        session.onResume = { [weak self] in self?.resume() }
        session.onCancel = { [weak self] in self?.cancel() }
        session.onPause = { [weak self] message in self?.pauseByUser(message) }
        session.onNewPart = { [weak self] in self?.startNewPart() }
        session.onContinueHere = { [weak self] in self?.continueFromHere() }
        session.onFinishFloor = { [weak self] in self?.finishFloor() }
        session.onStartNextFloor = { [weak self] in self?.startNextFloor() }
        session.onSayInside = { [weak self] in self?.sayInside() }
        session.onFloorAnswer = { [weak self] yes in self?.answerFloor(yes) }
        session.onFloorPick = { [weak self] answer in self?.pickFloor(answer) }
        session.onStepFloor = { [weak self] up in self?.stepFloor(up: up) }
        session.onLevel = { [weak self] by in self?.beginLevelChange(by) }
        session.onArrived = { [weak self] in self?.arrivedOnLevel() }
        session.onOutdoorStart = { [weak self] mode in self?.startOutdoor(mode) }
        session.onOutdoorCorner = { [weak self] in self?.addOutdoorCorner() }
        session.onOutdoorFinish = { [weak self] kind in self?.finishOutdoor(kind) }
        session.onShowLevel = { [weak self] level in self?.showLevel(level) }
        session.onMarkLabel = { [weak self] id, label in self?.labelMark(id, label) }
        session.onMarkRemove = { [weak self] id in self?.removeMark(id) }
        session.onCorrect = { [weak self] thing, label, source, beyond in self?.correct(thing, label, source: source, beyond: beyond) }
        session.onLiveQuestionGone = { [weak self] in self?.redrawLabels() }
        session.onOutdoorAnswer = { [weak self] q, answer in self?.answerOutdoor(q, answer) }
        session.onOutdoorLeftover = { [weak self] q, answer in self?.answerOutdoorLeftover(q, answer) }
        outdoorAI.videoTime = { [weak self] in self?.session.video.currentTime ?? 0 }
        outdoorAI.onSeen = { [weak self] kind in
            guard let self, !self.session.outdoorSeen.contains(kind) else { return }
            self.session.outdoorSeen.insert(kind)
        }
        session.onRenameLevel = { [weak self] level, name in
            self?.tracker.customNames[level] = name
            self?.publishLevels()
        }
        session.onMergeLevel = { [weak self] level, other in
            guard let self else { return }
            self.tracker.merge(level, into: other)
            self.floorLoop.forget(level: level)
            // What was already scanned on that floor goes with it.
            for i in self.partLevels.indices where self.partLevels[i] == level { self.partLevels[i] = other }
            self.levelFloors[level] = nil
            if self.session.level == level { self.session.level = other }
            if self.session.mapLevel == level { self.showLevel(other) }
            self.publishLevels()
        }
        session.onDamageResolved = { [weak self] in
            guard let self else { return }
            if let spot = self.damageSpot { self.damageSpots.append(spot) }
            self.damageSpot = nil
        }
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(heldOnView(_:)))
        hold.minimumPressDuration = 0.4
        arView.addGestureRecognizer(hold)
        // Tap anything to say what it is. Only taps that reach the camera view: buttons, pills, cards and
        // label chips on top take their own. A hold is still a hold.
        let tap = UITapGestureRecognizer(target: self, action: #selector(tappedOnView(_:)))
        tap.require(toFail: hold)
        arView.addGestureRecognizer(tap)
        session.onTapAnswer = { [weak self] ask, answer in self?.answerTap(ask, answer) }
        session.onTapSomethingElse = { [weak self] ask in self?.tapSomethingElse(ask) }
        session.onNameMiddle = { [weak self] in self?.nameMiddle() }
        session.place.start()
        // After a pause the camera must find its place again, so new rooms land where they belong.
        // Without this ARKit starts fresh axes and the next stretch would be laid crooked over the first.
        if arSession.delegate == nil { arSession.delegate = self }

        let center = NotificationCenter.default
        // Pulling down Control Centre (to turn the brightness up) or a notification banner only makes the
        // app inactive: the camera keeps running, so the scan carries on and is just saved. It pauses only
        // when the app really goes to the background.
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.saveNow()
        })
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.pauseForBackground()
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.returnFromBackground()
        })
        observers.append(center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.noteHeat()
        })
        // A call or Siri, even as a banner: pause and save on the path that keeps the camera's place.
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
            guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            self?.pauseByUser("A call or Siri interrupted the scan, so it paused and saved. Carry on when you're ready.")
        })
        observers.append(center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            self?.saveNow()
        })
        if Self.resumeSavedScanNext {
            Self.resumeSavedScanNext = false
            restoreSavedScan()
        }
        // "Add to this scan": the camera starts with the home's saved map and looks for its place (20 s).
        if let map = Self.homeMapNext {
            Self.homeMapNext = nil
            savedWorldMap = map
            arWasStopped = true
            homeMapMode = true
            session.homeFound = false
        }
        noteHeat()
        // The heat log and the autosave run on their own clock, so they keep going whatever RoomPlan does.
        heatTimer = Timer.scheduledTimer(withTimeInterval: ThermalPolicy.heatLogEvery, repeats: true) { [weak self] _ in
            self?.heatTick()
        }
    }

    /// Every 10 s: a line in the heat log, and the rooms and the camera's map to disk if 20 s have passed.
    private func heatTick() {
        guard !cancelled, scanStartedAt != nil, !completing, running || pausedAwake else { return }
        logHeat(session.heatLevel.name, "")
        if running, !completing, CACurrentMediaTime() - lastCheckpoint >= ThermalPolicy.autosaveEvery {
            lastCheckpoint = CACurrentMediaTime()
            checkpoint()
            keepWorldMap()
        }
    }

    /// Writes every room so far (and the one being scanned, if given), with the parts, the heat log
    /// and where the phone is, so a scan can be carried on after the app closes.
    private func checkpoint(adding live: CapturedRoom? = nil) {
        var list = rooms
        var parts = roomParts
        if let live {
            list.append(live)
            parts.append(part)
        }
        Self.saveCheckpoint(list, parts: parts, levels: partLevels, axes: partAxes, heat: thermalLog, pose: lastGoodPose,
                            floors: floorsSaved(), corrections: session.corrections,
                            seenAt: Dictionary(uniqueKeysWithValues: seenAt.map { ($0.key.uuidString, $0.value) }))
    }

    /// The floors as they stand, for the safety copy: the tracker, each floor's pin and height, and
    /// the floors already finished at their pin.
    private func floorsSaved() -> ScanFloorsSaved {
        ScanFloorsSaved(tracker: tracker.saved, pins: floorStarts.starts, floorYs: levelFloors.mapValues { Double($0) },
                        finished: Array(floorLoop.closed))
    }

    /// Puts the floors back as they were when the app closed. With the camera's saved map the scan
    /// carries on in the same axes, so pins and floor heights come back as they were; without it the
    /// floor heights are moved to the phone's first reading, keeping their order and spacing.
    private func restoreFloors(_ saved: ScanFloorsSaved, sameAxes: Bool) {
        tracker = FloorTracker(restoring: saved.tracker)
        floorLoop.restore(closed: saved.finished, at: CACurrentMediaTime())
        if sameAxes {
            floorStarts.restore(saved.pins)
            for (level, y) in saved.floorYs { levelFloors[level] = Float(y) }
        } else {
            rebaseFloors = true
        }
        session.level = tracker.current
        session.mapLevel = tracker.current
        session.map.floorY = levelFloors[tracker.current].map { CGFloat($0) }
        publishLevels()
        session.levelName = tracker.name(tracker.current)
        levelLog.append("carried on after the app closed: on \(tracker.name(tracker.current)), \(tracker.levels.count) floor\(tracker.levels.count == 1 ? "" : "s")")
    }

    /// The scan carried on in new axes: the floor heights follow the phone's first reading.
    private var rebaseFloors = false

    /// Carries on the scan saved when the app closed: every saved room comes back, on the small map
    /// too, and the camera starts with its saved map so it can find where it was. If it can't within
    /// 20 s, what follows is a new part, fitted to the rest when the plan is built.
    private func restoreSavedScan() {
        guard let data = try? Data(contentsOf: Self.checkpointURL),
              let saved = try? JSONDecoder().decode([CapturedRoom].self, from: data), !saved.isEmpty else { return }
        let side = Self.checkpointSide()
        let state = ScanResume.restore(rooms: saved.count, parts: side?.parts ?? [], levels: side?.levels ?? [], axes: side?.axes)
        rooms = saved
        session.savedRooms = saved.count
        roomParts = state.roomParts
        partLevels = state.partLevels
        partAxes = state.partAxes
        part = state.part
        axes = state.axes
        var walls: [ScanMap.Wall] = []
        for i in state.onMap {
            walls.append(contentsOf: Self.segments(of: saved[i].walls))
            earlierSpots.append(contentsOf: Self.stretchFacts(saved[i], frame: nil).objects)
        }
        earlierSegments = walls
        session.map.walls = walls
        session.map.loose = Self.loosePoints(in: walls)
        thermalLog = side?.heat ?? []
        lastGoodPose = side?.pose
        // What the user corrected before the app closed still holds, and when things were seen.
        session.corrections = side?.corrections ?? []
        for (key, value) in side?.seenAt ?? [:] {
            if let id = UUID(uuidString: key), value.count == 2 { seenAt[id] = value }
        }
        // Nothing saved is cleared when this scan starts writing.
        keepSafetyCopy = true
        session.video.keepEarlierVideo()
        if let map = Self.savedWorldMapFromDisk() {
            savedWorldMap = map
            arWasStopped = true
        }
        if let floors = side?.floors { restoreFloors(floors, sameAxes: savedWorldMap != nil) }
        if savedWorldMap == nil {
            // No camera map: carry on as a new part straight away, with the old walls carried onto the
            // map when it is known where the phone stopped.
            breakOnNextStart = true
            carryOnNextStart = lastGoodPose != nil
        }
        logHeat(session.heatLevel.name, "carried on a saved scan: \(saved.count) rooms kept" + (savedWorldMap == nil ? ", no camera map" : ""))
        showSavedTick(saved.count == 1 ? "1 room kept" : "\(saved.count) rooms kept")
    }

    // MARK: ARSessionDelegate

    func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }

    /// Another app took the camera (a FaceTime call, split screen): the same as going to the background.
    func sessionWasInterrupted(_ session: ARSession) {
        pauseForBackground()
    }

    func sessionInterruptionEnded(_ session: ARSession) {
        returnFromBackground()
    }

    /// Low on memory: every room so far goes to disk now.
    private func saveNow() {
        guard running, !cancelled else { return }
        checkpoint()
        keepWorldMap()
    }

    // MARK: Heat

    /// The heat ladder. Nominal and fair: nothing changes. Serious: quietly does less (stills, the
    /// wireframe every 3 s, a dimmer screen). Critical only: pause and save, keeping the camera's place,
    /// and offer Resume as soon as the phone is below critical.
    private func noteHeat() {
        let level = Self.heatLevel(ProcessInfo.processInfo.thermalState)
        let changed = level != session.heatLevel || thermalLog.isEmpty
        let cooled = session.heatPaused && level < .critical && session.heatLevel >= .critical
        session.heatLevel = level
        session.heat = level == .critical ? .hot : .fine
        let rules = ThermalPolicy.settings(level, inspection: session.video.isForInspection)
        session.heatLine = rules.line
        meshEvery = rules.meshEvery
        wireEvery = rules.wireEvery
        liveEvery = rules.labelEvery
        labeller.every = rules.labelEvery
        session.video.setFrameRate(rules.videoFPS)
        ScreenCare.dim((rules.dimScreen && running && !completing) || pausedAwake)
        let low = !rules.wireframe
        if low != lowPower {
            lowPower = low
            if low { clearMesh() }
        }
        var action = ""
        if rules.autoPause, running, !completing {
            thermalPauses += 1
            action = "paused and saved"
            session.heatPaused = true
            pauseByUser(rules.line ?? ThermalPolicy.criticalLine)
        }
        if cooled {
            action = "below critical: resume offered"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        // Heat never cuts the room or restarts the camera; a safety copy is written instead.
        if changed, level >= .fair, running, !completing { saveNow() }
        if changed { logHeat(level.name, action) }
    }

    nonisolated static func heatLevel(_ state: ProcessInfo.ThermalState) -> HeatLevel {
        switch state {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .serious
        }
    }

    /// A line in the heat log: the phone's thermal state, what the scan is running, and what was done.
    private func logHeat(_ state: String, _ action: String) {
        let t = scanStartedAt.map { Date().timeIntervalSince($0) } ?? 0
        let entry = HeatLogEntry(t: Int(t), state: state, running: workloadNow(), action: action.isEmpty ? nil : action)
        HeatLogEntry.append(entry, to: &thermalLog)
    }

    /// What is running now, in one line: the camera format, video, wireframe and mesh grid.
    private func workloadNow() -> String {
        guard running || completing else { return "paused: camera tracking only, nothing drawn or recorded; " + cameraFormatName }
        if roomResting { return "room scanner resting (finding place or between floors); " + cameraFormatName }
        let rules = ThermalPolicy.settings(session.heatLevel, inspection: session.video.isForInspection)
        return ThermalPolicy.workload(rules, cameraFormat: cameraFormatName) + "; recorder: " + session.video.mode
    }

    private var cameraFormatName: String {
        guard let f = arSession.configuration?.videoFormat else { return "camera off" }
        return "\(Int(f.imageResolution.width))x\(Int(f.imageResolution.height))@\(f.framesPerSecond)"
    }

    /// The camera format for the floor-plan scan: the smallest 30 fps picture RoomPlan can use. Nil
    /// keeps ARKit's default.
    nonisolated static let scanVideoFormat: ARConfiguration.VideoFormat? = {
        let all = ARWorldTrackingConfiguration.supportedVideoFormats.filter {
            $0.captureDevicePosition == .back && $0.captureDeviceType == .builtInWideAngleCamera
        }
        func plain(_ f: ARConfiguration.VideoFormat) -> CameraFormat {
            CameraFormat(width: Int(f.imageResolution.width), height: Int(f.imageResolution.height), fps: f.framesPerSecond)
        }
        let base = ARWorldTrackingConfiguration().videoFormat
        guard let i = CameraFormat.scanPick(all.map(plain), defaultFormat: plain(base)) else { return nil }
        return all[i]
    }()

    nonisolated static func sameFormat(_ a: ARConfiguration.VideoFormat, _ b: ARConfiguration.VideoFormat) -> Bool {
        a.imageResolution == b.imageResolution && a.framesPerSecond == b.framesPerSecond
    }

    /// Stops the camera and RoomPlan and keeps everything scanned so far. Resuming carries on in the
    /// same place once the camera recognises somewhere it has already seen.
    private func pauseByUser(_ message: String) {
        guard running, !completing else { return }
        scanningSince = nil
        if !session.heatPaused { logHeat(session.heatLevel.name, "paused: " + message) }
        interrupted = false
        running = false
        stopDisplayLink()
        session.video.pause()
        clearMesh()
        finishOutdoor(nil)
        // What the camera sees now, and its map, before anything stops.
        noteLastView()
        keepWorldMap()
        // Everything so far to disk now; the stretch being ended follows in didEndWith.
        checkpoint()
        if roomResting {
            roomResting = false
            session.betweenFloors = false
            clearLost()
            restAR()
        } else {
            // didEndWith follows and writes this stretch, with every earlier one, to disk. The camera
            // keeps tracking (lightly) so a resume carries on in the same place without searching.
            // The camera is never stopped or reset here.
            stopRoom(pauseAR: false)
            restAR()
        }
        // The screen stays on (dimmed) while paused: a locked screen would stop the camera and lose its place.
        // (Not when the battery is nearly flat: then the screen may sleep, and the resume finds its place.)
        pausedAwake = true
        UIApplication.shared.isIdleTimerDisabled = !lowBatteryPaused
        ScreenCare.dim(true)
        Task { @MainActor in
            self.session.phase = .paused(message)
            self.session.coach = CoachCopy.relocalize
        }
    }

    /// While paused the camera keeps tracking with nothing else running: no mesh, no plane search.
    /// It costs little and means the resume never has to find its place again.
    private func restAR() {
        let light = ARWorldTrackingConfiguration()
        light.planeDetection = []
        if let format = Self.scanVideoFormat { light.videoFormat = format }
        arSession.run(light, options: [])
    }

    /// Keeps the camera's map of the place, whatever its state: a partial map is better than none.
    /// Kept in memory and written to disk beside the rooms, so a scan carried on after the app closed
    /// can find its place too.
    private func keepWorldMap() {
        arSession.getCurrentWorldMap { [weak self] map, _ in
            guard let map else { return }
            Self.saveWorldMap(map)
            DispatchQueue.main.async { self?.savedWorldMap = map }
        }
    }

    /// Holds the camera's last good picture over the screen while the camera restarts. Comes off by
    /// itself once a new, non-black picture arrives with the camera tracking (at most a few seconds).
    private func coverCamera() {
        guard coveredAt == nil else { return }
        var picture: UIImage?
        if let frame = arSession.currentFrame, !ScanVideoRecorder.isBlack(frame.capturedImage) {
            coverStamp = frame.timestamp
            picture = smallPicture(frame.capturedImage)
        } else {
            coverStamp = arSession.currentFrame?.timestamp ?? 0
            picture = lastGoodPicture ?? session.lastView
        }
        guard let picture else { return }
        coverView.layer.removeAllAnimations()
        coverView.image = picture
        coverView.alpha = 1
        coverView.isHidden = false
        coveredAt = CACurrentMediaTime()
        coverSaid = false
        coverTimer?.invalidate()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkCover() }
        }
        RunLoop.main.add(timer, forMode: .common)
        coverTimer = timer
    }

    /// For a few seconds after a quiet cut or restart the picture is looked at 30 times a second (the scan's own
    /// ticks stop while the room scanner restarts): should the camera give a black frame, the last good picture covers
    /// it at once. Nothing is covered otherwise, and nothing is said.
    private func watchQuietly(seconds: Double) {
        blackGuardUntil = CACurrentMediaTime() + seconds
        guard blackGuard == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkQuietly() }
        }
        RunLoop.main.add(timer, forMode: .common)
        blackGuard = timer
    }

    private func checkQuietly() {
        if CACurrentMediaTime() > blackGuardUntil || cancelled {
            blackGuard?.invalidate()
            blackGuard = nil
            return
        }
        guard coveredAt == nil, lastGoodPicture != nil, let frame = arSession.currentFrame else { return }
        if ScanVideoRecorder.isBlack(frame.capturedImage) { coverCamera() }
    }

    private func smallPicture(_ buffer: CVPixelBuffer) -> UIImage? {
        let image = CIImage(cvPixelBuffer: buffer).oriented(.right)
        let scale = 480 / max(image.extent.width, 1)
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = coverContext.createCGImage(small, from: small.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// While scanning: a black picture from the camera (it restarted under us) is covered at once with the
    /// last good one, kept small every couple of seconds (less often when warm).
    private func watchForBlack(_ frame: ARFrame, tracking: Bool, now: CFTimeInterval) {
        let black = ScanVideoRecorder.isBlack(frame.capturedImage)
        if black {
            // A room that is really dark is shown as it is: only a picture that has just gone black is covered.
            let since = blackSince ?? now
            blackSince = since
            if coveredAt == nil, lastGoodPicture != nil, now - since < 1 { coverCamera() }
            return
        }
        blackSince = nil
        let every = session.heatLevel >= .serious ? 6.0 : 2.0
        if tracking, coveredAt == nil, now - lastGoodAt >= every {
            lastGoodAt = now
            lastGoodPicture = smallPicture(frame.capturedImage)
        }
    }

    private func checkCover() {
        guard let since = coveredAt else { return }
        let now = CACurrentMediaTime()
        var back = false
        if let frame = arSession.currentFrame, frame.timestamp > coverStamp + 0.05, !ScanVideoRecorder.isBlack(frame.capturedImage) {
            if case .normal = frame.camera.trackingState { back = true }
            // Finding its place after a resume: the live picture is better than a still one.
            if case .limited(let why) = frame.camera.trackingState, case .relocalizing = why, now - since > 1.5 { back = true }
        }
        if !back, !coverSaid, now - since > 0.8, now >= quietCoverUntil {
            coverSaid = true
            if session.coach.isEmpty || session.coach == CoachCopy.relocalize { session.coach = Self.holdStillLine }
        }
        // Never held for long: past a few seconds the live picture and its own card say what is going on.
        // Held at least a third of a second, so a camera restarting just after the cover can't flash black.
        if (back && now - since > 0.35) || now - since > 5 || cancelled { uncoverCamera() }
    }

    private func uncoverCamera() {
        coverTimer?.invalidate()
        coverTimer = nil
        coveredAt = nil
        if session.coach == Self.holdStillLine { session.coach = "" }
        UIView.animate(withDuration: 0.2, animations: { self.coverView.alpha = 0 }, completion: { _ in
            if self.coveredAt == nil { self.coverView.isHidden = true }
        })
    }

    /// The camera's picture just before a pause, upright and small.
    private func noteLastView() {
        guard let buffer = arSession.currentFrame?.capturedImage else { return }
        let image = CIImage(cvPixelBuffer: buffer).oriented(.right)
        let scale = 640 / max(image.extent.width, 1)
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = CIContext().createCGImage(small, from: small.extent) else { return }
        let picture = UIImage(cgImage: cg)
        Task { @MainActor in self.session.lastView = picture }
    }

    /// The camera could not find its place. Carry on with fresh axes; the plan builder fits this part
    /// back by the walls it shares with the rest, or keeps it apart for the user to line up.
    private func startNewPart() {
        breakOnNextStart = true
        carryOnNextStart = true
        session.findingPlace = false
        session.placeLost = false
        findingSince = nil
        if roomResting {
            // The room scanner has already stopped and saved its stretch: start the new part directly.
            roomResting = false
            running = false
            stopDisplayLink()
            clearLost()
            keepSafetyCopy = true
            resume()
        } else if running {
            restartAfterEnd = true
            running = false
            stopDisplayLink()
            session.video.pause()
            stopRoom(pauseAR: false)
        } else {
            resume()
        }
    }

    /// Stops the room scanner, noting which part the stretch it hands back belongs to. `keepDrawn`: a quiet room cut
    /// leaves the walls drawn over the camera until the next capture draws its own, so nothing blinks.
    private func stopRoom(pauseAR: Bool, keepDrawn: Bool = false) {
        // The room's capture ends: its walls are drawn from now on in the saved rooms' outline.
        if !keepDrawn { clearLiveWalls() }
        endingParts.append(part)
        endingOutdoor.append(stretchOutdoor)
        roomSession.stop(pauseARSession: pauseAR)
    }

    // MARK: Lost place

    private func clearLost() {
        lostSince = nil
        if session.trackingLost { session.trackingLost = false }
        if session.canContinueFromHere { session.canContinueFromHere = false }
        if !session.lostReason.isEmpty { session.lostReason = "" }
    }

    /// Watches whether the camera knows where it is. Over a second and a half without: the room
    /// scanner is rested so nothing wrong is added, and the drawn mesh and pins are hidden. When the
    /// camera finds its place the scan carries on; if the barometer says the camera's idea of where
    /// it is can't be right, what follows is a new part.
    private func watchTracking(_ frame: ARFrame, now: CFTimeInterval) {
        var normal = false
        var starting = false
        var reason = ""
        switch frame.camera.trackingState {
        case .normal:
            normal = true
        case .limited(let why):
            switch why {
            case .initializing: starting = true
            case .excessiveMotion: reason = "Moving too fast. Hold still for a moment."
            case .insufficientFeatures: reason = "This wall is too plain or dark. Step back so the floor and furniture are in view."
            case .relocalizing: reason = ""
            @unknown default: reason = ""
            }
        case .notAvailable:
            reason = ""
        }
        if normal {
            if roomResting, !session.betweenFloors, lostSince != nil {
                let here = frame.camera.transform.columns.3
                let verdict = fusion.feed(ar: Double(here.y) - 1.4, tracking: true, baro: baro, time: now)
                var fresh = false
                if case .disagree = verdict { fresh = true }
                clearLost()
                restartRoom(newAxes: fresh)
                return
            }
            if lostSince != nil || session.trackingLost { clearLost() }
            return
        }
        lastTrackingProblem = now
        // The first moments of a stretch, while the camera gets going, are not a loss.
        if starting, !roomResting, now - stretchBegan < 4 { return }
        if session.betweenFloors { return }
        if lostSince == nil {
            lostSince = now
            _ = fusion.feed(ar: 0, tracking: false, baro: baro, time: now)
        }
        guard let since = lostSince else { return }
        // On the stairs, just after a new floor, or relocalising: nothing more is drawn after 0.4 s, so a camera
        // that lost its place there can't add a turned copy of the rooms (F8, C3). Moving fast or a plain wall: 2.5 s
        // (each rest is a pause and a new piece of wall). Elsewhere 1.5 s, as before (`TrackingRest`).
        var why = TrackingRest.Why.other
        if case .limited(let limited) = frame.camera.trackingState {
            switch limited {
            case .relocalizing: why = .relocalizing
            case .excessiveMotion, .insufficientFeatures: why = .motionOrPlainWall
            default: break
            }
        }
        let fragile = session.climbing || now - levelChangedAt < 20
        if now - since > TrackingRest.seconds(why, fragile: fragile), !roomResting, !completing {
            restRoom()
            session.trackingLost = true
        }
        if roomResting {
            if session.lostReason != reason, !reason.isEmpty { session.lostReason = reason }
            if now - since > 6, !session.canContinueFromHere { session.canContinueFromHere = true }
        }
    }

    /// Stops the room scanner (its stretch is saved) and hides what is drawn over the camera. The
    /// camera keeps running so it can find its place.
    private func restRoom() {
        guard running, !roomResting else { return }
        roomResting = true
        clearMesh()
        for pin in markPins.values { pin.isHidden = true }
        if session.outdoorMode != nil { finishOutdoor(nil) }
        // The video carries on (the walk up the stairs is in it, with no skip); only the room scanner rests.
        stopRoom(pauseAR: false)
    }

    /// Decides the floor from the fused height right now, without waiting for it to settle.
    private func settleLevelNow() {
        guard let h = fusion.expected(baro: baro) ?? fusion.height else { return }
        guard let event = tracker.jump(toHeight: h) else { return }
        switch event {
        case .newLevel(let level), .backOn(let level):
            session.climbing = false
            levelChangedAt = CACurrentMediaTime()
            stairPath = []
            session.level = level
            session.mapLevel = level
            publishLevels()
            session.levelName = tracker.name(level)
            // Only this floor's walls on the map: the others are kept, just not shown.
            if levelFloors[level] == nil, let h = tracker.heights[level] { levelFloors[level] = Float(h) }
            session.map.floorY = levelFloors[level].map { CGFloat($0) }
        case .stairs:
            break
        }
    }

    /// Starts the room scanner again after a rest: in the same axes when the camera found its place,
    /// in fresh ones when it did not.
    private func restartRoom(newAxes: Bool) {
        settleLevelNow()
        roomResting = false
        if newAxes {
            breakOnNextStart = true
        } else if session.level != (part < partLevels.count ? partLevels[part] : 0) {
            levelCutOnNextStart = true
        }
        running = false
        stopDisplayLink()
        keepSafetyCopy = true
        start()
    }

    /// "Continue from here": the camera never found its place. What is scanned next is a new part
    /// with its own axes, on the floor the barometer says, lined up when the plan is built.
    private func continueFromHere() {
        guard roomResting else { return }
        clearLost()
        carryOnNextStart = true
        restartRoom(newAxes: true)
    }

    /// "Finish this floor": saves the stretch and rests the scanner while the phone is carried upstairs.
    private func finishFloor() {
        guard running, !completing, !session.betweenFloors else { return }
        if !roomResting { restRoom() }
        clearLost()
        session.betweenFloors = true
        checkpoint()
    }

    /// "Start next floor": a new part on a new floor. The barometer says whether that is up or down
    /// (or the same floor); with no barometer it is taken to be the floor above.
    private func startNextFloor() {
        guard session.betweenFloors else { return }
        session.betweenFloors = false
        levelChangedAt = CACurrentMediaTime()
        let before = session.level
        if baro != nil {
            settleLevelNow()
        }
        if session.level == before, baro == nil {
            let level = tracker.startFloor()
            fusion.assumed = tracker.heights[level]
            session.level = level
            session.mapLevel = level
            // Its floor height on the map is taken from the camera at the first steady reading.
            levelFloors[level] = nil
            session.map.floorY = nil
            publishLevels()
            session.levelName = tracker.name(level)
        }
        if session.level != before { session.stairsMarked = true }
        // The floor is confirmed here: its own start is taken from the first steady point from now.
        floorStarts.reset(level: session.level)
        session.backAtFloorStart = false
        session.awayFromFloorStart = false
        roomResting = false
        // The camera kept running while the phone was carried up: same session, same axes, every
        // earlier floor kept (the map shows only this floor). Only a camera that lost its place starts
        // new axes, and its walls are carried onto the map.
        if session.trackingLost {
            breakOnNextStart = true
            carryOnNextStart = lastGoodPose != nil
        } else {
            levelCutOnNextStart = true
        }
        running = false
        stopDisplayLink()
        keepSafetyCopy = true
        start()
    }

    /// "I'm inside": stops the yard recording and stops guessing outside on this floor.
    private func sayInside() {
        saidInside = true
        yard.blocked = true
        if session.outside { session.outside = false }
        yard.forgetOutside()
        // Not outside after all (maybe a view through a window): what the app named on it comes off again.
        session.outdoorQuestion = nil
        for s in outdoorAI.forgetVisit() {
            yard.unmark(s.id)
            if let mark = sightingMarks.removeValue(forKey: s.id) { removeMark(mark) }
        }
    }

    /// A new floor was reached with the room scanner running: the stretch is cut so each part of the
    /// scan is one floor. The axes stay the same.
    private func cutForLevel() {
        guard running, !roomResting, !completing, CACurrentMediaTime() - stretchBegan > 2 else { return }
        levelCutOnNextStart = true
        restartAfterEnd = true
        running = false
        stopDisplayLink()
        // The video is not paused for a cut: the next room starts within a second, and a pause there is a skip.
        coverCamera()
        stopRoom(pauseAR: false)
    }

    /// Room by room: the capture is saved and the next one starts at once, on the same camera
    /// session and axes. Nothing changes on screen but a small "Room 4 saved": the camera's picture is never
    /// covered or held still for it (the camera itself keeps running), and nothing asks the user to hold still.
    /// A black picture, if the camera ever gives one, is still covered with the last good one (`watchForBlack`).
    private func cutForRoom(_ why: StretchWatch.Cut, waited: Double? = nil) {
        guard running, !roomResting, !completing, CACurrentMediaTime() - stretchBegan > 2 else { return }
        var entry: [String: Any] = ["t": Int(scanStartedAt.map { Date().timeIntervalSince($0) } ?? 0), "why": "\(why)"]
        // How long a long or big capture waited for a turn, a corner or a door before it was cut.
        if let waited = waited { entry["waited"] = Int(waited.rounded()) }
        roomCuts.append(entry)
        // One quiet tick per real room (walked out through a door). A capture saved because it ran long
        // or wide is the same room carrying on: nothing is shown.
        if why == .leftThroughDoor {
            roomsLeft += 1
            floorLoop.roomSaved(level: session.level)
            pendingTick = "Room \(roomsLeft) saved"
        } else {
            pendingTick = nil
        }
        quietRestart = true
        quietCoverUntil = CACurrentMediaTime() + 8
        watchQuietly(seconds: 8)
        keepSafetyCopy = true
        restartAfterEnd = true
        running = false
        stopDisplayLink()
        stopRoom(pauseAR: false, keepDrawn: true)
    }
    private var roomCuts: [[String: Any]] = []
    /// Keeps automatic cuts at least a minute apart and never twice in one room.
    private var cutGate = CutGate()
    /// The one quiet line to show when the room that was just cut has been saved, if any.
    private var pendingTick: String?
    /// Rooms walked out of through a door: what the "Room 4 saved" tick counts.
    private var roomsLeft = 0
    private var lastErrorTick: CFTimeInterval = -1000

    /// Whether this room's capture should end now (out through a door, long, big, or the phone warm).
    private func watchStretch(_ frame: ARFrame, now: CFTimeInterval) {
        guard !completing, !session.betweenFloors, !session.climbing, session.outdoorMode == nil, session.labelling == nil else { return }
        let c = frame.camera.transform.columns.3
        let seconds = now - stretchBegan
        let camera = Point2(Double(c.x), Double(c.z))
        // The phone's heading, only while it looks roughly level (pointed at the floor or ceiling it means little).
        let ahead = Point2(Double(-frame.camera.transform.columns.2.x), Double(-frame.camera.transform.columns.2.z))
        let heading = ahead.length > 0.35 ? atan2(ahead.y, ahead.x) * 180 / Double.pi : nil
        let turned = turnWatch.note(heading: heading, now: now)
        let moment = CutMoment(turned: turned, atCorner: CutMoment.atCorner(camera, corners: roomCorners))
        let cut = stretchWatch.check(camera: camera, doors: doorCentres, room: roomBox, seconds: seconds, moment: moment)
        guard cut != .keepGoing else { return }
        // Never within a minute of the last cut, and never twice in the same room.
        guard cutGate.allows(now: now, room: roomBox, camera: camera) else { return }
        cutGate.record(now: now, room: roomBox)
        let waited = (cut == .long || cut == .big) ? stretchWatch.dueSince.map { seconds - $0 } : nil
        cutForRoom(cut, waited: waited)
    }

    /// "Room 4 saved", briefly.
    private func showSavedTick(_ line: String) {
        session.savedTick = line
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if self?.session.savedTick == line { self?.session.savedTick = nil }
        }
    }

    // MARK: Levels

    private var phonePosition: SIMD3<Float>? {
        guard let t = arSession.currentFrame?.camera.transform else { return nil }
        return SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
    }

    private func beginLevelChange(_ by: Int) {
        guard by != 0 else { return }
        if levelFloors[session.level] == nil, let p = phonePosition { levelFloors[session.level] = p.y - 1.4 }
        stairPath = phonePosition.map { [$0] } ?? []
        pendingLevelStep = by
        session.climbing = true
    }

    private var pendingLevelStep = 0

    private func arrivedOnLevel() {
        guard session.climbing else { return }
        session.climbing = false
        levelChangedAt = CACurrentMediaTime()
        let from = session.level
        let to = from + pendingLevelStep
        if let p = phonePosition {
            stairPath.append(p)
            levelFloors[to] = p.y - 1.4
        }
        if axes == 0, stairPath.count >= 2 { stairPaths.append((stairPath, min(from, to))) }
        stairPath = []
        session.level = to
        session.mapLevel = to
        session.levelCount = max(session.levelCount, levelFloors.count)
        session.stairsMarked = true
        session.map.floorY = levelFloors[to].map { CGFloat($0) }
    }

    private func showLevel(_ level: Int) {
        session.mapLevel = level
        session.map.floorY = levelFloors[level].map { CGFloat($0) }
    }

    // MARK: Floor tracking

    /// Mirrors the tracker's waiting suggestion onto the scan screen.
    private func showFloorQuestion(now: CFTimeInterval) {
        guard let pending = tracker.pending else {
            if session.floorQuestion != nil {
                session.floorQuestion = nil
                session.floorQuestionFolded = false
            }
            questionAt = 0
            return
        }
        let text: String
        var isNew = true
        switch pending {
        case .newLevel(let level, let height):
            let from = tracker.heights[session.level] ?? 0
            // The camera's climb and the barometer agree it is another floor: no question is asked.
            if let b = baro, let b0 = levelBaro[session.level],
               FloorTracker.barometerConfirms(heightChange: height - from, barometerChange: b - b0) {
                levelLog.append(String(format: "%.0fs new floor confirmed: height %+.1f m, barometer %+.1f m", now - stretchBegan, height - from, b - b0))
                answerFloor(true)
                return
            }
            let up = height > from
            session.floorQuestionUp = up
            text = up ? "Looks like you're upstairs. Start \(tracker.name(level))?"
                      : "Looks like you've gone downstairs. Start \(tracker.name(level))?"
        case .backOn(let level):
            text = "Back on the \(tracker.name(level))?"
            isNew = false
            if let there = tracker.heights[level], let here = tracker.heights[session.level] { session.floorQuestionUp = there > here }
        }
        if session.floorQuestion != text {
            session.floorQuestion = text
            session.floorQuestionIsNew = isNew
            session.floorQuestionFolded = false
            questionAt = now
            session.climbing = false
            session.levelName = tracker.name(session.level)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            levelLog.append(String(format: "%.0fs asked: %@", now - stretchBegan, text))
        } else if !session.floorQuestionFolded, now - questionAt > 20 {
            session.floorQuestionFolded = true
        }
    }

    /// Yes or No to the floor question.
    private func answerFloor(_ yes: Bool) {
        let now = CACurrentMediaTime()
        if yes, let event = tracker.accept(time: now) {
            levelLog.append(String(format: "%.0fs yes", now - stretchBegan))
            // Where the phone is now is the top (or foot) of the stairs: the link between the floors.
            if stairPath.isEmpty { stairPath = [lastHere] }
            followFloor(event, at: lastHere)
        } else {
            levelLog.append(String(format: "%.0fs no", now - stretchBegan))
            tracker.decline()
        }
        session.floorQuestion = nil
        session.floorQuestionFolded = false
        questionAt = 0
    }

    /// "Same floor (a few steps)", "Upstairs" or "Downstairs": a split level stays this floor; the other two
    /// take the floor the tracker found when it went that way, or the floor above or below when it didn't.
    private func pickFloor(_ answer: FloorQuestion.Answer) {
        let up = session.floorQuestionUp
        let isNew: Bool
        if case .newLevel? = tracker.pending { isNew = true } else { isNew = false }
        switch FloorQuestion.action(answer, suggestedUp: isNew ? up : nil, backUp: isNew ? nil : up) {
        case .stay:
            levelLog.append(String(format: "%.0fs same floor, a few steps", CACurrentMediaTime() - stretchBegan))
            answerFloor(false)
        case .accept:
            answerFloor(true)
        case .step(let goUp):
            tracker.decline()
            stepFloor(up: goUp)
        }
        session.floorQuestionUp = nil
    }

    /// "Next floor" / "Previous floor": the user says where they are, no climb needed.
    private func stepFloor(up: Bool) {
        let event = tracker.step(up: up)
        levelLog.append(String(format: "%.0fs %@ floor by hand", CACurrentMediaTime() - stretchBegan, up ? "next" : "previous"))
        session.floorQuestion = nil
        session.floorQuestionFolded = false
        if stairPath.isEmpty { stairPath = [lastHere] }
        followFloor(event, at: lastHere)
    }

    private func publishLevels() {
        session.knownLevels = tracker.levels.map { ScanSession.KnownLevel(id: $0, name: tracker.name($0)) }
        session.levelCount = max(1, tracker.levels.count)
        if !session.climbing { session.levelName = tracker.name(session.level) }
    }

    /// What the floor tracker noticed: a staircase, a new floor, or being back on one already scanned.
    private func followFloor(_ event: FloorTracker.Event, at here: SIMD3<Float>) {
        let stamp = String(format: "%.0fs", CACurrentMediaTime() - stretchBegan)
        switch event {
        case .stairs: levelLog.append("\(stamp) stairs from \(tracker.name(session.level))")
        case .newLevel(let level): levelLog.append(String(format: "%@ new level %@ at %.1f m", stamp, tracker.name(level), tracker.heights[level] ?? 0))
        case .backOn(let level): levelLog.append("\(stamp) on \(tracker.name(level))")
        }
        if levelLog.count > 200 { levelLog.removeFirst(levelLog.count - 200) }
        switch event {
        case .stairs:
            stairPath = [here]
            session.climbing = true
            session.levelName = "Stairs"
        case .newLevel(let level), .backOn(let level):
            let from = session.level
            session.climbing = false
            if level != from {
                stairPath.append(here)
                if let height = tracker.heights[level] { levelFloors[level] = Float(height) }
                if axes == 0, stairPath.count >= 2 { stairPaths.append((stairPath, min(from, level))) }
                session.level = level
                session.mapLevel = level
                session.stairsMarked = true
                session.map.floorY = levelFloors[level].map { CGFloat($0) }
                saidInside = false
                // Each part of the scan is one floor: what is scanned from here is tagged with this one.
                if level != (part < partLevels.count ? partLevels[part] : 0) {
                    if part < partLevels.count,
                       (CACurrentMediaTime() - stretchBegan <= 2 && !roomParts.contains(part)) || (questionAt > 0 && stretchBegan >= questionAt) {
                        // Only just begun: this part is the new floor.
                        partLevels[part] = level
                    } else {
                        cutForLevel()
                    }
                }
            }
            stairPath = []
            publishLevels()
            session.levelName = tracker.name(level)
            if level != from {
                session.floorDone = false
                session.walkBackFirst = false
            }
            if case .newLevel = event {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                // Started by itself: said in a banner with Undo, never asked first.
                showFloorBanner(.init(text: "Now scanning \(tracker.name(level))", level: level, from: from == level ? nil : from))
            } else if level != from {
                showFloorBanner(.init(text: "Back on the \(tracker.name(level))", level: level, from: nil))
            }
        }
    }

    /// Shows the floor banner for a few seconds (longer while it offers Undo).
    private func showFloorBanner(_ banner: ScanSession.FloorBanner) {
        session.floorBanner = banner
        let seconds: UInt64 = banner.from == nil ? 4 : 10
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            if self?.session.floorBanner == banner { self?.session.floorBanner = nil }
        }
    }

    // MARK: Marks

    @objc private func heldOnView(_ press: UILongPressGestureRecognizer) {
        guard press.state == .began else { return }
        dropMark(at: press.location(in: arView))
    }

    /// The point in the home under a point on the screen: on a surface the scan can see, or two metres out.
    private func worldPoint(under point: CGPoint) -> SIMD3<Float>? {
        if let hit = arView.raycast(from: point, allowing: .estimatedPlane, alignment: .any).first {
            let c = hit.worldTransform.columns.3
            return SIMD3<Float>(c.x, c.y, c.z)
        }
        if let ray = arView.ray(through: point) { return ray.origin + simd_normalize(ray.direction) * 2 }
        return nil
    }

    private func dropMark(at point: CGPoint) {
        guard running, session.outdoorMode == nil, session.labelling == nil, session.tapAsk == nil,
              let world = worldPoint(under: point), let id = makeMark(at: world, screen: point) else { return }
        session.labelling = id
        refreshMarkDots()
    }

    /// A mark at a point in the home, with its still and its pin: what holding on the camera drops, and what
    /// a tapped point becomes once named. Nil without a camera frame.
    private func makeMark(at world: SIMD3<Float>, screen point: CGPoint?, haptic: Bool = true) -> UUID? {
        guard let frame = arSession.currentFrame else { return nil }
        let id = UUID()
        let photo = ScanMarkFiles.save(frame.capturedImage, id: id)
        let mark = ScanMark(id: id, x: Double(world.x), y: Double(world.y), z: Double(world.z), level: session.level,
                            photo: photo, time: CACurrentMediaTime() - scanBegan, outside: session.outside ? true : nil)
        marks.append(mark)
        markParts[id] = part
        if let p = point { ScanMarkFiles.ripple(in: view, at: p) }
        if haptic { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        let pin = ScanMarkFiles.pin()
        view.addSubview(pin)
        markPins[id] = pin
        return id
    }

    // MARK: Tap anything to say what it is

    /// What the finger is on: something the room scanner tracks (its box along the ray through the finger),
    /// else the LiDAR mesh there. Opens the card; ignored while any card is open or outside the scan.
    @objc private func tappedOnView(_ tap: UITapGestureRecognizer) {
        guard tap.state == .ended else { return }
        _ = askAbout(tap.location(in: arView))
    }

    /// The + on the scan screen: what is in the middle of the camera gets the same card as a tap. Nothing
    /// there the scanner can see: a mark is dropped two metres out and named with the naming bar.
    private func nameMiddle() {
        let middle = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
        if !askAbout(middle) { dropMark(at: middle) }
    }

    /// "What's this?" for a point on the screen. False when the scan can't ask now or nothing is there.
    private func askAbout(_ point: CGPoint) -> Bool {
        guard running, session.phase == .scanning, session.outdoorMode == nil, session.outdoorQuestion == nil,
              session.tapAsk == nil, session.labelling == nil, session.correcting == nil, session.liveQuestion == nil,
              session.floorQuestion == nil || session.floorQuestionFolded, session.damagePrompt == nil, !session.floorDone,
              !session.trackingLost, !session.betweenFloors else { return false }
        var hit: TapHit?
        var current: String?
        if let ray = arView.ray(through: point), let thing = labeller.tapped(origin: ray.origin, direction: ray.direction) {
            hit = .thing(thing)
            current = labeller.currentName(thing, corrections: session.corrections, axes: axes)
        } else if let found = arView.raycast(from: point, allowing: .estimatedPlane, alignment: .any).first {
            let c = found.worldTransform.columns.3
            hit = .point(x: Double(c.x), y: Double(c.y), z: Double(c.z))
        }
        guard let landed = hit else { return false }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        // Upstairs, a wide door in an outside wall leads nowhere: most likely mirrored robe doors (MirrorRobes).
        var upstairs = false
        if let here = levelFloors[session.level], let lowest = levelFloors.values.min() { upstairs = here > lowest + 1.5 }
        var choices = TapName.choices(for: landed, room: labeller.facts, current: current, noWayOut: upstairs)
        // Outside, a bare point is something in the yard: the pool, the shed, the clothesline.
        if session.outside, case .point = landed { choices = TapChoices(choices: TapName.outsideChoices, guess: nil) }
        session.tapAsk = ScanSession.TapAsk(hit: landed, menu: TapName.menu(for: landed), choices: choices)
        return true
    }

    /// An answer on the tap card, stored the way a tapped label, a glass answer or a named mark is.
    private func answerTap(_ ask: ScanSession.TapAsk, _ answer: String) {
        session.tapAsk = nil
        let words = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        switch (ask.hit, TapName.stored(words, for: ask.hit)) {
        case (.thing(let thing), .label(let label)):
            correct(thing, label, source: "tap", beyond: nil)
        case (.thing(let thing), _):
            // Already right ("Wall" on a wall): settled, nothing stored.
            correct(thing, "", source: "tap", beyond: nil)
        case (.point(let x, let y, let z), _):
            guard let id = makeMark(at: SIMD3<Float>(Float(x), Float(y), Float(z)), screen: nil) else { return }
            labelMark(id, words)
        }
        session.confirm(words)
    }

    /// "Something else…" on a bare point: the mark is dropped there and named with the usual naming bar.
    private func tapSomethingElse(_ ask: ScanSession.TapAsk) {
        session.tapAsk = nil
        guard case .point(let x, let y, let z) = ask.hit,
              let id = makeMark(at: SIMD3<Float>(Float(x), Float(y), Float(z)), screen: nil) else { return }
        session.labelling = id
        refreshMarkDots()
    }

    private func labelMark(_ id: UUID, _ label: String) {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let i = marks.firstIndex(where: { $0.id == id }) else {
            removeMark(id)
            return
        }
        marks[i].label = name
        applyMarkLikeATap(i)
        markPins[id]?.text = "  \(name)  "
        markPins[id]?.sizeToFit()
        if session.labelling == id { session.labelling = nil }
        ScanMarkFiles.count(name)
        // Outside, the yard on the site plan hears about it too.
        if marks[i].outside == true { session.markYard(name) }
        refreshMarkDots()
    }

    private func removeMark(_ id: UUID) {
        if let mark = marks.first(where: { $0.id == id }) { ScanMarkFiles.remove(mark.photo) }
        marks.removeAll { $0.id == id }
        markParts[id] = nil
        markPins[id]?.removeFromSuperview()
        markPins[id] = nil
        if session.labelling == id { session.labelling = nil }
        refreshMarkDots()
    }

    private func refreshMarkDots() {
        session.markCount = marks.count
        session.map.marks = marks.filter { mark in
            let p = markParts[mark.id] ?? 0
            return p < partAxes.count && partAxes[p] == axes
        }.map { CGPoint(x: $0.x, y: $0.z) }
    }

    /// Keeps each pin on the thing it names as the camera moves. Hidden when that is behind the camera.
    private func placePins(_ frame: ARFrame) {
        guard !markPins.isEmpty else { return }
        let t = frame.camera.transform
        let eye = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        let forward = -SIMD3<Float>(t.columns.2.x, t.columns.2.y, t.columns.2.z)
        for mark in marks {
            guard let pin = markPins[mark.id] else { continue }
            let world = SIMD3<Float>(Float(mark.x), Float(mark.y), Float(mark.z))
            let markAxes = (markParts[mark.id] ?? 0) < partAxes.count ? partAxes[markParts[mark.id] ?? 0] : -1
            let ahead = simd_dot(world - eye, forward) > 0.1 && markAxes == axes && simd_distance(world, eye) < 6
            if ahead, let spot = arView.project(world), view.bounds.insetBy(dx: -40, dy: -40).contains(spot) {
                pin.isHidden = false
                pin.center = CGPoint(x: spot.x, y: spot.y - 18)
            } else {
                pin.isHidden = true
            }
        }
    }

    // MARK: Outdoor features, named by the app

    /// Outside, the app names what it sees (see `OutdoorNamer` and `OutdoorSpotting`). Sure ones are named
    /// with a pill and a soft tap; one card at a time for the rest; back inside, an open card closes unanswered.
    private func tickOutdoorAI(_ frame: ARFrame, now: CFTimeInterval) {
        if outdoorAI.setOutside(session.outside, openQuestion: session.outdoorQuestion?.id), session.outdoorQuestion != nil {
            // Walked back in with the card up: it goes unanswered, and the review can ask.
            session.outdoorQuestion = nil
        }
        let working = session.outside && outdoorAI.working(heat: session.heatLevel)
        if session.outdoorAIWorking != working { session.outdoorAIWorking = working }
        guard session.outside, session.outdoorMode == nil, !session.climbing else { return }
        outdoorAI.tick(frame: frame, view: arView, heat: session.heatLevel, groundY: yard.groundY, now: now)
        guard now - lastOutdoorStep >= 1 else { return }
        lastOutdoorStep = now
        var steps = 0
        while steps < 4 {
            let cardOpen = session.outdoorQuestion != nil || session.liveQuestion != nil || session.tapAsk != nil
                || session.labelling != nil || session.correcting != nil || session.damagePrompt != nil || session.trackingLost
                || (session.floorQuestion != nil && !session.floorQuestionFolded)
            guard let step = outdoorAI.next(now: now, cardOpen: cardOpen) else { break }
            steps += 1
            switch step {
            case .name(let s, let quiet):
                nameOutdoor(s, as: s.kind, source: OutdoorSpotting.autoSource, quiet: quiet, found: !quiet)
            case .ask(let q):
                session.outdoorQuestion = q
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                // Not answered in 20 s: it goes quietly, and comes back once on the review.
                let id = q.id
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 20_000_000_000)
                    guard let self, self.session.outdoorQuestion?.id == id, !self.session.outdoorTyping else { return }
                    self.session.outdoorQuestion = nil
                }
            }
        }
    }

    /// An outdoor feature gets its name: the same as a + mark outside (a still, a pin, and a yard mark for the
    /// site plan), at the place it was seen rather than where the phone is. Quiet ones (lawn, driveway,
    /// garden bed) only get the yard mark. `found`: "Pool found" on the pill, with a soft tap.
    private func nameOutdoor(_ s: OutdoorSighting, as name: String, source: String, quiet: Bool, found: Bool) {
        let world = SIMD3<Float>(Float(s.x), Float(s.y), Float(s.z))
        if !quiet, let id = makeMark(at: world, screen: nil, haptic: false), let i = marks.firstIndex(where: { $0.id == id }) {
            marks[i].label = name
            marks[i].outside = true
            markPins[id]?.text = "  \(name)  "
            markPins[id]?.sizeToFit()
            ScanMarkFiles.count(name)
            sightingMarks[s.id] = id
            refreshMarkDots()
        }
        yard.mark(name, at: world, id: s.id, source: source, line: found ? OutdoorSpotting.foundLine(name) : nil, quiet: quiet)
        if found { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
        session.video.noteOutdoor(outdoorAI.sightingNotes)
    }

    /// An answer on the outdoor card.
    private func answerOutdoor(_ q: OutdoorQuestion, _ text: String) {
        if session.outdoorQuestion?.id == q.id { session.outdoorQuestion = nil }
        guard let s = outdoorAI.spotter.sighting(q.id) else { return }
        switch outdoorAI.answer(q.id, text) {
        case .mark(let name):
            nameOutdoor(s, as: name, source: OutdoorSpotting.askedSource, quiet: false, found: false)
        case .notThere:
            yard.unmark(s.id)
        case .none:
            break
        }
    }

    /// The scan is ending: outdoor features never named are kept as unsure yard marks (the site plan asks
    /// about them under More) and the review offers the first few, one tap each.
    private func keepOutdoorLeftovers() {
        session.outdoorQuestion = nil
        let left = outdoorAI.spotter.leftovers
        session.outdoorLeftovers = left.map(OutdoorSpotter.reviewQuestion)
        for s in left {
            yard.mark(s.kind, at: SIMD3<Float>(Float(s.x), Float(s.y), Float(s.z)), id: s.id, source: OutdoorSpotting.autoSource,
                      unsure: true)
        }
        session.video.noteOutdoor(outdoorAI.sightingNotes)
    }

    /// An answer on the review to an outdoor feature left unnamed: its yard mark is confirmed, renamed or taken off.
    private func answerOutdoorLeftover(_ q: OutdoorQuestion, _ text: String) {
        session.outdoorLeftovers.removeAll { $0.id == q.id }
        guard let s = outdoorAI.spotter.sighting(q.id) else { return }
        switch outdoorAI.answer(q.id, text) {
        case .mark(let name):
            yard.mark(name, at: SIMD3<Float>(Float(s.x), Float(s.y), Float(s.z)), id: s.id, source: OutdoorSpotting.askedSource,
                      quiet: true)
        case .notThere:
            yard.unmark(s.id)
        case .none:
            break
        }
        yard.save()
    }

    // MARK: Live labels

    /// RoomPlan's identifiers for everything in a room, and the room's own.
    nonisolated static func identifiers(of room: CapturedRoom) -> [UUID] {
        var ids = [room.identifier]
        ids += room.objects.map(\.identifier)
        for list in [room.walls, room.doors, room.windows, room.openings, room.floors] { ids += list.map(\.identifier) }
        return ids
    }

    /// Notes the video time each identifier was seen: the first time is kept, the last moves on.
    private func noteSeen(_ ids: [UUID], from start: Double? = nil) {
        let t = session.video.currentTime
        for id in ids {
            if let had = seenAt[id] {
                seenAt[id] = [had[0], max(had[1], t)]
            } else {
                seenAt[id] = [min(start ?? t, t), t]
            }
        }
    }

    /// Moves the labels with the camera and asks about one thing when the scanner can't tell. Both are
    /// throttled inside: at most twice a second, every 3 s when hot, never at critical.
    private func tickLabels(_ frame: ARFrame, now: CFTimeInterval) {
        let why: String? = session.outdoorMode != nil ? "outdoor mode" : (session.climbing ? "on the stairs" : (session.betweenFloors ? "between floors" : nil))
        if let why {
            labeller.hide(why, now: now)
            return
        }
        labeller.show(frame: frame, in: arView, corrections: session.corrections, axes: axes,
                      asking: session.liveQuestion?.thing.id, now: now)
        // Outside, the outdoor namer has the AI: one frame every few seconds at most, never two.
        if !session.outside {
            labeller.askAI(frame: frame, in: arView, heat: session.heatLevel, corrections: session.corrections, axes: axes,
                           level: session.level, now: now)
        }
        askIfUnsure(frame, now: now)
    }

    /// One question at a time, never over another card, at least 15 s apart and ten in a scan at most (glass apart).
    private func askIfUnsure(_ frame: ARFrame, now: CFTimeInterval) {
        guard liveEvery != nil, now - lastAskCheck >= 2 else { return }
        lastAskCheck = now
        guard session.liveQuestion == nil, session.outdoorQuestion == nil, session.correcting == nil, session.labelling == nil,
              session.tapAsk == nil, session.floorQuestion == nil,
              session.damagePrompt == nil, !session.floorDone, !session.trackingLost, session.outdoorMode == nil else { return }
        let t = frame.camera.transform
        let eye = Point2(Double(t.columns.3.x), Double(t.columns.3.z))
        let forward = Point2(Double(-t.columns.2.x), Double(-t.columns.2.z))
        guard let question = labeller.nextQuestion(eye: eye, forward: forward, corrections: session.corrections, axes: axes, now: now) else { return }
        liveAsks.append(ScanSession.LiveAsk(question: question, axes: axes, level: session.level))
        session.liveQuestion = question
        snapQuestion(question, frame: frame)
        redrawLabels()
        // Glass must be answered (or "Not sure"): its card stays until then.
        if question.isGlass {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        // Not answered in 20 s: it goes quietly, and comes back once on the review.
        let id = question.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            // Never taken away while a name is being typed on it.
            guard let self, self.session.liveQuestion?.id == id, !self.session.liveQuestionTyping else { return }
            self.session.skipLiveQuestion()
        }
    }

    /// The picture for the question's card: this frame cut around the thing, its outline in green. Made off the
    /// main thread; the whole frame with no outline when the thing can't be placed in the picture, or the cut
    /// piece can't be made. Every question card has a picture (164A Belmore Rd, 15 Dec: "What is this glass?"
    /// came up with none): when no picture could be made from this frame, the camera's next frames are tried,
    /// whole, a few times over.
    private func snapQuestion(_ question: LiveQuestion, frame: ARFrame, attempt: Int = 0) {
        let size = frame.camera.imageResolution
        // The thing's box is placed in the picture only on the first try, from the frame it was asked on.
        let cut = attempt == 0 ? QuestionShot.cut(question.thing, camera: OutdoorRecorder.camera(frame, width: size.width)) : nil
        let id = question.id
        shotDrawer.draw(CIImage(cvPixelBuffer: frame.capturedImage), cut: cut, full: size) { [weak self] image in
            guard let self, self.session.liveQuestion?.id == id else { return }
            if let image {
                self.session.liveQuestionShot = ScanSession.QuestionPicture(id: id, image: image)
                return
            }
            guard attempt < 3 else { return }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard let self, self.session.liveQuestion?.id == id, self.session.liveQuestionShot?.id != id,
                      let later = self.arSession.currentFrame else { return }
                self.snapQuestion(question, frame: later, attempt: attempt + 1)
            }
        }
    }

    private func redrawLabels() {
        guard let frame = arSession.currentFrame else { return }
        labeller.show(frame: frame, in: arView, corrections: session.corrections, axes: axes,
                      asking: session.liveQuestion?.thing.id, now: CACurrentMediaTime(), force: true)
    }

    private func tappedLabel(_ id: UUID) {
        guard running, session.labelling == nil, let thing = labeller.thing(id) else { return }
        session.correcting = thing
    }

    /// The user said what something is: kept against RoomPlan's identifier and where it is, for the plan.
    private func correct(_ thing: LiveThing, _ label: String, source: String, beyond: Point2?) {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        session.correcting = nil
        if session.liveQuestion?.thing.id == thing.id { session.liveQuestion = nil }
        labeller.planner.settled.insert(thing.id)
        defer { redrawLabels() }
        guard !name.isEmpty else { return }
        // "Yes, it's a sofa" only settles the question: there is nothing to change.
        let furniture = ["bed", "sofa", "table", "chair", "television"]
        if thing.kind == .object, furniture.contains(thing.category),
           MarkCatalog.tidy(name) == MarkCatalog.tidy(LiveLabels.title(thing.category)),
           ScanCorrections.correction(for: thing, in: session.corrections, axes: axes) == nil { return }
        var far = beyond
        if far == nil, thing.kind != .object, thing.kind != .room, let t = arSession.currentFrame?.camera.transform {
            far = LiveAmbiguity.past(thing, eye: Point2(Double(t.columns.3.x), Double(t.columns.3.z)))
        }
        let c = ScanCorrection.of(thing, label: name, axes: axes, level: session.level, source: source, beyond: far)
        ScanCorrections.record(c, into: &session.corrections)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// A name given by holding on something means the same as tapping its label: a room's name names the
    /// room, a word on something the scanner sees corrects that thing. Anything else stays a mark.
    private func applyMarkLikeATap(_ i: Int) {
        let mark = marks[i]
        let p = markParts[mark.id] ?? part
        guard mark.outside != true, p < partAxes.count, partAxes[p] == axes else { return }
        switch LiveLabels.meaning(ofMark: mark.label, at: Point2(mark.x, mark.z), things: labeller.things) {
        case .room(let name):
            let floorY = levelFloors[session.level].map { Double($0) } ?? (mark.y - 1.2)
            let c = ScanCorrection(target: .room, id: nil, original: "room", label: name, x: mark.x, y: floorY + 0.3, z: mark.z,
                                   axes: axes, level: session.level, source: "mark")
            ScanCorrections.record(c, into: &session.corrections)
            marks[i].kind = "room"
            redrawLabels()
        case .thing(let thing):
            correct(thing, mark.label, source: "mark", beyond: nil)
            marks[i].kind = "correction"
        case .mark:
            break
        }
    }

    // MARK: Damage prompt

    /// The live check saw something. Shown once per spot: a spot already dismissed or marked stays quiet.
    private func promptDamage(_ what: String, box: [Double]?) {
        guard running, session.damagePrompt == nil, session.labelling == nil else { return }
        var rect: CGRect?
        if let box, box.count == 4, box[2] > 0.02, box[3] > 0.02 {
            rect = CGRect(x: min(1, max(0, box[0])), y: min(1, max(0, box[1])), width: min(1, box[2]), height: min(1, box[3]))
        }
        let size = view.bounds.size
        let centre = rect.map { CGPoint(x: $0.midX * size.width, y: $0.midY * size.height) } ?? CGPoint(x: size.width / 2, y: size.height / 2)
        let spot = worldPoint(under: centre)
        if let spot, damageSpots.contains(where: { simd_distance($0, spot) < 1.2 }) { return }
        damageSpot = spot
        let prompt = ScanSession.DamagePrompt(what: what, box: rect)
        session.damagePrompt = prompt
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            // Walked on without answering: let it go, and don't ask about the same spot again.
            if self?.session.damagePrompt == prompt { self?.session.resolveDamage() }
        }
    }

    // MARK: Outdoor areas

    private func startOutdoor(_ mode: ScanSession.OutdoorMode) {
        outdoorPath = []
        session.outdoorPoints = []
        session.map.tracing = []
        session.outdoorMode = mode
        if mode == .walk, let p = phonePosition { addOutdoorPoint(p) }
    }

    private func addOutdoorPoint(_ p: SIMD3<Float>) {
        outdoorPath.append(p)
        let flat = CGPoint(x: CGFloat(p.x), y: CGFloat(p.z))
        session.outdoorPoints.append(flat)
        session.map.tracing.append(flat)
    }

    /// Adds the spot on the floor under the middle of the screen as a corner.
    private func addOutdoorCorner() {
        guard session.outdoorMode == .corners || session.outdoorMode == .glass else { return }
        defer { finishGlassIfDone() }
        let centre = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        if let hit = arView.raycast(from: centre, allowing: .estimatedPlane, alignment: .horizontal).first {
            let c = hit.worldTransform.columns.3
            addOutdoorPoint(SIMD3<Float>(c.x, c.y, c.z))
            return
        }
        // No floor found there: where the middle of the screen's line of sight meets the floor the phone is over.
        guard let frame = arSession.currentFrame else { return }
        let t = frame.camera.transform
        let origin = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        let forward = -SIMD3<Float>(t.columns.2.x, t.columns.2.y, t.columns.2.z)
        let floorY = origin.y - 1.4
        guard forward.y < -0.05 else { return }
        let k = (floorY - origin.y) / forward.y
        guard k > 0, k < 12 else { return }
        addOutdoorPoint(origin + forward * k)
    }

    /// Two taps make a glass wall: it is kept with the scan and built into the plan as a wall of glass.
    private func finishGlassIfDone() {
        guard session.outdoorMode == .glass, outdoorPath.count >= 2 else { return }
        glassWalls.append((outdoorPath[0], outdoorPath[1], session.level, part))
        finishOutdoor(nil)
    }

    private var glassWalls: [(a: SIMD3<Float>, b: SIMD3<Float>, level: Int, part: Int)] = []

    private func finishOutdoor(_ kind: String?) {
        defer {
            outdoorPath = []
            session.outdoorPoints = []
            session.map.tracing = []
            session.outdoorMode = nil
        }
        guard let kind, outdoorPath.count >= 3 else { return }
        outdoorAreas.append((outdoorPath, session.level, kind, session.outdoorMode == .walk, part))
        session.outdoorCount = outdoorAreas.count
    }

    /// The part whose axes the scan file's main structure is in. Set when the scan is exported.
    private var mainPart = 0

    /// Outdoor areas and glass marked while one part of the scan was being walked, in that part's own axes.
    private func extras(forPart wanted: Int) -> [String: Any] {
        var out: [String: Any] = [:]
        let areas = outdoorAreas.filter { $0.part == wanted }
        if !areas.isEmpty {
            out["outdoorAreas"] = areas.map { area -> [String: Any] in
                let ys = area.points.map(\.y).sorted()
                // A walked edge is at phone height; tapped corners are on the floor already.
                let mid = ys[ys.count / 2] - (area.walked ? 1.4 : 0)
                let floor = levelFloors[area.level].map { Double($0) } ?? Double(mid)
                var item: [String: Any] = [
                    "points": area.points.map { [Double($0.x), Double($0.z)] },
                    "level": area.level,
                    "kind": area.kind,
                ]
                // Heights only mean something in the scan's first axes.
                if (wanted < partAxes.count ? partAxes[wanted] : wanted) == 0 { item["floorY"] = floor }
                return item
            }
        }
        let glass = glassWalls.filter { $0.part == wanted }
        if !glass.isEmpty {
            out["glassWalls"] = glass.map { g -> [String: Any] in
                ["points": [[Double(g.a.x), Double(g.a.z)], [Double(g.b.x), Double(g.b.z)]],
                 "level": g.level, "floorY": Double(min(g.a.y, g.b.y))]
            }
        }
        return out
    }

    /// The capture's own notes for the scan file: counts, outdoor areas and stair paths.
    private func captureNotes() -> [String: Any] {
        var notes: [String: Any] = [
            "stretches": stretches,
            "frameBreaks": frameBreaks,
            "thermalPauses": thermalPauses,
            "thermalLog": thermalLog.map(\.json),
            "roomCuts": roomCuts,
            "relocalised": relocalised,
            "levelEvents": levelLog,
        ]
        if let grid = meshGrid.snapshot() { notes["meshGrid"] = grid }
        // What the user labelled, in the scan's first axes.
        let mainAxes = mainPart < partAxes.count ? partAxes[mainPart] : 0
        let labelled = marks.filter { mark in
            let p = markParts[mark.id] ?? 0
            return !mark.label.isEmpty && mark.kind == "feature" && p < partAxes.count && partAxes[p] == mainAxes
        }
        notes["axes"] = mainAxes
        notes["trackedLevel"] = mainPart < partLevels.count ? partLevels[mainPart] : 0
        // Floors are started by the app from the phone's height: the builder checks them against the
        // walls' own heights and splits rooms that lie over each other.
        notes["levelsConfirmed"] = false
        if !labelled.isEmpty { notes["marks"] = labelled.map(\.json) }
        // Corrections from every part, each with its own axes: applied when the plan is built.
        if !session.corrections.isEmpty { notes["corrections"] = session.corrections.map(\.json) }
        // When the live labels were hidden and why, and each AI naming request (time, heat, latency, names used).
        for (key, value) in labeller.notes { notes[key] = value }
        // Each outdoor AI request, and every outdoor feature seen (named, asked, or left).
        for (key, value) in outdoorAI.notes { notes[key] = value }
        // When each thing was seen, in seconds into the scan video: { identifier: [first, last] }.
        if !seenAt.isEmpty { notes["seenAt"] = Dictionary(uniqueKeysWithValues: seenAt.map { ($0.key.uuidString, $0.value) }) }
        session.mainAxes = mainAxes
        let named = tracker.customNames.compactMap { level, name -> [String: Any]? in
            guard let height = tracker.heights[level], !name.isEmpty else { return nil }
            return ["floorY": height, "name": name]
        }
        if !named.isEmpty { notes["levelNames"] = named }
        for (key, value) in extras(forPart: mainPart) { notes[key] = value }
        if !stairPaths.isEmpty {
            notes["stairPaths"] = stairPaths.map { path -> [String: Any] in
                ["points": path.points.map { [Double($0.x), Double($0.z)] }, "fromLevel": path.from]
            }
        }
        return notes
    }

    deinit {
        displayLink?.invalidate()
        heatTimer?.invalidate()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        UIApplication.shared.isIdleTimerDisabled = false; ScreenCare.restore()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        viewport = view.bounds.size
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // RoomPlan crashes if run() happens before the view is on screen.
        if !running, session.phase == .scanning { start() }
    }

    // MARK: Session control

    private func start() {
        cancelled = false
        if scanStartedAt == nil {
            scanStartedAt = Date()
            doneOutlines = []
            // Low Power Mode slows the camera and the scanner: said once, never a stop.
            if let tip = ScanTips.atStart(lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled) {
                tips.show(tip, now: CACurrentMediaTime(), seconds: 8)
            }
        }
        let quiet = quietRestart
        quietRestart = false
        if !quiet {
            scanningSince = nil
            session.heatPaused = false
        }
        pausedAwake = false
        formatAsked = false
        stretchWatch.reset()
        roomCorners = []
        cueBudget.newRoom()
        darkWatch.newRoom()
        darkWalls.newStretch()
        stretchVideoStart = session.video.currentTime
        doorCentres = []
        roomBox = nil
        glassAhead = false
        running = true
        interrupted = false
        completing = false
        meshAttempts = 0
        // A fresh scan starts its own safety copy. Not when the scan is carrying on after a lost place
        // or a floor change: the stretch before may not have been handed back yet.
        let carryingOn = keepSafetyCopy
        keepSafetyCopy = false
        if rooms.isEmpty, !carryingOn {
            // Stills from marks in a scan that was thrown away are not carried into this one.
            if marks.isEmpty { try? FileManager.default.removeItem(at: ScanMarkFiles.pendingFolder) }
            Self.clearCheckpoint()
            meshGrid.reset()
        }
        lastCheckpoint = CACurrentMediaTime()
        UIApplication.shared.isIdleTimerDisabled = true
        ScreenCare.dim(ThermalPolicy.settings(session.heatLevel, inspection: false).dimScreen)
        UIDevice.current.isBatteryMonitoringEnabled = true
        let world = ARWorldTrackingConfiguration()
        world.planeDetection = [.horizontal, .vertical]
        // The smallest 30 fps camera picture RoomPlan can use: the biggest single cut in heat.
        if let format = Self.scanVideoFormat { world.videoFormat = format }
        // With labels where the phone can give them: floor, ceiling, window and door are how the
        // app tells a balcony from a bedroom and finds glass.
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            world.sceneReconstruction = .meshWithClassification
        } else if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            world.sceneReconstruction = .mesh
        }
        // Carrying on (a resume, Keep scanning): the camera may restart, so its last picture is held over the screen
        // until it shows a picture again. Never a black screen. A quiet restart (the next room, a scanner error carried
        // on) keeps the camera running and the live picture on screen: a black frame is still covered (`watchForBlack`).
        if stretches > 0, !quiet { coverCamera() }
        if quiet {
            quietCoverUntil = CACurrentMediaTime() + 8
            watchQuietly(seconds: 4)
        }
        // Keep the world origin when resuming, so new rooms line up with the old ones. Only when the
        // camera could not find its place does a new part start, with axes of its own.
        if breakOnNextStart {
            breakOnNextStart = false
            levelCutOnNextStart = false
            part += 1
            axes += 1
            frameBreaks += 1
            partLevels.append(session.level)
            partAxes.append(axes)
            // The camera couldn't find its old place: the walls on the small map are carried into the
            // new axes from where the phone stopped, so every earlier room stays in view.
            if carryOnNextStart, let from = lastGoodPose, !session.map.walls.isEmpty {
                carrying = (session.map.walls, from)
                logHeat(session.heatLevel.name, "new part after the camera couldn't find its place; earlier rooms kept")
            }
            carryOnNextStart = false
            lastGoodPose = nil
            earlierSegments.removeAll()
            levelFloors.removeAll()
            // Pins in the old axes would land in the wrong place: each floor's pin is dropped afresh.
            floorStarts = FloorStarts()
            // No height carried across yet (the app has just reopened): the floors follow the first reading.
            if fusion.height == nil { rebaseFloors = true }
            levelBaro.removeAll()
            session.map.floorY = nil
            session.map.walls = []
            session.map.loose = []
            // The compass is read afresh for these axes.
            heading = nil
            headingSum = (0, 0)
            axesJustReset = true
            saidInside = false
            arSession.run(world, options: [.resetTracking, .removeExistingAnchors])
        } else if levelCutOnNextStart {
            levelCutOnNextStart = false
            part += 1
            partLevels.append(session.level)
            partAxes.append(axes)
            arSession.run(world, options: [])
        } else {
            var tracking = false
            if let frame = arSession.currentFrame, case .normal = frame.camera.trackingState { tracking = true }
            if arWasStopped, !tracking, let map = savedWorldMap {
                // The camera was stopped: start it with its earlier map so it finds its place. Not when it has
                // already found its place by itself (back from a locked screen on the review): an old map
                // would only send it looking again.
                world.initialWorldMap = map
            }
            arSession.run(world, options: [])
        }
        arWasStopped = false
        yard.blocked = saidInside
        stretchBegan = CACurrentMediaTime()
        stretchOutdoor = session.outside
        lostSince = nil
        if !altimeterOn, CMAltimeter.isRelativeAltitudeAvailable() {
            // The barometer keeps track of the floor when the camera loses its place on the stairs.
            altimeterOn = true
            altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
                if let metres = data?.relativeAltitude.doubleValue { self?.baro = metres }
            }
        }
        stretches += 1
        var config = RoomCaptureSession.Configuration()
        config.isCoachingEnabled = false
        roomSession.run(configuration: config)
        session.video.onDamage = { [weak self] in self?.showDamageCue() }
        session.video.onDamageSeen = { [weak self] what, box in self?.promptDamage(what, box: box) }
        // 15 fps for a floor plan, 24 when the walk is also an inspection (known only once the screen is up).
        session.video.setFrameRate(ThermalPolicy.settings(session.heatLevel, inspection: session.video.isForInspection).videoFPS)
        session.video.start(session: arSession)
        startDisplayLink()
        Task { @MainActor in self.session.phase = .scanning }
        // A camera that gives no new picture after starting (seen once after "Keep scanning") is started again.
        let startedStamp = arSession.currentFrame?.timestamp ?? 0
        let thisStretch = stretches
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            self?.checkCameraStarted(after: startedStamp, stretch: thisStretch)
        }
    }

    private func checkCameraStarted(after stamp: TimeInterval, stretch: Int) {
        guard running, !cancelled, !completing, stretch == stretches else { return }
        let now = arSession.currentFrame?.timestamp ?? 0
        guard now <= stamp else { return }
        guard let config = arSession.configuration else { return }
        logHeat(session.heatLevel.name, "camera gave no picture after starting: started it again")
        arSession.run(config, options: [])
    }

    private func complete() {
        // Questions asked while scanning and never answered come back once on the review.
        session.liveQuestion = nil
        session.correcting = nil
        session.liveLeftovers = liveAsks.filter { !labeller.planner.settled.contains($0.question.thing.id) }
        labeller.clearScreen()
        keepOutdoorLeftovers()
        if roomResting {
            // The room scanner already stopped and saved its stretch when the camera lost its place.
            roomResting = false
            running = false
            session.betweenFloors = false
            clearLost()
            stopDisplayLink()
            // The video kept recording while the room scanner rested.
            session.video.pause()
            yard.save()
            if session.meshData == nil, let mesh = MeshArchive.capture(from: arSession) ?? MeshArchive.encode(cachedTriangles) { session.meshData = mesh }
            clearMesh()
            restAR()
            UIApplication.shared.isIdleTimerDisabled = false; ScreenCare.restore()
            completing = true
            Task { @MainActor in self.session.phase = .processing }
            Task {
                // The stretch that was stopped when the camera lost its place may still be on its way back.
                try? await Task.sleep(nanoseconds: 800_000_000)
                await exportStructure()
            }
            return
        }
        pausedAwake = false
        guard running else {
            // Already stopped (for example after an interruption): build from what we have.
            if session.meshData == nil, let mesh = MeshArchive.encode(cachedTriangles) { session.meshData = mesh }
            completing = true
            Task { await exportStructure() }
            return
        }
        completing = true
        running = false
        yard.save()
        stopDisplayLink()
        session.video.pause()
        // Keep the whole LiDAR shape for the 3D review before the drawn wireframe is cleared.
        let mesh = MeshArchive.capture(from: arSession) ?? MeshArchive.encode(cachedTriangles)
        if let mesh { session.meshData = mesh }
        clearMesh()
        UIApplication.shared.isIdleTimerDisabled = false; ScreenCare.restore()
        Task { @MainActor in self.session.phase = .processing }
        // didEndWith arrives next, then the export runs. The camera keeps its place, lightly, while the
        // review is open, so "Keep scanning" carries on where it stopped without heating the phone.
        stopRoom(pauseAR: false)
        restAR()
    }

    private func resume() {
        let quiet = quietRestart
        Task { @MainActor in
            if !quiet { self.session.coach = CoachCopy.relocalize }
            self.session.phase = .scanning
        }
        start()
    }

    /// Each wall as a line seen from above: its two ends in metres (x, z).
    nonisolated static func segments(of walls: [CapturedRoom.Surface]) -> [ScanMap.Wall] {
        var segs: [ScanMap.Wall] = []
        for w in walls {
            let c = w.transform.columns.3, x = w.transform.columns.0
            let centre = SIMD2<Float>(c.x, c.z)
            let axis = SIMD2<Float>(x.x, x.z)
            let len = simd_length(axis)
            guard len > 0.0001, w.dimensions.x > 0.15 else { continue }
            let half = axis / len * (w.dimensions.x / 2)
            let a = centre - half, b = centre + half
            segs.append(ScanMap.Wall(a: CGPoint(x: CGFloat(a.x), y: CGFloat(a.y)), b: CGPoint(x: CGFloat(b.x), y: CGFloat(b.y)),
                                     foot: CGFloat(c.y - w.dimensions.y / 2)))
        }
        return segs
    }

    /// RoomPlan's name for a kind of object, as it appears in the scan file ("bed", "oven", "toilet"…).
    nonisolated static func name(of category: CapturedRoom.Object.Category) -> String {
        switch category {
        case .storage: return "storage"
        case .refrigerator: return "refrigerator"
        case .stove: return "stove"
        case .bed: return "bed"
        case .sink: return "sink"
        case .washerDryer: return "washerDryer"
        case .toilet: return "toilet"
        case .bathtub: return "bathtub"
        case .oven: return "oven"
        case .dishwasher: return "dishwasher"
        case .table: return "table"
        case .sofa: return "sofa"
        case .chair: return "chair"
        case .fireplace: return "fireplace"
        case .television: return "television"
        case .stairs: return "stairs"
        @unknown default: return "object"
        }
    }

    /// Wall ends that neither meet another wall's end nor stop against another wall's side.
    nonisolated static func loosePoints(in segs: [ScanMap.Wall]) -> [CGPoint] {
        var loose: [CGPoint] = []
        for i in segs.indices {
            for p in [segs[i].a, segs[i].b] {
                var joined = false
                for j in segs.indices where j != i {
                    let o = segs[j]
                    let dx = o.b.x - o.a.x, dy = o.b.y - o.a.y
                    let len2 = dx * dx + dy * dy
                    var t: CGFloat = 0
                    if len2 > 0 { t = max(0, min(1, ((p.x - o.a.x) * dx + (p.y - o.a.y) * dy) / len2)) }
                    let qx = o.a.x + dx * t, qy = o.a.y + dy * t
                    let d = ((p.x - qx) * (p.x - qx) + (p.y - qy) * (p.y - qy)).squareRoot()
                    if d < 0.4 { joined = true; break }
                }
                if !joined { loose.append(p) }
            }
        }
        return loose
    }

    nonisolated static func looseEnds(in walls: [CapturedRoom.Surface]) -> Int {
        loosePoints(in: segments(of: walls)).count
    }

    struct StretchFacts {
        var doors: [Point2]
        var box: (min: Point2, max: Point2)?
        /// Where this capture's walls meet at a corner: a capture that is due is cut there.
        var corners: [Point2] = []
        var glassAhead: Bool
        var objects: [(at: Point2, name: String)]
    }

    /// Doors, the box around the walls, glass in front of the phone and named objects, from what the
    /// room scanner has of this room so far.
    nonisolated static func stretchFacts(_ room: CapturedRoom, frame: ARFrame?) -> StretchFacts {
        func top(_ t: simd_float4x4) -> Point2 { Point2(Double(t.columns.3.x), Double(t.columns.3.z)) }
        // Doorways only: a window (or an opening the scanner made of one) never counts, so standing by
        // the glass can't end the room.
        let bottoms = room.walls.map { Double($0.transform.columns.3.y - $0.dimensions.y / 2) }
        let floor = bottoms.min()
        let found = (room.doors + room.openings).map { d in
            DoorwayCandidate(centre: top(d.transform), bottom: Double(d.transform.columns.3.y - d.dimensions.y / 2),
                             height: Double(d.dimensions.y))
        }
        let doors = StretchWatch.doorways(found, windows: room.windows.map { top($0.transform) }, floor: floor)
        var box: (min: Point2, max: Point2)?
        let walls = segments(of: room.walls)
        let corners = CutMoment.corners(of: walls.map { (a: Point2(Double($0.a.x), Double($0.a.y)), b: Point2(Double($0.b.x), Double($0.b.y))) })
        for w in walls {
            for p in [w.a, w.b] {
                let q = Point2(Double(p.x), Double(p.y))
                if let b = box {
                    box = (Point2(min(b.min.x, q.x), min(b.min.y, q.y)), Point2(max(b.max.x, q.x), max(b.max.y, q.y)))
                } else {
                    box = (q, q)
                }
            }
        }
        var glass = false
        if let t = frame?.camera.transform {
            let eye = top(t)
            // The camera looks down its own -z.
            let ahead = Point2(Double(-t.columns.2.x), Double(-t.columns.2.z))
            for w in room.windows {
                let d = top(w.transform) - eye
                if d.length < 2, d.length > 0.01, d.dot(ahead) / d.length > 0.5 { glass = true; break }
            }
        }
        let objects = room.objects.map { (at: top($0.transform), name: name(of: $0.category)) }
        return StretchFacts(doors: doors, box: box, corners: corners, glassAhead: glass, objects: objects)
    }

    /// The place word for where most open wall ends are: the room of the nearest named object.
    nonisolated static func gapPlace(loose: [CGPoint], spots: [(at: Point2, name: String)]) -> String? {
        guard !loose.isEmpty else { return nil }
        var votes: [String: Int] = [:]
        for p in loose {
            let q = Point2(Double(p.x), Double(p.y))
            let named = spots.compactMap { s in CoverageGaps.place(forObject: s.name).map { (s.at.distance(to: q), $0) } }
            if let best = named.min(by: { $0.0 < $1.0 }), best.0 < 5 { votes[best.1, default: 0] += 1 }
        }
        return votes.max { $0.value < $1.value }?.key
    }

    private func showDamageCue() {
        session.damageCue = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            self?.session.damageCue = false
        }
    }

    private func cancel() {
        cancelled = true
        running = false
        pausedAwake = false
        heatTimer?.invalidate()
        heatTimer = nil
        stopDisplayLink()
        // The video is finished or discarded by whoever asked for the cancel.
        session.video.pause()
        clearMesh()
        roomResting = false
        endingParts.removeAll()
        if altimeterOn {
            altimeter.stopRelativeAltitudeUpdates()
            altimeterOn = false
        }
        roomSession.stop(pauseARSession: true)
        UIApplication.shared.isIdleTimerDisabled = false; ScreenCare.restore()
        rooms.removeAll()
        earlierSegments.removeAll()
    }

    private func pauseForBackground() {
        if !running, !cancelled {
            // Already paused (or on the review): iOS stops the camera now, so a resume finds its place
            // against its map.
            arWasStopped = true
            if case .paused = session.phase { logHeat(session.heatLevel.name, "app in the background while paused") }
            return
        }
        guard running, !completing else { return }
        scanningSince = nil
        interrupted = true
        running = false
        stopDisplayLink()
        session.video.pause()
        noteLastView()
        // iOS stops the camera in the background; the map saved now (and every 20 s) lets the resume
        // find its place. Every room so far goes to disk too, in case the app is closed from here.
        arWasStopped = true
        backgroundAt = Date()
        keepWorldMap()
        checkpoint()
        logHeat(session.heatLevel.name, "app in the background: paused and saved")
        if roomResting {
            roomResting = false
            session.betweenFloors = false
            clearLost()
        } else {
            // The camera itself is never paused or reset by the app; iOS suspends it in the background.
            stopRoom(pauseAR: false)
        }
        Task { @MainActor in
            self.session.phase = .paused("The screen locked. Your scan is still here.")
            self.session.coach = CoachCopy.relocalize
        }
    }

    private func returnFromBackground() {
        guard interrupted, !completing else { return }
        // A short look away carries on by itself. After longer the user chooses: Carry on scanning (the camera
        // finds its place on the saved map) or Finish with what's there. The scan is saved either way.
        let away = backgroundAt.map { Date().timeIntervalSince($0) } ?? 0
        backgroundAt = nil
        if CaptureGuard.asksAfterBackground(seconds: away) {
            interrupted = false
            pausedAwake = true
            UIApplication.shared.isIdleTimerDisabled = true
            session.phase = .paused(CaptureGuard.backLine)
            session.coach = CoachCopy.relocalize
            return
        }
        resume()
    }

    // MARK: RoomCaptureSessionDelegate

    func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        let frame = session.arSession.currentFrame
        let walls = room.walls.count
        // Count loose wall ends at most once a second: cheap, and it tells the user about gaps while
        // they are still standing in the house.
        var loose: Int?
        var near: Set<String>?
        var stretch: StretchFacts?
        var seenIDs: [UUID]?
        var liveWalls: [(transform: simd_float4x4, size: SIMD3<Float>, sure: Bool)]?
        let eye = frame.map { Point2(Double($0.camera.transform.columns.3.x), Double($0.camera.transform.columns.3.z)) }
        let now = CACurrentMediaTime()
        if now - lastGapCheck >= 1 {
            lastGapCheck = now
            seenIDs = Self.identifiers(of: room)
            loose = Self.looseEnds(in: room.walls)
            if let cam = frame?.camera.transform.columns.3 {
                var names = Set<String>()
                for object in room.objects {
                    let c = object.transform.columns.3
                    let dx = c.x - cam.x, dz = c.z - cam.z
                    if (dx * dx + dz * dz).squareRoot() <= 3.5, abs(c.y - cam.y) < 2.2 { names.insert(Self.name(of: object.category)) }
                }
                near = names
            }
            stretch = Self.stretchFacts(room, frame: frame)
            liveWalls = room.walls.map { (transform: $0.transform, size: $0.dimensions, sure: $0.confidence == .high) }
        }
        // The live labels read RoomPlan's result twice a second at most (every 3 s when hot, never at critical).
        var snapshot: LiveSnapshot?
        if let every = liveEvery, now - lastLiveRead >= every {
            lastLiveRead = now
            snapshot = LiveSnapshot.read(room)
        }
        // The small map is redrawn at most once a second.
        var live: [ScanMap.Wall]?
        if now - lastMapAt >= ThermalPolicy.coolRedraw {
            lastMapAt = now
            live = Self.segments(of: room.walls)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // While the camera doesn't know where it is (even for a moment), what the room scanner says is not shown or kept.
            if self.roomResting || self.session.trackingLost || self.lostSince != nil { return }
            self.session.wallCount = walls
            if let snapshot { self.labeller.take(snapshot, axes: self.axes) }
            if let seenIDs { self.noteSeen(seenIDs) }
            if let loose { self.session.looseEndCount = loose }
            if let near, near != self.session.nearby { self.session.nearby = near }
            if let stretch {
                self.doorCentres = stretch.doors
                self.roomBox = stretch.box
                self.roomCorners = stretch.corners
                self.glassAhead = stretch.glassAhead
                self.objectSpots = self.earlierSpots + stretch.objects
                self.session.gapPlace = Self.gapPlace(loose: self.session.map.loose, spots: self.objectSpots)
            }
            if let liveWalls { self.showLiveWalls(liveWalls, eye: eye, now: now) }
            if let live {
                let all = self.earlierSegments + live
                self.session.map.walls = all
                self.session.map.loose = Self.loosePoints(in: all)
            }
            // Every 20 seconds what has been scanned so far, and the camera's map, go to disk, so closing
            // the app loses very little. (The heat clock does the same if RoomPlan goes quiet.)
            if self.running, now - self.lastCheckpoint >= ThermalPolicy.autosaveEvery {
                self.lastCheckpoint = now
                self.checkpoint(adding: room)
                self.keepWorldMap()
            }
            if let frame {
                self.noteHeading(frame)
                self.trackSpeed(frame)
                self.noteTracking(frame)
                self.noteConditions(frame)
            }
        }
    }

    func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        DispatchQueue.main.async { [weak self] in
            self?.instruction = instruction
            self?.publishCoach()
        }
    }

    func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: Error?) {
        // After the scan was approved or discarded there is nothing left to protect.
        if !cancelled { Self.savePartial(data) }
        Task {
            if let room = try? await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: data) {
                let segs = Self.segments(of: room.walls)
                await MainActor.run {
                    self.rooms.append(room)
                    // The finished room may carry new identifiers: they were seen over the whole stretch.
                    self.noteSeen(Self.identifiers(of: room), from: self.stretchVideoStart)
                    self.labeller.roomEnded(axes: self.axes)
                    self.session.savedRooms = self.rooms.count
                    self.roomParts.append(self.endingParts.isEmpty ? self.part : self.endingParts.removeFirst())
                    if self.endingOutdoor.isEmpty ? self.stretchOutdoor : self.endingOutdoor.removeFirst() {
                        self.outdoorRooms.insert(self.rooms.count - 1)
                    }
                    // Kept on the map when scanning carries on.
                    self.earlierSegments.append(contentsOf: segs)
                    self.earlierSpots.append(contentsOf: Self.stretchFacts(room, frame: nil).objects)
                    // Every stretch so far, not only the last one, is safe on disk (also when the app goes to the background).
                    if !self.cancelled { self.checkpoint() }
                }
            }
            let again = await MainActor.run { () -> Bool in
                let again = self.restartAfterEnd
                self.restartAfterEnd = false
                return again
            }
            if again {
                await MainActor.run {
                    if self.quietRestart, let tick = self.pendingTick { self.showSavedTick(tick) }
                    self.pendingTick = nil
                    self.errorRestarts = 0
                    self.resume()
                }
            } else if self.completing {
                await self.exportStructure()
            } else if let error {
                await MainActor.run { self.carryOnAfter(error) }
            }
        }
    }

    /// Joins every stretch of the walk into one structure, then writes JSON and USDZ.
    private func exportStructure() async {
        let allRooms = await MainActor.run { self.rooms }
        let allParts = await MainActor.run { self.roomParts }
        let outside = await MainActor.run { self.outdoorRooms }
        let levels = await MainActor.run { self.partLevels }
        // Stretches captured outside are a part of their own that never joins the house (kept for the site
        // plan). Only when nothing was captured inside are they used at all.
        let indoor = allRooms.indices.filter { !outside.contains($0) }
        let keepAll = indoor.isEmpty
        let everything = keepAll ? allRooms : indoor.map { allRooms[$0] }
        let parts = keepAll ? allParts : indoor.map { $0 < allParts.count ? allParts[$0] : 0 }
        let outdoorStretches: [CapturedRoom] = keepAll ? [] : outside.sorted().filter { $0 < allRooms.count }.map { allRooms[$0] }
        guard !everything.isEmpty else {
            await MainActor.run { self.session.phase = .failed("Nothing was scanned yet. Resume and walk a wall.") }
            return
        }
        // The first part that has walls is the plan's own axes. Later parts are joined on their own
        // and fitted to it when the plan is built, never merged as if they shared its axes.
        var groups: [Int: [CapturedRoom]] = [:]
        for (i, room) in everything.enumerated() {
            groups[i < parts.count ? parts[i] : 0, default: []].append(room)
        }
        let order = groups.keys.sorted()
        let main = order.first { key in (groups[key] ?? []).contains { !$0.walls.isEmpty } } ?? order.first ?? 0
        let captured = groups[main] ?? everything
        var notes = await MainActor.run { () -> [String: Any] in
            self.mainPart = main
            return self.captureNotes()
        }
        // The raw RoomPlan stretches as they came off the scanner, so a later version of the app can
        // build the home again from scratch. Older apps ignore this.
        var raw: [[String: Any]] = []
        let encoder = JSONEncoder()
        for (i, room) in everything.enumerated() {
            guard let data = try? encoder.encode(room),
                  let object = try? JSONSerialization.jsonObject(with: data) else { continue }
            let part = i < parts.count ? parts[i] : 0
            raw.append(["part": part, "level": part < levels.count ? levels[part] : 0, "room": object])
        }
        notes["rawStretches"] = raw
        if !outdoorStretches.isEmpty {
            var yard: [[String: Any]] = []
            for room in outdoorStretches {
                guard let data = try? encoder.encode(room), let object = try? JSONSerialization.jsonObject(with: data) else { continue }
                yard.append(["room": object])
            }
            notes["outdoorStretches"] = yard
        }
        notes["appBuild"] = ScanPackage.appBuild
        notes["deviceModel"] = ProblemReport.deviceModel
        let joinedMain = await ScanViewController.joinRobustly(captured)
        guard let joined = joinedMain else {
            // Apple's joiner wouldn't take a single room. No pop-up: the plan is built straight from the
            // rooms as scanned (the 3D model is left out this once), and the scan carries on to the review.
            let heading = await MainActor.run { () -> Double? in
                let mainAxes = main < self.partAxes.count ? self.partAxes[main] : 0
                return self.axesHeadings[mainAxes] ?? (mainAxes == self.axes ? self.heading : nil)
            }
            notes["joinedRaw"] = true
            let json = try? ScanSession.wrapRooms(everything, heading: heading, notes: notes)
            await MainActor.run {
                self.completing = false
                if let json {
                    self.session.finished(json: json, usdz: nil)
                } else {
                    self.session.phase = .failed("Nothing usable was scanned yet. Resume and walk the walls of a room.")
                }
            }
            return
        }
        do {
            let structure = joined.structure
            var pieces: [(structure: CapturedStructure, level: Int, extras: [String: Any])] = []
            // Rooms the joiner wouldn't take with the rest: kept as pieces in the same axes and on the same floor.
            if !joined.setAside.isEmpty {
                let extras = await MainActor.run { () -> [String: Any] in
                    var out: [String: Any] = [:]
                    let mine = main < self.partAxes.count ? self.partAxes[main] : main
                    out["trackedLevel"] = main < levels.count ? levels[main] : 0
                    out["axes"] = mine
                    if let h = self.axesHeadings[mine] { out["heading"] = h }
                    return out
                }
                for alone in joined.setAside { pieces.append((alone, main < levels.count ? levels[main] : 0, extras)) }
            }
            for key in order where key != main {
                guard let rooms = groups[key], rooms.contains(where: { !$0.walls.isEmpty }),
                      let built = await ScanViewController.joinRobustly(rooms)?.structure else { continue }
                // Outdoor areas and glass marked during this part travel with it, in its own axes.
                let extras = await MainActor.run { () -> [String: Any] in
                    var out = self.extras(forPart: key)
                    // The floor this part was scanned on and the axes it was scanned in.
                    let mine = key < self.partAxes.count ? self.partAxes[key] : key
                    out["trackedLevel"] = key < levels.count ? levels[key] : 0
                    out["axes"] = mine
                    if let h = self.axesHeadings[mine] { out["heading"] = h }
                    return out
                }
                pieces.append((built, key < levels.count ? levels[key] : 0, extras))
            }
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).usdz")
            try structure.export(to: tmp)
            let usdz = try? Data(contentsOf: tmp)
            try? FileManager.default.removeItem(at: tmp)
            let heading = await MainActor.run { () -> Double? in
                let mainAxes = main < self.partAxes.count ? self.partAxes[main] : 0
                return self.axesHeadings[mainAxes] ?? (mainAxes == self.axes ? self.heading : nil)
            }
            let json = try ScanSession.wrap(structure: structure, heading: heading, pieces: pieces, notes: notes)
            await MainActor.run {
                self.completing = false
                // The scan stays marked as unsaved until a home is made from it or the user discards it.
                self.session.finished(json: json, usdz: usdz)
            }
        } catch {
            // Saving the joined model failed: carry on with the rooms as scanned rather than stopping.
            var raw = notes
            raw["joinedRaw"] = true
            let json = try? ScanSession.wrapRooms(everything, heading: nil, notes: raw)
            await MainActor.run {
                self.completing = false
                if let json {
                    self.session.finished(json: json, usdz: nil)
                } else {
                    self.session.phase = .failed("Nothing usable was scanned yet. Resume and walk the walls of a room.")
                }
            }
        }
    }

    // MARK: North

    /// Records which compass bearing RoomPlan's −Z points at, from the first steady frame
    /// where the compass has a reading. The phone's heading is the way the camera faces, so the
    /// camera's own angle from −Z is taken off.
    private func noteHeading(_ frame: ARFrame) {
        guard case .normal = frame.camera.trackingState,
              let compass = session.place.headingDegrees else { return }
        // Each compass reading is used once, and a poor one (near steel, appliances) is left out.
        let count = session.place.headingCount
        guard count != headingSeen else { return }
        headingSeen = count
        let accuracy = session.place.headingAccuracy
        guard accuracy <= 45 else { return }
        let back = frame.camera.transform.columns.2
        let fx = -Double(back.x), fz = -Double(back.z)
        guard (fx * fx + fz * fz) > 0.25 else { return } // phone pointing at floor or ceiling
        let cameraFromMinusZ = atan2(fx, -fz) * 180 / .pi  // clockwise, seen from above
        let reading = (compass - cameraFromMinusZ) * .pi / 180
        let weight = 1 / max(5, accuracy)
        headingSum.x += sin(reading) * weight
        headingSum.y += cos(reading) * weight
        guard abs(headingSum.x) + abs(headingSum.y) > 1e-9 else { return }
        var h = atan2(headingSum.x, headingSum.y) * 180 / .pi
        h = h.truncatingRemainder(dividingBy: 360)
        heading = h < 0 ? h + 360 : h
        axesHeadings[axes] = heading
    }

    // MARK: Each floor's own start

    /// The first steady point on a floor is its start. Only that floor's start is compared against;
    /// another floor's start never is, so finishing upstairs never asks for a walk back down.
    private func noteFloorStart(_ p: SIMD3<Float>) {
        guard trackingNormal, running, !session.betweenFloors else { return }
        let level = session.level
        let here = Vec3(Double(p.x), Double(p.y), Double(p.z))
        let now = CACurrentMediaTime()
        if session.climbing {
            // On the stairs: only "Walk back to the pin first" can come up.
            followLoop(level: level, here: here, now: now)
            return
        }
        if floorStarts.note(level: level, here: here) {
            floorLoop.start(level: level, at: now)
            session.floorTip = true
            let shown = level
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                guard let self, self.session.level == shown else { return }
                self.session.floorTip = false
            }
        }
        let back = floorStarts.isBack(level: level, here: here)
        let away = floorStarts.isAway(level: level, here: here)
        if session.backAtFloorStart != back { session.backAtFloorStart = back }
        if session.awayFromFloorStart != away { session.awayFromFloorStart = away }
        showFloorPin()
        followLoop(level: level, here: here, now: now)
    }

    private var lastLoopAt: CFTimeInterval = 0

    /// The pin of the floor on the map, where that floor's walk started.
    private func showFloorPin() {
        let pin = floorStarts.starts[session.mapLevel].map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.z)) }
        if session.map.start != pin { session.map.start = pin }
    }

    /// "Floor done" once the floor is walked and the phone is back at its pin; "Walk back to the pin
    /// first" once if the phone heads up the stairs before that.
    private func followLoop(level: Int, here: Vec3, now: CFTimeInterval) {
        guard now - lastLoopAt >= 0.5 else { return }
        lastLoopAt = now
        let floorHeight = tracker.heights[level] ?? (here.y - 1.4)
        let up = (fusion.height ?? floorHeight) - floorHeight > 0.6
        let prompt = floorLoop.update(level: level, time: now, distance: floorStarts.distance(level: level, here: here), climbingUp: up)
        switch prompt {
        case .floorDone?:
            levelLog.append(String(format: "%.0fs %@ done: back at its start", now - stretchBegan, tracker.name(level)))
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            session.floorDone = true
        case .walkBackFirst?:
            session.walkBackFirst = true
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                self?.session.walkBackFirst = false
            }
        case nil:
            break
        }
    }

    // MARK: Coaching

    private func trackSpeed(_ frame: ARFrame) {
        let c = frame.camera.transform.columns.3
        let p = SIMD3<Float>(c.x, c.y, c.z)
        if origin == nil { origin = p }
        noteFloorStart(p)
        if let last = lastCamera, let stamp = lastStamp {
            let dt = frame.timestamp - stamp
            if dt > 0.08 {
                speed = simd_distance(p, last) / Float(dt)
                lastCamera = p
                lastStamp = frame.timestamp
            }
        } else {
            lastCamera = p
            lastStamp = frame.timestamp
        }
    }

    private func noteTracking(_ frame: ARFrame) {
        switch frame.camera.trackingState {
        case .normal:
            trackingNormal = true
            publishCoach()
        case .limited(let reason):
            trackingNormal = false
            switch reason {
            case .excessiveMotion: session.coach = CoachCopy.slower
            case .insufficientFeatures: session.coach = cueBudget.next(wanted: .stepBack, now: CACurrentMediaTime())?.rawValue ?? ""
            case .relocalizing: session.coach = CoachCopy.relocalize
            case .initializing: session.coach = CoachCopy.move
            @unknown default: session.coach = CoachCopy.slower
            }
        case .notAvailable:
            trackingNormal = false
            session.coach = CoachCopy.relocalize
        }
    }

    private var darkSeen = false
    private var darkWatch = DarkWatch()
    /// "Dark walls", "Lost its place", "Low Power Mode": one short tip on the coach pill for a few seconds.
    private var darkWalls = DarkWallWatch()
    private let shotDrawer = QuestionShotDrawer()
    private var tips = TipTimer()
    private var lumaAt: CFTimeInterval = 0
    private var lowBatteryPaused = false
    private var batterySaved = false
    /// When the app went to the background mid-scan (a call, another app, the screen locked).
    private var backgroundAt: Date?

    /// The room cue the scan would show now, if any.
    private func wantedCue() -> ScanCue? {
        switch instruction {
        case .moveAwayFromWall, .lowTexture: return .stepBack
        case .turnOnLight: return .dark
        default: break
        }
        if darkSeen { return .dark }
        if glassAhead { return .glass }
        if let box = roomBox, max(box.max.x - box.min.x, box.max.y - box.min.y) >= 6 { return .bigRoom }
        return nil
    }

    private var storageCheckedAt = Date.distantPast
    private var storageVerdict = CaptureGuard.Verdict.ok

    private func noteConditions(_ frame: ARFrame) {
        var notes: [String] = []
        // Darkness is one of the room cues (see wantedCue), not a standing warning.
        // Low light for over two seconds: "Turn the lights on" on the pill, said once a room (DarkWatch).
        darkSeen = darkWatch.note(intensity: (frame.lightEstimate?.ambientIntensity).map { Double($0) }, now: CACurrentMediaTime())
        if darkSeen, running, darkWatch.shouldSpeak() { CoachSpeaker.shared.offerSpoken(DarkWatch.line) }
        // Matte black walls in a lit room: the picture's middle is dark and the scanner finds few walls (once a second).
        let now = CACurrentMediaTime()
        if running, now - lumaAt >= 1 {
            lumaAt = now
            let luma = Self.middleLuma(frame.capturedImage)
            let ambient = (frame.lightEstimate?.ambientIntensity).map { Double($0) }
            if darkWalls.note(luma: luma, ambient: ambient, walls: session.wallCount, now: now) { tips.show(DarkWallWatch.line, now: now) }
        }
        let battery = UIDevice.current.batteryLevel
        if battery >= 0, battery < 0.2 { notes.append(CoachCopy.battery) }
        // Under 10% and not charging: pause and save while there is power to do it properly.
        let charging = UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
        switch CaptureGuard.batteryWhileScanning(level: Double(battery), charging: charging) {
        case .stop:
            if running, !completing, !lowBatteryPaused {
                lowBatteryPaused = true
                pauseByUser(CaptureGuard.batteryStopLine)
            }
        case .save:
            // Under 15%: everything so far to disk once, so a flat phone loses nothing.
            if !batterySaved {
                batterySaved = true
                saveNow()
            }
        case .fine:
            break
        }
        // Heat says nothing here: serious is handled quietly, critical pauses with its own card.
        // Free space is looked at every ten seconds: a warning first, then a pause that saves the scan.
        if Date().timeIntervalSince(storageCheckedAt) > 10 {
            storageCheckedAt = Date()
            storageVerdict = CaptureGuard.storageWhileScanning(freeBytes: DeviceReadiness.freeBytes)
            if storageVerdict.blocks, running, !completing {
                pauseByUser(storageVerdict.message ?? "Storage is full. The scan has been paused and saved.")
            }
        }
        if let line = storageVerdict.message { notes.insert(line, at: 0) }
        session.warning = notes.first
    }

    /// "Move iPhone to start" until the phone moves, one short tip, then quiet unless needed.
    private func publishCoach() {
        if case .slowDown = instruction {
            session.coach = CoachCopy.slow
            return
        }
        if let tip = tips.current(CACurrentMediaTime()) {
            session.coach = tip
            return
        }
        // The four room cues: one at a time, each at most twice a room.
        if let cue = cueBudget.next(wanted: wantedCue(), now: CACurrentMediaTime()) {
            session.coach = cue.rawValue
            return
        }
        if speed > 0.7 {
            session.coach = CoachCopy.slower
            return
        }
        guard trackingNormal else { return }
        if session.climbing || session.nearby.contains("stairs") {
            session.coach = CoachCopy.onStairs
            return
        }
        let moved = lastCamera.flatMap { p in origin.map { simd_distance(p, $0) > 0.25 } } ?? false
        if !moved {
            session.coach = CoachCopy.move
            return
        }
        if !shownTip {
            shownTip = true
            tipUntil = Date().addingTimeInterval(4)
            session.coach = CoachCopy.brief
            return
        }
        if let tipUntil, Date() < tipUntil { return }
        session.coach = ""
    }

    /// The room scanner stopped by itself. What it had is already saved (above); say why in one line
    /// and carry on with the next room. Only a phone that can't scan, or the same failure over and
    /// over, pauses instead.
    private func carryOnAfter(_ error: Error) {
        // A stop the app asked for (pause, background, cancel) has already said what happened.
        guard running, !cancelled, !completing, !interrupted else { return }
        let verdict = Self.stretchError(error)
        logHeat(session.heatLevel.name, "room scanner stopped: \(verdict.kind); " + (verdict.carryOn ? "carried on" : "paused"))
        running = false
        stopDisplayLink()
        session.video.pause()
        if verdict.carryOn, errorRestarts < 3 {
            errorRestarts += 1
            // The camera still knows where it is: the next capture carries on in the same place, nothing to walk back to.
            let tracking = trackingNormal && lostSince == nil
            if let tip = ScanTips.afterStop(kind: verdict.kind, tracking: tracking) { tips.show(tip, now: CACurrentMediaTime()) }
            // Said at most once a minute: a warm phone can stop the scanner several times in a row.
            let now = CACurrentMediaTime()
            if now - lastErrorTick >= 60 {
                lastErrorTick = now
                showSavedTick(ScanTips.stopLine(kind: verdict.kind, line: verdict.line, tracking: tracking))
            }
            pendingTick = nil
            quietRestart = true
            keepSafetyCopy = true
            resume()
        } else {
            // Paused with the camera still running: the screen stays on, dimmed, so it keeps its place.
            pausedAwake = true
            if session.heatLevel >= .critical { session.heatPaused = true }
            checkpoint()
            keepWorldMap()
            UIApplication.shared.isIdleTimerDisabled = true
            ScreenCare.dim(true)
            session.phase = .paused(verdict.carryOn ? verdict.line + " Your scan is saved." : verdict.line)
            session.coach = CoachCopy.relocalize
        }
    }

    /// What a room scanner error means, read from its name so every iOS version compiles.
    nonisolated static func stretchError(_ error: Error) -> (kind: String, line: String, carryOn: Bool) {
        let text = (String(describing: error) + " " + error.localizedDescription).lowercased()
        if text.contains("devicenotsupported") || text.contains("not supported") {
            return ("deviceNotSupported", "This iPhone can't scan rooms. Rooms scanned so far are saved.", false)
        }
        if text.contains("exceedscenesizelimit") || text.contains("size limit") {
            return ("exceedSceneSizeLimit", "That space was too big for one go. Saved — carrying on with the next part.", true)
        }
        if text.contains("worldtrackingfailure") || text.contains("tracking") {
            return ("worldTrackingFailure", "The camera lost its place. Saved — point at somewhere you scanned to carry on.", true)
        }
        if text.contains("insufficientfeatures") || text.contains("feature") || text.contains("light") {
            return ("insufficientFeatures", "Too little to see here. Saved — step back so the floor and furniture are in view.", true)
        }
        if text.contains("hot") || text.contains("thermal") {
            // deviceTooHot: the stretch so far is saved and the next one starts on the same camera session.
            // The heat watch rests the scan by itself if the phone keeps warming.
            return ("deviceTooHot", "The phone is warm. Saved — carrying on.", true)
        }
        return ("other", "The scanner stopped. Saved — carrying on.", true)
    }

    /// Mean brightness (0–1) of the middle half of the camera picture, from a sparse grid of its luma plane.
    nonisolated static func middleLuma(_ image: CVPixelBuffer) -> Double? {
        guard CVPixelBufferGetPlaneCount(image) >= 1 else { return nil }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return nil }
        let w = CVPixelBufferGetWidthOfPlane(image, 0), h = CVPixelBufferGetHeightOfPlane(image, 0)
        let row = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        guard w > 8, h > 8 else { return nil }
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var total = 0, count = 0
        for j in 0..<18 {
            let y = h / 4 + j * (h / 2) / 18
            for i in 0..<24 {
                let x = w / 4 + i * (w / 2) / 24
                total += Int(bytes[y * row + x])
                count += 1
            }
        }
        return count == 0 ? nil : Double(total) / Double(count) / 255
    }

    private static func friendly(_ error: Error) -> String {
        let text = error.localizedDescription.lowercased()
        if text.contains("hot") || text.contains("thermal") { return CoachCopy.hot }
        if text.contains("light") || text.contains("feature") { return CoachCopy.dark }
        return "Tracking was lost. Your scan is still here."
    }

    // MARK: Mesh drawing

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tickMesh))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 12, preferred: 10)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func tickMesh() {
        guard running, let frame = arSession.currentFrame else { return }
        let now = CACurrentMediaTime()
        notePlace(frame, now: now)
        watchTracking(frame, now: now)
        var good = false
        if case .normal = frame.camera.trackingState { good = true }
        trackingNormal = good
        watchForBlack(frame, tracking: good, now: now)
        // The room scanner is resting (lost place, or between floors): the camera is watched, nothing else.
        guard running, !roomResting else {
            labeller.hide(session.betweenFloors ? "between floors" : "room scanner resting: finding its place", now: now)
            tickPhone(frame, now: now)
            return
        }
        guard good else {
            // Nothing is drawn over the camera while it doesn't know where it is. A blip (a plain wall, a quick turn)
            // under `overlayGrace` leaves it all as it is: clearing and redrawing on every blip was the flicker.
            let since = weakSince ?? now
            weakSince = since
            if now - since >= Self.overlayGrace {
                // Hidden, not cleared: it shows again as it was the moment the camera finds its place.
                hideMesh(true)
                for e in savedEntities where e.isEnabled { e.isEnabled = false }
                for pin in markPins.values where !pin.isHidden { pin.isHidden = true }
            }
            // The chips stay put for a moment: a quick sweep or a plain wall is not worth hiding them for.
            labeller.trackingWeak(now: now)
            tickPhone(frame, now: now)
            return
        }
        weakSince = nil
        if meshHidden { hideMesh(false) }
        // Only while the scan is in its own first axes: a later part has axes of its own.
        if axes == 0 {
            if let every = meshEvery {
                meshGrid.ingest(frame.anchors.compactMap { $0 as? ARMeshAnchor }, now: now, every: every)
            }
        }
        if scanningSince == nil { scanningSince = now }
        watchStretch(frame, now: now)
        guard running else { return }
        // Outside needs the camera to have been steady for a while, and is never guessed on the stairs.
        yard.blocked = saidInside || session.climbing || now - lastTrackingProblem < 8
        yard.brightness = frame.lightEstimate.map { Double($0.ambientIntensity) }
        yard.tick(frame, now: now, session: session, tracking: trackingNormal)
        tickOutdoorAI(frame, now: now)
        // Out of the house or back in: the stretch is cut there, with no question asked, so a capture is
        // all inside or all outside. Outside captures never join the house's walls.
        if session.outside != wasOutside {
            wasOutside = session.outside
            if running, !roomResting, !completing, now - stretchBegan > 2 {
                roomCuts.append(["t": Int(scanStartedAt.map { Date().timeIntervalSince($0) } ?? 0), "why": "\(StretchWatch.Cut.outdoors)"])
                pendingTick = nil
                quietRestart = true
                quietCoverUntil = now + 8
                watchQuietly(seconds: 8)
                keepSafetyCopy = true
                restartAfterEnd = true
                running = false
                stopDisplayLink()
                stopRoom(pauseAR: false, keepDrawn: true)
                return
            }
        }
        placePins(frame)
        tickLabels(frame, now: now)
        showSavedRooms()
        if lowPower {
            // Only when the scan itself is paused for heat: the wireframe stays on at every other heat level.
            tickPhone(frame, now: now)
            return
        }
        enableMeshIfNeeded()
        tickPhone(frame, now: now)
        drawMesh(frame, now: now)
        // The triangles near the phone, kept now and then as the scan file's fallback mesh (nothing drawn from them).
        if now - lastWireAt > Self.meshKeepEvery {
            lastWireAt = now
            let anchors = frame.anchors.compactMap { $0 as? ARMeshAnchor }
            if !anchors.isEmpty {
                let eye = frame.camera.transform.columns.3
                let nearby = anchors.filter { a in
                    let c = a.transform.columns.3
                    return simd_distance(SIMD3<Float>(c.x, c.y, c.z), SIMD3<Float>(eye.x, eye.y, eye.z)) < 5
                }
                cachedTriangles = LidarMesh.triangles(from: nearby.isEmpty ? anchors : nearby, limit: 12_000)
            }
        }
    }

    /// Seconds between reads of the mesh kept as the scan file's fallback.
    private static let meshKeepEvery: Double = 4
    /// How far from the phone the green mesh is shown (pieces further away are hidden, not dropped).
    private static let meshReach: Float = 6
    /// Pieces rebuilt on one tick (10 a second): the work is spread out so no single frame is heavy.
    private static let piecesPerTick = 2
    /// Triangles read from one piece at most.
    private static let pieceTriangles = 4_000

    /// The green mesh, kept up to date a piece (one ARMeshAnchor) at a time: new pieces first, then the ones
    /// that changed longest ago, two a tick at most, each no more often than `wireEvery` (every 3 s when hot).
    /// Each piece follows its anchor every tick, so it never swims, and nothing is ever cleared and redrawn
    /// all at once: the mesh grows smoothly over a continuous camera picture.
    private func drawMesh(_ frame: ARFrame, now: CFTimeInterval) {
        let anchors = frame.anchors.compactMap { $0 as? ARMeshAnchor }
        let eye4 = frame.camera.transform.columns.3
        let eye = SIMD3<Float>(eye4.x, eye4.y, eye4.z)
        var present = Set<UUID>()
        var due: [(anchor: ARMeshAnchor, order: Double)] = []
        for anchor in anchors {
            present.insert(anchor.identifier)
            let c = anchor.transform.columns.3
            let distance = simd_distance(SIMD3<Float>(c.x, c.y, c.z), eye)
            let near = distance < Self.meshReach
            if let piece = meshPieces[anchor.identifier] {
                let place = Transform(matrix: anchor.transform)
                piece.wire.transform = place
                piece.fill.transform = place
                if piece.wire.isEnabled != near { piece.wire.isEnabled = near; piece.fill.isEnabled = near }
                guard near, anchor.geometry.faces.count != piece.faces, now - piece.builtAt >= wireEvery else { continue }
                due.append((anchor, piece.builtAt + Double(distance)))
            } else if near {
                due.append((anchor, -1_000 + Double(distance)))
            }
        }
        for (id, piece) in meshPieces where !present.contains(id) {
            piece.wire.removeFromParent()
            piece.fill.removeFromParent()
            meshPieces[id] = nil
        }
        due.sort { $0.order < $1.order }
        for item in due.prefix(Self.piecesPerTick) { buildPiece(item.anchor, now: now) }
    }

    private func buildPiece(_ anchor: ARMeshAnchor, now: CFTimeInterval) {
        let piece: MeshPiece
        if let existing = meshPieces[anchor.identifier] {
            piece = existing
        } else {
            piece = MeshPiece()
            piece.wire.transform = Transform(matrix: anchor.transform)
            piece.fill.transform = Transform(matrix: anchor.transform)
            meshRoot.addChild(piece.fill)
            meshRoot.addChild(piece.wire)
            meshPieces[anchor.identifier] = piece
        }
        piece.builtAt = now
        piece.faces = anchor.geometry.faces.count
        let triangles = LidarMesh.triangles(from: [anchor], limit: Self.pieceTriangles, inWorld: false)
        guard !triangles.isEmpty else { return }
        // The new shape replaces the old on the same entity, so there is never a frame without it.
        if let mesh = try? MeshResource.generate(from: LidarMesh.wireDescriptors(triangles: triangles)) {
            piece.wire.model = ModelComponent(mesh: mesh, materials: [wireMaterial])
        }
        if let mesh = try? MeshResource.generate(from: LidarMesh.fillDescriptors(triangles: triangles)) {
            piece.fill.model = ModelComponent(mesh: mesh, materials: [fillMaterial])
        }
        piece.wire.isEnabled = !meshHidden
        piece.fill.isEnabled = !meshHidden
    }

    /// Hides or shows everything drawn over the camera for the room, as it is, without redrawing it.
    private func hideMesh(_ hidden: Bool) {
        guard hidden != meshHidden else { return }
        meshHidden = hidden
        for piece in meshPieces.values {
            piece.wire.isEnabled = !hidden
            piece.fill.isEnabled = !hidden
        }
        for e in liveWallEntities { e.isEnabled = !hidden }
    }

    /// Whether the camera knows where it is. After a pause it has to recognise somewhere already scanned.
    private func notePlace(_ frame: ARFrame, now: CFTimeInterval) {
        var finding = false
        if case .limited(let reason) = frame.camera.trackingState, case .relocalizing = reason { finding = true }
        if finding {
            if findingSince == nil { findingSince = now }
            if !session.findingPlace { session.findingPlace = true }
            if let since = findingSince, now - since > 10, !session.placeLost { session.placeLost = true }
            if let since = findingSince, now - since > ThermalPolicy.relocaliseSeconds {
                // Couldn't find the old place: carry on as a new part. Nothing earlier is dropped; the
                // parts are fitted together when the plan is built.
                logHeat(session.heatLevel.name, "couldn't find the old place in 20 s: new part")
                // Carrying on a home: it is placed by its door instead (AddToScan.doorPlacement).
                homeMapMode = false
                startNewPart()
            }
        } else if session.findingPlace {
            if case .normal = frame.camera.trackingState {
                findingSince = nil
                session.findingPlace = false
                session.placeLost = false
                relocalised += 1
                if homeMapMode {
                    homeMapMode = false
                    session.homeFound = true
                    showSavedTick("Found where you scanned before")
                }
            }
        }
    }

    private func tickPhone(_ frame: ARFrame, now: CFTimeInterval) {
        if now - lastPhoneAt >= 0.5 {
            lastPhoneAt = now
            let t = frame.camera.transform
            let here = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
            lastHere = here
            let facing = atan2(-Double(t.columns.2.z), -Double(t.columns.2.x))
            if trackingNormal {
                let pose = ScanPose(x: Double(here.x), z: Double(here.z), y: Double(here.y), facing: facing)
                if let carry = carrying {
                    carrying = nil
                    carryWalls(carry.walls, from: carry.from, to: pose)
                }
                lastGoodPose = pose
            }
            // The small map's own redraw is kept to once a second.
            let mapDue = now - lastMapPhoneAt >= ThermalPolicy.coolRedraw
            if mapDue {
                lastMapPhoneAt = now
                session.map.phoneY = CGFloat(here.y)
            }
            if levelFloors[session.level] == nil, !session.climbing, trackingNormal {
                levelFloors[session.level] = here.y - 1.4
                if session.mapLevel == session.level { session.map.floorY = CGFloat(here.y - 1.4) }
            }
            if levelBaro[session.level] == nil, !session.climbing, trackingNormal, let b = baro { levelBaro[session.level] = b }
            // The floor is followed from the phone's height, carried across lost places by the barometer.
            let fresh = axesJustReset && trackingNormal
            if fresh { axesJustReset = false }
            _ = fusion.feed(ar: Double(here.y) - 1.4, tracking: trackingNormal, baro: baro, time: now, newAxes: fresh)
            if rebaseFloors, trackingNormal, let fused = fusion.height {
                // Carried on in new axes after the app closed: the floor the phone is on is where it stands now.
                rebaseFloors = false
                tracker.rebase(currentFloorAt: fused)
            }
            if trackingNormal, !roomResting, session.outdoorMode == nil, let fused = fusion.height {
                for event in tracker.feed(floorHeight: fused, time: now) { followFloor(event, at: here) }
            }
            showFloorQuestion(now: now)
            if session.climbing, let last = stairPath.last, simd_distance(last, here) > 0.3 { stairPath.append(here) }
            if session.outdoorMode == .walk, let last = outdoorPath.last {
                let flat = SIMD2<Float>(here.x - last.x, here.z - last.z)
                if simd_length(flat) > 0.25 { addOutdoorPoint(here) }
            }
            // The camera looks along −Z of its own axes.
            let fx = -Double(t.columns.2.x), fz = -Double(t.columns.2.z)
            if mapDue {
                session.map.phone = CGPoint(x: CGFloat(t.columns.3.x), y: CGFloat(t.columns.3.z))
                if fx * fx + fz * fz > 0.04 { session.map.facing = atan2(fz, fx) }
            }
        }
    }

    /// Puts the walls scanned before the camera started afresh back on the small map, turned and moved
    /// so the spot where the phone stopped is where it stands now. Only the map: the plan fits the parts
    /// together from their shared walls after Finish.
    private func carryWalls(_ walls: [ScanMap.Wall], from old: ScanPose, to new: ScanPose) {
        let moved = walls.map { w -> ScanMap.Wall in
            let a = ResumeCarry.carry((Double(w.a.x), Double(w.a.y)), height: Double(w.foot), from: old, to: new)
            let b = ResumeCarry.carry((Double(w.b.x), Double(w.b.y)), height: Double(w.foot), from: old, to: new)
            return ScanMap.Wall(a: CGPoint(x: a.x, y: a.z), b: CGPoint(x: b.x, y: b.z), foot: CGFloat(a.height))
        }
        earlierSegments = moved + earlierSegments
        session.map.walls = earlierSegments
        session.map.loose = Self.loosePoints(in: earlierSegments)
    }

    /// If RoomPlan hasn't turned on the LiDAR mesh, add it to the same session's configuration.
    private func enableMeshIfNeeded() {
        guard let config = arSession.configuration as? ARWorldTrackingConfiguration else { return }
        // RoomPlan sets up the camera itself when each room starts. Once per room, the small 30 fps
        // format is asked for again if RoomPlan chose another (folded into the labelled-mesh request).
        var wantFormat = false
        if !formatAsked, let format = Self.scanVideoFormat {
            formatAsked = true
            if !Self.sameFormat(config.videoFormat, format) {
                config.videoFormat = format
                wantFormat = true
            }
        }
        // RoomPlan's own mesh has no labels. Ask once for the labelled one.
        if !askedForLabels, config.sceneReconstruction.contains(.mesh),
           !config.sceneReconstruction.contains(.meshWithClassification),
           ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            askedForLabels = true
            config.sceneReconstruction.insert(.meshWithClassification)
            if wantFormat { coverCamera() }
            arSession.run(config, options: [])
            return
        }
        if wantFormat {
            // A new camera format restarts the camera: the last picture is held so it never flashes black.
            coverCamera()
            arSession.run(config, options: [])
            logHeat(session.heatLevel.name, "camera format set to " + cameraFormatName)
            return
        }
        if config.sceneReconstruction.contains(.mesh) || !cachedTriangles.isEmpty {
            if !occlusionOn {
                arView.environment.sceneUnderstanding.options = [.occlusion]
                occlusionOn = true
            }
            return
        }
        let now = CACurrentMediaTime()
        guard meshAttempts < 3, now - lastMeshAttempt > 1.5 else { return }
        meshAttempts += 1
        lastMeshAttempt = now
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            config.sceneReconstruction.insert(.meshWithClassification)
            askedForLabels = true
        } else {
            config.sceneReconstruction.insert(.mesh)
        }
        arSession.run(config, options: [])
    }

    /// The walls of every room saved so far in the camera's present axes, as a green outline on top
    /// of the camera (rooms saved in other axes stay on the small map). Redrawn only when a room is
    /// saved or the axes change; shown again as soon as the camera knows where it is.
    private func showSavedRooms() {
        for e in savedEntities where !e.isEnabled { e.isEnabled = true }
        guard savedDrawn.rooms != rooms.count || savedDrawn.axes != axes else { return }
        savedDrawn = (rooms.count, axes)
        var segments: [(SIMD3<Float>, SIMD3<Float>)] = []
        for (i, room) in rooms.enumerated() {
            let part = i < roomParts.count ? roomParts[i] : 0
            let roomAxes = part < partAxes.count ? partAxes[part] : 0
            guard roomAxes == axes else { continue }
            for wall in room.walls {
                segments += LidarMesh.wallOutline(transform: wall.transform, width: wall.dimensions.x, height: wall.dimensions.y)
            }
        }
        for e in savedEntities { e.removeFromParent() }
        savedEntities.removeAll()
        guard !segments.isEmpty else { return }
        for d in LidarMesh.ribbonDescriptors(segments, halfWidth: 0.009) {
            guard let mesh = try? MeshResource.generate(from: [d]) else { continue }
            let entity = ModelEntity(mesh: mesh, materials: [savedMaterial])
            meshRoot.addChild(entity)
            savedEntities.append(entity)
        }
        session.savedRooms = rooms.count
    }

    private func clearMesh() {
        cachedTriangles = []
        for piece in meshPieces.values {
            piece.wire.removeFromParent()
            piece.fill.removeFromParent()
        }
        meshPieces.removeAll()
        meshHidden = false
        clearLiveWalls()
    }

    private func clearLiveWalls() {
        for e in liveWallEntities { e.removeFromParent() }
        liveWallEntities.removeAll()
    }

    /// The room being scanned, over the camera: its walls as a thin white outline while there are gaps, and
    /// solid green walls with a green floor once they close round the user. The first time a room closes:
    /// "Room done" on the pill at the top and a soft tap. Redrawn no more often than the wireframe (every 3 s
    /// when the phone is hot), never while paused for heat.
    private func showLiveWalls(_ walls: [(transform: simd_float4x4, size: SIMD3<Float>, sure: Bool)], eye: Point2?, now: CFTimeInterval) {
        guard running, !lowPower, now - lastLiveWallsAt >= wireEvery else { return }
        lastLiveWallsAt = now
        let live = walls.map { (transform: $0.transform, size: $0.size) }
        var segments: [RoomClosure.Segment] = []
        var kept: [Int] = []
        for (i, w) in live.enumerated() {
            let c = w.transform.columns.3, x = w.transform.columns.0
            let axis = SIMD2<Float>(x.x, x.z)
            let len = simd_length(axis)
            guard len > 0.0001, w.size.x > 0.15 else { continue }
            let half = axis / len * (w.size.x / 2)
            segments.append(RoomClosure.Segment(Point2(Double(c.x - half.x), Double(c.z - half.y)),
                                                Point2(Double(c.x + half.x), Double(c.z + half.y))))
            kept.append(i)
        }
        let closed = RoomClosure.isClosed(segments, around: eye)
        if closed, let outline = RoomClosure.outline(segments, around: eye) {
            // Remember the room once; a room already remembered (its middle inside an earlier one) is replaced.
            let middle = RoomClosure.centre(outline)
            doneOutlines.removeAll { RoomClosure.contains($0, middle) }
            doneOutlines.append(outline)
            if doneOutlines.count > 40 { doneOutlines.removeFirst() }
        }
        if roomDoneWatch.feed(closed: closed, room: stretches, now: now) {
            session.roomDone = true
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                self?.session.roomDone = false
            }
        }
        clearLiveWalls()
        guard !live.isEmpty else { return }
        // A wall is done (green) when the scanner is sure of it or it is a side of a room that has closed;
        // it stays green when the user walks on. Only walls still being worked out are thin outlines.
        var done: [(transform: simd_float4x4, size: SIMD3<Float>)] = []
        var open: [(transform: simd_float4x4, size: SIMD3<Float>)] = []
        for (k, i) in kept.enumerated() {
            let seg = segments[k]
            let onRoom = doneOutlines.contains { RoomClosure.lies(seg, on: $0, within: 0.35) }
            if walls[i].sure || onRoom { done.append(live[i]) } else { open.append(live[i]) }
        }
        var drawn: [(MeshDescriptor, UnlitMaterial)] = []
        for d in LidarMesh.wallPanels(done) { drawn.append((d, liveWallMaterial)) }
        var doneEdges: [(SIMD3<Float>, SIMD3<Float>)] = []
        for w in done { doneEdges += LidarMesh.wallOutline(transform: w.transform, width: w.size.x, height: w.size.y) }
        for d in LidarMesh.ribbonDescriptors(doneEdges, halfWidth: 0.01) { drawn.append((d, liveEdgeMaterial)) }
        var openEdges: [(SIMD3<Float>, SIMD3<Float>)] = []
        for w in open { openEdges += LidarMesh.wallOutline(transform: w.transform, width: w.size.x, height: w.size.y) }
        for d in LidarMesh.ribbonDescriptors(openEdges, halfWidth: 0.006) { drawn.append((d, liveOpenMaterial)) }
        let floorY = live.map { $0.transform.columns.3.y - $0.size.y / 2 }.min() ?? 0
        for outline in doneOutlines {
            let points = outline.map { SIMD2<Float>(Float($0.x), Float($0.y)) }
            for d in LidarMesh.floorFill(points, triangles: RoomClosure.triangles(outline), y: floorY) { drawn.append((d, liveFloorMaterial)) }
        }
        for (d, material) in drawn {
            guard let mesh = try? MeshResource.generate(from: [d]) else { continue }
            let entity = ModelEntity(mesh: mesh, materials: [material])
            entity.isEnabled = !meshHidden
            meshRoot.addChild(entity)
            liveWallEntities.append(entity)
        }
    }

    // MARK: Crash safety

    nonisolated static var partialURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("partial-scan.room")
    }

    nonisolated static var usedMark: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("partial-scan.recovered")
    }

    nonisolated static var checkpointURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("scan-checkpoint.json")
    }

    /// Writes every stretch scanned so far, off the main thread. The newest write wins.
    nonisolated private static var checkpointPartsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("scan-checkpoint-parts.json")
    }

    /// Which part of the walk each saved stretch belongs to, and the level each part started on.
    /// Also the heat log so far and where the phone last stood, so a scan carried on after the app
    /// closed keeps its log and can line its old walls up on the small map.
    struct CheckpointParts: Codable {
        var parts: [Int]
        var levels: [Int]
        var axes: [Int]?
        var heat: [HeatLogEntry]?
        var pose: ScanPose?
        /// The floors (tracker, pins, heights), so a scan carried on keeps its floor names.
        var floors: ScanFloorsSaved?
        /// What the user corrected while scanning (live labels, answers, held-on names).
        var corrections: [ScanCorrection]?
        /// When each thing was first and last seen, in seconds into the scan video.
        var seenAt: [String: [Double]]?
    }

    nonisolated static func checkpointSide() -> CheckpointParts? {
        (try? Data(contentsOf: checkpointPartsURL)).flatMap { try? JSONDecoder().decode(CheckpointParts.self, from: $0) }
    }

    /// The camera's map of the place, written beside the rooms.
    nonisolated private static var worldMapURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("scan-checkpoint-worldmap.arexperience")
    }

    nonisolated static func saveWorldMap(_ map: ARWorldMap) {
        scanCheckpointQueue.async {
            guard let data = try? NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true) else { return }
            try? data.write(to: worldMapURL, options: .atomic)
        }
    }

    // MARK: A home's map, for "Add to this scan" another day

    nonisolated private static func homeMapURL(_ id: UUID, _ ext: String) -> URL {
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("home-maps", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(id.uuidString + "." + ext)
    }

    /// Keeps the scan's map of the place, and the transform its plan was made with, with the home just made.
    nonisolated static func keepHomeMap(for id: UUID, transform: PlanTransform) {
        scanCheckpointQueue.async {
            let fm = FileManager.default
            guard fm.fileExists(atPath: worldMapURL.path) else { return }
            let to = homeMapURL(id, "arexperience")
            try? fm.removeItem(at: to)
            try? fm.copyItem(at: worldMapURL, to: to)
            if let data = try? JSONEncoder().encode(transform) { try? data.write(to: homeMapURL(id, "json"), options: .atomic) }
        }
    }

    nonisolated static func homeMap(for id: UUID) -> ARWorldMap? {
        guard let data = try? Data(contentsOf: homeMapURL(id, "arexperience")) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data)
    }

    nonisolated static func homeTransform(for id: UUID) -> PlanTransform? {
        guard let data = try? Data(contentsOf: homeMapURL(id, "json")) else { return nil }
        return try? JSONDecoder().decode(PlanTransform.self, from: data)
    }

    nonisolated static func savedWorldMapFromDisk() -> ARWorldMap? {
        guard let data = try? Data(contentsOf: worldMapURL) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data)
    }

    /// True when a scan was cut short by the app closing and its rooms can be scanned on from.
    nonisolated static var canCarryOnSavedScan: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: checkpointURL.path) && !fm.fileExists(atPath: pendingJSON.path)
            && !fm.fileExists(atPath: usedMark.path)
    }

    /// Set when the user taps Discard. The scan's files stay for 7 days so a discard by mistake can be undone.
    nonisolated private static var discardedMark: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("scan-discarded.mark")
    }

    /// Discard without losing anything for a week: the scan is hidden, not deleted.
    nonisolated static func discardSoftly() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let any = [partialURL, checkpointURL, docs.appendingPathComponent("pending-scan.json")].contains { fm.fileExists(atPath: $0.path) }
        guard any else { return }
        try? Data().write(to: discardedMark)
        try? Data().write(to: usedMark)
    }

    /// True for 7 days after Discard, while the discarded scan's files are still here.
    nonisolated static var hasDiscardedScan: Bool {
        let fm = FileManager.default
        guard let made = (try? fm.attributesOfItem(atPath: discardedMark.path))?[.modificationDate] as? Date else { return false }
        if Date().timeIntervalSince(made) > 7 * 24 * 3600 { forgetDiscarded(); return false }
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return [partialURL, checkpointURL, docs.appendingPathComponent("pending-scan.json")].contains { fm.fileExists(atPath: $0.path) }
    }

    /// Undoes Discard: the scan comes back as "Recover your last scan".
    nonisolated static func restoreDiscarded() {
        try? FileManager.default.removeItem(at: discardedMark)
        try? FileManager.default.removeItem(at: usedMark)
    }

    /// A new scan has started writing: the discarded one is let go for good, so it can never be recovered in its place.
    nonisolated private static func forgetDiscarded() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: discardedMark.path) else { return }
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for url in [partialURL, checkpointURL, checkpointPartsURL, worldMapURL,
                    docs.appendingPathComponent("pending-scan.json"), docs.appendingPathComponent("pending-scan.usdz")] {
            try? fm.removeItem(at: url)
        }
        try? fm.removeItem(at: discardedMark)
    }

    nonisolated static func saveCheckpoint(_ rooms: [CapturedRoom], parts: [Int] = [], levels: [Int] = [], axes: [Int]? = nil,
                                           heat: [HeatLogEntry]? = nil, pose: ScanPose? = nil, floors: ScanFloorsSaved? = nil,
                                           corrections: [ScanCorrection]? = nil, seenAt: [String: [Double]]? = nil) {
        guard !rooms.isEmpty else { return }
        scanCheckpointQueue.async {
            forgetDiscarded()
            guard let data = try? JSONEncoder().encode(rooms) else { return }
            try? data.write(to: checkpointURL, options: .atomic)
            if let side = try? JSONEncoder().encode(CheckpointParts(parts: parts, levels: levels, axes: axes, heat: heat, pose: pose, floors: floors, corrections: corrections, seenAt: seenAt)) {
                try? side.write(to: checkpointPartsURL, options: .atomic)
            }
            try? FileManager.default.removeItem(at: usedMark)
        }
    }

    nonisolated static func clearCheckpoint() {
        scanCheckpointQueue.async {
            try? FileManager.default.removeItem(at: checkpointURL)
            try? FileManager.default.removeItem(at: checkpointPartsURL)
            try? FileManager.default.removeItem(at: worldMapURL)
        }
    }

    nonisolated static func savePartial(_ data: CapturedRoomData) {
        guard let archived = try? NSKeyedArchiver.archivedData(withRootObject: data, requiringSecureCoding: true) else { return }
        forgetDiscarded()
        try? archived.write(to: partialURL, options: .atomic)
        try? FileManager.default.removeItem(at: usedMark)
    }

    nonisolated static var pendingJSON: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("pending-scan.json")
    }

    nonisolated private static var pendingUSDZ: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("pending-scan.usdz")
    }

    /// The whole finished scan, kept until it becomes a home.
    nonisolated static func savePending(json: Data, usdz: Data?) {
        forgetDiscarded()
        try? json.write(to: pendingJSON, options: .atomic)
        if let usdz { try? usdz.write(to: pendingUSDZ, options: .atomic) }
        try? FileManager.default.removeItem(at: usedMark)
    }

    /// Practice: every file the scan wrote is deleted, so nothing of it can come back as
    /// "Recover your last scan" or turn up in a home. Runs after any checkpoint still being written.
    nonisolated static func forgetPracticeScan() {
        let extra = [ScanVideoRecorder.pendingVideoURL, ScanVideoRecorder.pendingSidecarURL,
                     ScanMarkFiles.pendingFolder, OutdoorRecorder.pendingFolder]
        scanCheckpointQueue.async {
            let fm = FileManager.default
            for url in [partialURL, checkpointURL, checkpointPartsURL, worldMapURL, pendingJSON, pendingUSDZ, usedMark] + extra {
                try? fm.removeItem(at: url)
            }
        }
    }

    /// Called once a home has been made from the scan, or the user chose to discard it.
    nonisolated static func markPartialUsed() {
        try? Data().write(to: usedMark)
        try? FileManager.default.removeItem(at: pendingJSON)
        try? FileManager.default.removeItem(at: pendingUSDZ)
        clearCheckpoint()
    }

    nonisolated static var hasUnsavedPartial: Bool {
        let fm = FileManager.default
        return (fm.fileExists(atPath: partialURL.path) || fm.fileExists(atPath: pendingJSON.path)
                || fm.fileExists(atPath: checkpointURL.path))
            && !fm.fileExists(atPath: usedMark.path)
    }

    /// Joins rooms into one structure without ever giving up on the whole scan. Apple's joiner can refuse a
    /// set of rooms because of one bad room (no walls, a scrap of a stretch, a room it can't line up). So:
    /// all of them first; then only rooms with walls; then one at a time, setting aside any room that
    /// stops the join. Set-aside rooms come back on their own so they can be placed as separate pieces
    /// (they share the camera session, so they keep their place). Nil only when no room builds at all.
    nonisolated static func joinRobustly(_ rooms: [CapturedRoom]) async -> (structure: CapturedStructure, setAside: [CapturedStructure])? {
        func build(_ group: [CapturedRoom]) async -> CapturedStructure? {
            guard !group.isEmpty else { return nil }
            return try? await StructureBuilder(options: [.beautifyObjects]).capturedStructure(from: group)
        }
        let all = await build(rooms)
        if let all = all { return (all, []) }
        let walled = rooms.filter { !$0.walls.isEmpty }
        if walled.count < rooms.count {
            let some = await build(walled)
            if let some = some { return (some, []) }
        }
        var kept: [CapturedRoom] = []
        var aside: [CapturedRoom] = []
        var current: CapturedStructure?
        for room in walled {
            let grown = await build(kept + [room])
            if let grown = grown {
                kept.append(room)
                current = grown
            } else {
                aside.append(room)
            }
        }
        guard let structure = current else { return nil }
        var alone: [CapturedStructure] = []
        for room in aside {
            let one = await build([room])
            if let one = one { alone.append(one) }
        }
        return (structure, alone)
    }

    /// Joins saved stretches the way a finished scan does: the first part with walls is the plan's
    /// own axes, and a part that lost its place stays a piece of its own, fitted when the plan is built.
    nonisolated private static func joinParts(_ rooms: [CapturedRoom]) async
        -> (structure: CapturedStructure, pieces: [(structure: CapturedStructure, level: Int, extras: [String: Any])], notes: [String: Any])? {
        let side = checkpointSide()
        let parts = side?.parts ?? []
        let levels = side?.levels ?? []
        var groups: [Int: [CapturedRoom]] = [:]
        for (i, room) in rooms.enumerated() {
            groups[i < parts.count ? parts[i] : 0, default: []].append(room)
        }
        let order = groups.keys.sorted()
        let main = order.first { key in (groups[key] ?? []).contains { !$0.walls.isEmpty } } ?? order.first ?? 0
        guard let first = groups[main], let joinedMain = await joinRobustly(first) else { return nil }
        let structure = joinedMain.structure
        var pieces: [(structure: CapturedStructure, level: Int, extras: [String: Any])] = []
        for alone in joinedMain.setAside {
            var extras: [String: Any] = [:]
            if let axes = side?.axes, main < axes.count {
                extras["axes"] = axes[main]
                extras["trackedLevel"] = main < levels.count ? levels[main] : 0
            }
            pieces.append((alone, main < levels.count ? levels[main] : 0, extras))
        }
        for key in order where key != main {
            guard let group = groups[key], group.contains(where: { !$0.walls.isEmpty }),
                  let built = await joinRobustly(group)?.structure else { continue }
            var extras: [String: Any] = [:]
            if let axes = side?.axes, key < axes.count {
                // Saved with the floor and axes of each part, so a recovered scan keeps its floors apart.
                extras["axes"] = axes[key]
                extras["trackedLevel"] = key < levels.count ? levels[key] : 0
            }
            pieces.append((built, key < levels.count ? levels[key] : 0, extras))
        }
        var notes: [String: Any] = [:]
        if let axes = side?.axes, main < axes.count {
            notes["axes"] = axes[main]
            notes["trackedLevel"] = main < levels.count ? levels[main] : 0
            notes["levelsConfirmed"] = true
        }
        // The heat log travels with a recovered scan too.
        if let heat = side?.heat, !heat.isEmpty { notes["thermalLog"] = heat.map(\.json) }
        return (structure, pieces, notes)
    }

    /// Rebuilds the last scan if the app closed before it was saved.
    nonisolated static func recoverPartial() async -> (json: Data, usdz: Data?)? {
        // The whole finished scan, if the app closed after scanning but before the home was saved.
        if let json = try? Data(contentsOf: pendingJSON) {
            let usdz = try? Data(contentsOf: pendingUSDZ)
            markPartialUsed()
            return (json, usdz)
        }
        // Everything scanned up to the last 20-second safety copy, if the app closed in the middle of a scan.
        if let saved = try? Data(contentsOf: checkpointURL),
           let rooms = try? JSONDecoder().decode([CapturedRoom].self, from: saved), !rooms.isEmpty,
           let joined = await joinParts(rooms),
           let json = try? ScanSession.wrap(structure: joined.structure, heading: nil, pieces: joined.pieces, notes: joined.notes) {
            let structure = joined.structure
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).usdz")
            try? structure.export(to: tmp)
            let usdz = try? Data(contentsOf: tmp)
            markPartialUsed()
            return (json, usdz)
        }
        // The joiner refused everything: the rooms as scanned still make a plan.
        if let saved = try? Data(contentsOf: checkpointURL),
           let rooms = try? JSONDecoder().decode([CapturedRoom].self, from: saved), !rooms.isEmpty,
           let json = try? ScanSession.wrapRooms(rooms, heading: nil,
                                                 notes: ["joinedRaw": true, "thermalLog": (checkpointSide()?.heat ?? []).map(\.json)]) {
            markPartialUsed()
            return (json, nil)
        }
        guard let raw = try? Data(contentsOf: partialURL),
              // Same call the earlier app used to read this file back.
              let data = (try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(raw)) as? CapturedRoomData,
              let room = try? await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: data),
              let structure = try? await StructureBuilder(options: [.beautifyObjects]).capturedStructure(from: [room]),
              let json = try? ScanSession.wrap(structure: structure, heading: nil) else { return nil }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).usdz")
        try? structure.export(to: tmp)
        let usdz = try? Data(contentsOf: tmp)
        markPartialUsed()
        return (json, usdz)
    }
}

/// SwiftUI wrapper.
struct ScanCameraView: UIViewControllerRepresentable {
    let session: ScanSession

    func makeUIViewController(context: Context) -> ScanViewController { ScanViewController(session: session) }
    func updateUIViewController(_ controller: ScanViewController, context: Context) {}
}

/// Turns the screen down while the phone is warm, and puts it back as it was. The screen is the
/// biggest source of heat that the scan can control. Always works on the main thread.
enum ScreenCare {
    private static var original: CGFloat?

    static func dim(_ on: Bool) {
        guard on else { restore(); return }
        DispatchQueue.main.async {
            let screen = UIScreen.main
            if original == nil { original = screen.brightness }
            guard let was = original else { return }
            screen.brightness = min(was, max(0.15, was * CGFloat(ThermalPolicy.dimmedBrightness)))
        }
    }

    static func restore() {
        DispatchQueue.main.async {
            guard let was = original else { return }
            UIScreen.main.brightness = was
            original = nil
        }
    }
}

/// Draws the small picture on a question card, on its own queue (see QuestionShot): the cut piece of the camera
/// frame, at most 480 pixels across, with the thing's outline in the labels' green, turned upright for the phone.
final class QuestionShotDrawer {
    private let queue = DispatchQueue(label: "beleef.question-shot", qos: .userInitiated)
    private let context = CIContext(options: [.useSoftwareRenderer: false])

    /// Made on the processor when the graphics chip can't (busy or short of memory while scanning).
    private lazy var spare = CIContext(options: [.useSoftwareRenderer: true])

    func draw(_ image: CIImage, cut: QuestionShot.Cut?, full: CGSize, done: @escaping (UIImage?) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            // The cut piece with its outline; else the whole frame; else the whole frame made on the processor.
            let made = Self.render(image, cut: cut, full: full, context: self.context)
                ?? (cut == nil ? nil : Self.render(image, cut: nil, full: full, context: self.context))
                ?? Self.render(image, cut: nil, full: full, context: self.spare)
            DispatchQueue.main.async { done(made) }
        }
    }

    private static func render(_ image: CIImage, cut: QuestionShot.Cut?, full: CGSize, context: CIContext) -> UIImage? {
        let rect = cut.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) } ?? CGRect(origin: .zero, size: full)
        guard rect.width >= 2, rect.height >= 2 else { return nil }
        // Core Image counts up from the bottom of the picture.
        let below = CGRect(x: rect.minX, y: full.height - rect.maxY, width: rect.width, height: rect.height)
        let scale = min(1, 480 / max(rect.width, rect.height))
        let piece = image.cropped(to: below)
            .transformed(by: CGAffineTransform(translationX: -below.minX, y: -below.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = context.createCGImage(piece, from: piece.extent.integral) else { return nil }
        let size = CGSize(width: cg.width, height: cg.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let drawn = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIImage(cgImage: cg).draw(in: CGRect(origin: .zero, size: size))
            guard let cut else { return }
            let g = ctx.cgContext
            g.setStrokeColor(LiveChipView.green.cgColor)
            g.setLineWidth(3)
            g.setLineCap(.round)
            g.setLineJoin(.round)
            for edge in cut.edges where edge.count == 2 {
                g.move(to: CGPoint(x: edge[0].x * scale, y: edge[0].y * scale))
                g.addLine(to: CGPoint(x: edge[1].x * scale, y: edge[1].y * scale))
            }
            g.strokePath()
        }
        // The camera's picture is sideways to a phone held upright.
        guard let upright = drawn.cgImage else { return drawn }
        return UIImage(cgImage: upright, scale: 1, orientation: .right)
    }
}
