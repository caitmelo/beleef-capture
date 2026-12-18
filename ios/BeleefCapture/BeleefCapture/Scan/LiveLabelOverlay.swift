import ARKit
import CoreImage
import ImageIO
import RealityKit
import RoomPlan
import UIKit
import os

/// What RoomPlan's live result says about the room being scanned, read off its update. Cheap: no mesh,
/// no pixels, only the objects, doors, windows and openings RoomPlan already found.
struct LiveSnapshot {
    var things: [LiveThing]
    /// The room's walls, for a tap on a plain wall ("Tap anything to say what it is"). No chips.
    var walls: [LiveThing] = []
    var box: (min: Point2, max: Point2)?
    var section: String?
    var roomID: UUID
    /// Height of the room's floor in the scan's axes.
    var floorY: Double?

    static func read(_ room: CapturedRoom) -> LiveSnapshot {
        var box: (min: Point2, max: Point2)?
        for w in ScanViewController.segments(of: room.walls) {
            for p in [w.a, w.b] {
                let q = Point2(Double(p.x), Double(p.y))
                if let b = box {
                    box = (Point2(min(b.min.x, q.x), min(b.min.y, q.y)), Point2(max(b.max.x, q.x), max(b.max.y, q.y)))
                } else {
                    box = (q, q)
                }
            }
        }
        let floorY = room.walls.map { Double($0.transform.columns.3.y - $0.dimensions.y / 2) }.min()
        func make(_ id: UUID, _ kind: LiveThing.Kind, _ category: String, _ t: simd_float4x4, _ d: simd_float3,
                  _ confidence: CapturedRoom.Confidence) -> LiveThing {
            let c = t.columns.3
            let sure: Int
            switch confidence {
            case .low: sure = 0
            case .medium: sure = 1
            default: sure = 2
            }
            let bottom = Double(c.y - d.y / 2)
            return LiveThing(id: id, kind: kind, category: category, x: Double(c.x), y: Double(c.y), z: Double(c.z),
                             width: Double(d.x), height: Double(d.y), depth: Double(max(d.z, 0.02)),
                             heading: atan2(Double(t.columns.0.z), Double(t.columns.0.x)), confidence: sure,
                             sill: kind == .object ? nil : max(0, bottom - (floorY ?? bottom)))
        }
        var things: [LiveThing] = room.objects.map { o in
            make(o.identifier, .object, ScanViewController.name(of: o.category), o.transform, o.dimensions, o.confidence)
        }
        things += room.doors.map { make($0.identifier, .door, "door", $0.transform, $0.dimensions, $0.confidence) }
        things += room.windows.map { make($0.identifier, .window, "window", $0.transform, $0.dimensions, $0.confidence) }
        things += room.openings.map { make($0.identifier, .opening, "opening", $0.transform, $0.dimensions, $0.confidence) }
        let walls = room.walls.map { make($0.identifier, .wall, "wall", $0.transform, $0.dimensions, $0.confidence) }
        return LiveSnapshot(things: things, walls: walls, box: box, section: room.sections.first.map { sectionName($0.label) },
                            roomID: room.identifier, floorY: floorY)
    }

    static func sectionName(_ label: CapturedRoom.Section.Label) -> String {
        switch label {
        case .bedroom: return "bedroom"
        case .bathroom: return "bathroom"
        case .kitchen: return "kitchen"
        case .livingRoom: return "livingRoom"
        case .diningRoom: return "diningRoom"
        default: return "unidentified"
        }
    }
}

/// The live labels: what to show over the camera, which question to ask, and what the user corrected.
/// Owned by the scan screen, used on the main thread only. Updates at most twice a second (every 3 s when
/// the phone is hot, never at critical), and the chips glide between updates on the render server.
/// While the phone is cool, held still and online, the AI names what is on screen more finely (see `askAI`).
@MainActor
final class LiveLabeller {
    static let log = Logger(subsystem: "com.beleef.capture", category: "LiveLabels")
    /// Seconds the chips stay while the camera is briefly unsure where it is (moving fast, a plain wall).
    static let weakGrace = 2.0
    let overlay = LiveLabelOverlay()
    /// The things with a chip now (not rooms), with their boxes as fractions of the screen: what the AI is asked about.
    private(set) var onScreen: [LiveLabelAIItem] = []
    /// Things the AI saw that the scanner had not boxed, each in its own axes.
    private var aiExtras: [(thing: LiveThing, axes: Int)] = []
    /// When the labels were hidden and shown again, and why: kept in the scan notes.
    private(set) var hideLog: [String] = []
    private var hiddenWhy: String?
    private var weakSince: CFTimeInterval?
    private var clockStart: CFTimeInterval?
    /// Records an AI name in the scan's corrections; false when the user has named that thing.
    var onAI: ((ScanCorrection) -> Bool)?
    private var gate = LiveLabelAIGate()
    private var still = StillnessWatch()
    private var asking: Task<Void, Never>?
    private var lastWait: LiveLabelAIGate.Wait?
    private(set) var aiLog: [LiveLabelAILog] = []
    /// The built-in AI key, read once.
    private lazy var aiKey: String? = InspectionAI.key
    /// The room being scanned.
    private(set) var things: [LiveThing] = []
    private(set) var walls: [LiveThing] = []
    /// When each thing was first seen (seconds on the scan's clock): the order things are asked about in.
    private var firstSeen: [UUID: Double] = [:]
    private(set) var facts: LiveRoomFacts?
    private(set) var room: LiveThing?
    private var roomGuess: RoomKind = .other
    /// Rooms already scanned, for their name chips and to know a small room opens off a bedroom.
    private var earlierRooms: [(thing: LiveThing, kind: RoomKind, box: (min: Point2, max: Point2), axes: Int)] = []
    var planner = LiveQuestionPlanner()
    /// The camera's height when labels were first shown, and whether it has since moved a storey's worth
    /// (1.5 m) up or down: "stairs" the phone never climbed may be shelves.
    private var startHeight: Double?
    private(set) var climbed = false
    /// Seconds between updates; nil is off.
    var every: Double? = 0.5
    private var lastRead: CFTimeInterval = 0
    private var lastShown: CFTimeInterval = 0

    /// Whether the room scanner's update should be read now.
    func readDue(_ now: CFTimeInterval) -> Bool {
        guard let every, now - lastRead >= every else { return false }
        lastRead = now
        return true
    }

    /// Takes in the room scanner's latest view of the room being scanned.
    func take(_ snapshot: LiveSnapshot, axes: Int) {
        things = snapshot.things
        walls = snapshot.walls
        let now = CACurrentMediaTime()
        for t in things where firstSeen[t.id] == nil { firstSeen[t.id] = now }
        let offBedroom = snapshot.box.map { box in
            earlierRooms.contains { $0.kind == .bedroom && $0.axes == axes && Self.touching($0.box, box) }
        } ?? false
        let f = LiveRoomFacts.from(things: things, box: snapshot.box, offBedroom: offBedroom, section: snapshot.section)
        facts = f
        guard let box = snapshot.box else {
            room = nil
            return
        }
        let mid = (box.min + box.max) / 2
        let floor = snapshot.floorY ?? 0
        room = LiveThing(id: snapshot.roomID, kind: .room, category: "room", x: mid.x, y: floor + 0.3, z: mid.y,
                         width: box.max.x - box.min.x, height: 0, depth: box.max.y - box.min.y)
        let proposed = PlanBuilder.roomKind(section: snapshot.section, objects: f.categories, area: f.area)
        roomGuess = RobeRules.kind(for: f, proposed: proposed)
    }

    /// The room scanner finished this room: its name chip stays, and it counts as the room next door.
    func roomEnded(axes: Int) {
        guard let r = room, let f = facts, f.area > 0 else { return }
        let box = (min: Point2(r.x - r.width / 2, r.z - r.depth / 2), max: Point2(r.x + r.width / 2, r.z + r.depth / 2))
        earlierRooms.removeAll { $0.thing.id == r.id }
        earlierRooms.append((r, roomGuess, box, axes))
        if earlierRooms.count > 40 { earlierRooms.removeFirst(earlierRooms.count - 40) }
        things = []
        walls = []
        room = nil
        facts = nil
    }

    func clearScreen() {
        onScreen = []
        overlay.show([], glide: 0.2)
    }

    /// Hides the chips, noting why in the log (once per change of reason).
    func hide(_ why: String, now: CFTimeInterval) {
        if !overlay.isEmpty { clearScreen() }
        onScreen = []
        noteShown(hiddenBecause: why, now: now)
    }

    /// The camera is briefly unsure where it is: the chips stay put for `weakGrace` seconds, then go.
    func trackingWeak(now: CFTimeInterval) {
        if weakSince == nil { weakSince = now }
        if let since = weakSince, now - since >= Self.weakGrace { hide("tracking limited", now: now) }
    }

    private func noteShown(hiddenBecause why: String?, now: CFTimeInterval) {
        guard why != hiddenWhy else { return }
        hiddenWhy = why
        if clockStart == nil { clockStart = now }
        let t = Int(now - (clockStart ?? now))
        let line = why.map { "\(t)s hidden: \($0)" } ?? "\(t)s shown"
        hideLog.append(line)
        if hideLog.count > 300 { hideLog.removeFirst(hideLog.count - 300) }
        Self.log.info("live labels \(line, privacy: .public)")
    }

    /// What the labels add to the scan notes: when they were hidden and why, and every AI request.
    var notes: [String: Any] {
        var out: [String: Any] = [:]
        if !hideLog.isEmpty { out["liveLabelsHidden"] = hideLog }
        if !aiLog.isEmpty { out["liveLabelAI"] = aiLog.map(\.json) }
        return out
    }

    /// The thing a label is for: in the room being scanned, the room itself, or an earlier room.
    func thing(_ id: UUID) -> LiveThing? {
        if let hit = things.first(where: { $0.id == id }) { return hit }
        if let wall = walls.first(where: { $0.id == id }) { return wall }
        if let r = room, r.id == id { return r }
        if let extra = aiExtras.first(where: { $0.thing.id == id }) { return extra.thing }
        return earlierRooms.first { $0.thing.id == id }?.thing
    }

    static func touching(_ a: (min: Point2, max: Point2), _ b: (min: Point2, max: Point2)) -> Bool {
        a.min.x <= b.max.x + 0.5 && b.min.x <= a.max.x + 0.5 && a.min.y <= b.max.y + 0.5 && b.min.y <= a.max.y + 0.5
    }

    /// The room chip's words, or nil when the room has no name yet.
    private func roomTitle(_ thing: LiveThing, kind: RoomKind, corrections: [ScanCorrection], axes: Int) -> String? {
        if let said = ScanCorrections.label(for: thing, in: corrections, axes: axes) { return said }
        return kind == .other ? nil : kind.title
    }

    /// Redraws the labels if it is time. `asking` is the thing a question is about: it pulses.
    func show(frame: ARFrame, in view: ARView, corrections: [ScanCorrection], axes: Int, asking: UUID?, now: CFTimeInterval,
              force: Bool = false) {
        weakSince = nil
        if clockStart == nil { clockStart = now }
        guard let every else {
            hide("phone critically hot", now: now)
            return
        }
        guard force || now - lastShown >= every else { return }
        lastShown = now
        let t = frame.camera.transform
        let eye = Point2(Double(t.columns.3.x), Double(t.columns.3.z))
        let forward = Point2(Double(-t.columns.2.x), Double(-t.columns.2.z))
        let height = Double(t.columns.3.y)
        if startHeight == nil { startHeight = height }
        if let h0 = startHeight, abs(height - h0) > 1.5 { climbed = true }
        var pool = things
        if let room { pool.append(room) }
        pool += earlierRooms.filter { $0.axes == axes }.map { $0.thing }
        pool += aiExtras.filter { $0.axes == axes }.map { $0.thing }
        let picked = LiveLabels.pick(pool, eye: eye, forward: forward, asking: asking)
        var chips: [LiveLabelOverlay.Chip] = []
        var seen: [LiveLabelAIItem] = []
        let bounds = view.bounds
        for thing in picked {
            let named = ScanCorrections.correction(for: thing, in: corrections, axes: axes)
            let said = named?.label
            let text: String?
            if thing.kind == .room {
                let kind = thing.id == room?.id ? roomGuess : (earlierRooms.first { $0.thing.id == thing.id }?.kind ?? .other)
                text = roomTitle(thing, kind: kind, corrections: corrections, axes: axes)
            } else {
                text = LiveLabels.chipText(thing, room: facts, corrected: said, climbed: climbed)
            }
            guard let words = text else { continue }
            // Rooms float above head height in the middle of the room; things get a pin at their middle.
            let lift: Float = thing.kind == .room ? 1.9 : 0
            let centre = SIMD3<Float>(Float(thing.x), Float(thing.y) + lift, Float(thing.z))
            guard let pin = view.project(centre), bounds.insetBy(dx: -10, dy: -10).contains(pin) else { continue }
            let box = thing.kind == .room ? nil : Self.screenBox(thing, in: view)
            // White only for the user's own answer; an AI name looks like any other chip.
            chips.append(LiveLabelOverlay.Chip(id: thing.id, text: words, pin: pin, box: box,
                                               asking: thing.id == asking, corrected: named.map { !$0.isAI } ?? false))
            if thing.kind != .room, let item = Self.aiItem(thing, words: words, pin: pin, box: box, in: bounds) { seen.append(item) }
        }
        onScreen = seen
        overlay.show(chips, glide: min(every, 0.5))
        if chips.isEmpty {
            noteShown(hiddenBecause: pool.isEmpty ? "none: the scanner has found nothing yet"
                                                  : "none: nothing within \(Int(LiveLabels.reach)) m in front", now: now)
        } else {
            noteShown(hiddenBecause: nil, now: now)
        }
    }

    /// A thing on screen as the AI sees it: its box as fractions of the screen (a small square round its pin
    /// when its box isn't on screen whole).
    static func aiItem(_ thing: LiveThing, words: String, pin: CGPoint, box: CGRect?, in bounds: CGRect) -> LiveLabelAIItem? {
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let r = box ?? CGRect(x: pin.x - bounds.width * 0.06, y: pin.y - bounds.width * 0.06, width: bounds.width * 0.12, height: bounds.width * 0.12)
        let cut = r.intersection(bounds)
        guard !cut.isNull, cut.width > 4, cut.height > 4 else { return nil }
        let b = [cut.minX / bounds.width, cut.minY / bounds.height, cut.width / bounds.width, cut.height / bounds.height].map { Double($0) }
        return LiveLabelAIItem(thing: thing, current: words, box: b)
    }

    /// The thing's 3D box seen on screen, or nil when part of it is behind the camera or it fills the screen.
    static func screenBox(_ thing: LiveThing, in view: ARView) -> CGRect? {
        let along = SIMD3<Float>(Float(cos(thing.heading)), 0, Float(sin(thing.heading)))
        let across = SIMD3<Float>(-along.z, 0, along.x)
        let up = SIMD3<Float>(0, 1, 0)
        let c = SIMD3<Float>(Float(thing.x), Float(thing.y), Float(thing.z))
        let hw = Float(thing.width / 2), hd = Float(thing.depth / 2), hh = Float(thing.height / 2)
        var lo = CGPoint(x: CGFloat.greatestFiniteMagnitude, y: CGFloat.greatestFiniteMagnitude)
        var hi = CGPoint(x: -CGFloat.greatestFiniteMagnitude, y: -CGFloat.greatestFiniteMagnitude)
        for sx in [Float(-1), 1] {
            for sy in [Float(-1), 1] {
                for sz in [Float(-1), 1] {
                    let p = c + along * (sx * hw) + across * (sz * hd) + up * (sy * hh)
                    guard let s = view.project(p) else { return nil }
                    lo = CGPoint(x: min(lo.x, s.x), y: min(lo.y, s.y))
                    hi = CGPoint(x: max(hi.x, s.x), y: max(hi.y, s.y))
                }
            }
        }
        let rect = CGRect(x: lo.x, y: lo.y, width: hi.x - lo.x, height: hi.y - lo.y)
        let screen = view.bounds
        guard rect.width >= 12, rect.height >= 12, rect.width <= screen.width * 1.4, rect.height <= screen.height * 1.4 else { return nil }
        return rect.intersection(screen.insetBy(dx: -20, dy: -20))
    }

    /// The question to ask now, if any, by `LiveAutoAsk`'s fixed rule: glass always (once each), anything
    /// else RoomPlan is not sure of that isn't loose furniture, in the order first seen. Only things in front
    /// of the phone (within 4 m), so "Point at it" makes sense. The AI's or chip's name only orders the choices.
    func nextQuestion(eye: Point2, forward: Point2, corrections: [ScanCorrection], axes: Int, now: CFTimeInterval) -> LiveQuestion? {
        guard let f = facts else { return nil }
        for c in corrections where c.axes == axes && !c.isAI {
            if let hit = things.first(where: { ScanCorrections.userCorrection(for: $0, in: [c], axes: axes) != nil }) { planner.settled.insert(hit.id) }
            if let r = room, ScanCorrections.label(for: r, in: [c], axes: axes) != nil { planner.settled.insert(r.id) }
        }
        let inView = LiveLabels.pick(things, eye: eye, forward: forward, reach: 4, most: 40)
        var guesses: [UUID: String] = [:]
        for t in inView {
            guesses[t.id] = ScanCorrections.label(for: t, in: corrections, axes: axes)
                ?? LiveLabels.chipText(t, room: f, corrected: nil, climbed: climbed)
        }
        let candidates = LiveAutoAsk.candidates(inView, firstSeen: firstSeen, now: now, room: f, eye: eye, guesses: guesses)
        if let ask = planner.nextGlass(candidates, now: now) { return ask }
        return planner.next(candidates, now: now)
    }

    /// What a tap on the camera lands on: the nearest box of something tracked (an object, door, window,
    /// opening or wall of the room being scanned) along the ray through the finger. Nil: ask the mesh.
    func tapped(origin: SIMD3<Float>, direction: SIMD3<Float>) -> LiveThing? {
        let o = [Double(origin.x), Double(origin.y), Double(origin.z)]
        let d = [Double(direction.x), Double(direction.y), Double(direction.z)]
        return TapHitTest.pick(origin: o, direction: d, things: things + walls)
    }

    /// The name a thing has now, for the top of the tap card: the user's or the AI's, else the chip's.
    func currentName(_ thing: LiveThing, corrections: [ScanCorrection], axes: Int) -> String? {
        ScanCorrections.label(for: thing, in: corrections, axes: axes)
    }
}

extension LiveLabeller {
    /// Asks the AI to name what is on screen more finely, when it may: the phone cool (nominal or fair),
    /// held still for a second, online, one request at a time and at least 4 s apart, and something on
    /// screen not yet asked about twice. One small picture (512 px, JPEG 0.5) and the boxed things go to the
    /// quick model; the names it is sure of come back as corrections with source "ai" (see `LiveLabelAI.merge`).
    func askAI(frame: ARFrame, in view: ARView, heat: HeatLevel, corrections: [ScanCorrection], axes: Int, level: Int,
               now: CFTimeInterval) {
        let t = frame.camera.transform
        still.feed(time: now, position: [Double(t.columns.3.x), Double(t.columns.3.y), Double(t.columns.3.z)],
                   forward: [Double(-t.columns.2.x), Double(-t.columns.2.y), Double(-t.columns.2.z)])
        guard every != nil else { return }
        let open = onScreen.filter { ScanCorrections.userCorrection(for: $0.thing, in: corrections, axes: axes) == nil }
        let ids = open.map(\.thing.id)
        let key = aiKey
        let wait = gate.wait(now: now, heat: heat, online: Connectivity.isOnline, hasKey: key != nil && !AIStatus.shared.isPaused,
                             stillFor: still.stillFor(now), busy: asking != nil, items: ids)
        noteWait(wait)
        guard wait == nil, let key else { return }
        let fresh = Set(gate.fresh(ids))
        let items = Array((open.filter { fresh.contains($0.thing.id) } + open.filter { !fresh.contains($0.thing.id) })
            .prefix(LiveLabelAI.mostItems))
        gate.sending(now: now, items: items.map(\.thing.id))
        let picture = LiveLabelPicture.crop(frame, viewSize: view.bounds.size)
        let ray = LiveLabelRay(frame: frame, viewSize: view.bounds.size)
        let prompt = LiveLabelAI.prompt(items)
        let ask = SentAsk(items: items, ray: ray, at: now, heat: heat, corrections: corrections, axes: axes, level: level)
        asking = Task { [weak self, weak view] in
            let jpeg = await Task.detached(priority: .utility) { LiveLabelPicture.jpeg(picture) }.value
            var text: String?
            var failure: String?
            if let jpeg {
                do {
                    text = try await ClaudeAPI.send(key: key, model: ClaudeAPI.liveModel, system: nil, parts: [.jpeg(jpeg), .text(prompt)],
                                                    maxTokens: 300, timeout: 8)
                } catch {
                    failure = (error as? LocalizedError)?.errorDescription ?? "request failed"
                }
            } else {
                failure = "no picture"
            }
            self?.answered(text, failure: failure, ask: ask, kb: (jpeg?.count ?? 0) / 1024, session: view?.session)
        }
    }

    /// What was sent, kept for the answer.
    struct SentAsk {
        var items: [LiveLabelAIItem]
        var ray: LiveLabelRay
        var at: CFTimeInterval
        var heat: HeatLevel
        var corrections: [ScanCorrection]
        var axes: Int
        var level: Int
    }

    private func noteWait(_ wait: LiveLabelAIGate.Wait?) {
        guard wait != lastWait else { return }
        lastWait = wait
        // Only the reasons that last are worth a line: not "too soon", "busy" or "moving".
        let lasting: [LiveLabelAIGate.Wait] = [.hot, .used, .noKey, .offline, .failed]
        guard let wait, lasting.contains(wait) else { return }
        Self.log.info("label AI waiting: \(wait.rawValue, privacy: .public)")
    }

    private func answered(_ text: String?, failure: String?, ask: SentAsk, kb: Int, session: ARSession?) {
        asking = nil
        let ms = Int((CACurrentMediaTime() - ask.at) * 1000)
        let t = Int(ask.at - (clockStart ?? ask.at))
        guard let text, let reply = LiveLabelAI.parse(text) else {
            gate.failed(now: CACurrentMediaTime())
            keep(LiveLabelAILog(t: t, heat: ask.heat.name, ms: ms, items: ask.items.count, kb: kb, accepted: [],
                                note: failure ?? "answer not read"))
            return
        }
        gate.worked()
        let merged = LiveLabelAI.merge(reply, items: ask.items, corrections: ask.corrections, axes: ask.axes)
        var accepted: [String] = []
        for r in merged.renames where onAI?(LiveLabelAI.correction(r, axes: ask.axes, level: ask.level)) == true {
            accepted.append(LiveLabels.title(r.thing.category) + " as " + r.name)
        }
        for add in merged.adds {
            if let name = place(add, ask: ask, session: session) { accepted.append("added " + name) }
        }
        let note = merged.dropped.isEmpty ? nil : "not used: " + merged.dropped.prefix(6).joined(separator: "; ")
        keep(LiveLabelAILog(t: t, heat: ask.heat.name, ms: ms, items: ask.items.count, kb: kb, accepted: accepted, note: note))
    }

    /// Puts something the AI saw (and the scanner did not) where its box's middle meets the room. Nil
    /// when the ray meets nothing or something is already named there.
    private func place(_ add: LiveLabelAIMerge.Add, ask: SentAsk, session: ARSession?) -> String? {
        guard let session, let hit = session.raycast(ask.ray.query(add.box)).first else { return nil }
        let c = hit.worldTransform.columns.3
        let spot = Point2(Double(c.x), Double(c.z))
        let near = things.contains { $0.spot.distance(to: spot) < 0.5 }
            || aiExtras.contains { $0.axes == ask.axes && $0.thing.spot.distance(to: spot) < 0.5 }
        guard !near else { return nil }
        let id = UUID()
        let correction = LiveLabelAI.correction(added: add.name, id: id, at: Double(c.x), y: Double(c.y), z: Double(c.z),
                                                axes: ask.axes, level: ask.level)
        guard onAI?(correction) == true else { return nil }
        let thing = LiveThing(id: id, kind: .object, category: ScanCorrection.added, x: Double(c.x), y: Double(c.y), z: Double(c.z),
                              width: 0.4, height: 0.4, depth: 0.4)
        aiExtras.append((thing, ask.axes))
        if aiExtras.count > 30 { aiExtras.removeFirst(aiExtras.count - 30) }
        return add.name
    }

    private func keep(_ entry: LiveLabelAILog) {
        aiLog.append(entry)
        if aiLog.count > 300 { aiLog.removeFirst(aiLog.count - 300) }
        Self.log.info("label AI \(entry.ms) ms, \(entry.kb) KB, \(entry.heat, privacy: .public): \(entry.accepted.joined(separator: ", "), privacy: .public)")
    }
}

/// The picture sent to the AI: the camera's frame as the screen shows it (upright, cut to the screen's
/// shape), 512 px on its long side, JPEG quality 0.5. Off the main thread.
enum LiveLabelPicture {
    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    static func crop(_ frame: ARFrame, viewSize: CGSize) -> CIImage {
        let image = CIImage(cvPixelBuffer: frame.capturedImage).oriented(.right)
        let e = image.extent
        guard viewSize.width > 0, viewSize.height > 0, e.width > 0, e.height > 0 else { return image }
        // The screen shows the frame filled and centred: the same part of it is cut out here.
        let fill = max(viewSize.width / e.width, viewSize.height / e.height)
        let cw = viewSize.width / fill, ch = viewSize.height / fill
        let cut = CGRect(x: e.minX + (e.width - cw) / 2, y: e.minY + (e.height - ch) / 2, width: cw, height: ch)
        let shrink = CGFloat(LiveLabelAI.pictureSide) / max(cw, ch)
        return image.cropped(to: cut)
            .transformed(by: CGAffineTransform(translationX: -cut.minX, y: -cut.minY))
            .transformed(by: CGAffineTransform(scaleX: shrink, y: shrink))
    }

    static func jpeg(_ image: CIImage) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        return context.jpegRepresentation(of: image, colorSpace: space, options: [quality: LiveLabelAI.jpegQuality])
    }
}

/// A ray from where the camera was when the picture was taken, through a point of the picture: so a thing
/// the AI found is placed right even though the phone has moved since.
struct LiveLabelRay {
    let transform: simd_float4x4
    let intrinsics: simd_float3x3
    let resolution: CGSize
    /// From fractions of the screen to fractions of the camera's own image.
    let toImage: CGAffineTransform

    init(frame: ARFrame, viewSize: CGSize) {
        transform = frame.camera.transform
        intrinsics = frame.camera.intrinsics
        resolution = frame.camera.imageResolution
        let size = viewSize.width > 0 && viewSize.height > 0 ? viewSize : CGSize(width: 1, height: 1)
        toImage = frame.displayTransform(for: .portrait, viewportSize: size).inverted()
    }

    func query(_ box: [Double]) -> ARRaycastQuery {
        let r = ray(x: box[0] + box[2] / 2, y: box[1] + box[3] / 2)
        return ARRaycastQuery(origin: r.origin, direction: r.direction, allowing: .estimatedPlane, alignment: .any)
    }

    /// The ray from the camera through a point of the screen (fractions from its top left).
    func ray(x: Double, y: Double) -> (origin: simd_float3, direction: simd_float3) {
        let mid = CGPoint(x: x, y: y).applying(toImage)
        let px = Float(mid.x * resolution.width), py = Float(mid.y * resolution.height)
        let fx = intrinsics[0][0], fy = intrinsics[1][1], cx = intrinsics[2][0], cy = intrinsics[2][1]
        let local = simd_float4((px - cx) / fx, -(py - cy) / fy, -1, 0)
        let world = transform * local
        let direction = simd_normalize(simd_float3(world.x, world.y, world.z))
        let origin = simd_float3(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z)
        return (origin, direction)
    }
}

/// The chips over the camera: a small dark label with white words for each thing (white with black words once
/// the user has named it). Things' boxes are drawn as white lines in 3D by the scan view, so the flat outline
/// here shows only round the thing a question is about.
/// Only the chips take touches; everything else falls through to the camera view (hold to label).
final class LiveLabelOverlay: UIView {
    struct Chip {
        var id: UUID
        var text: String
        var pin: CGPoint
        var box: CGRect?
        /// The thing a question is about: its outline pulses.
        var asking: Bool
        /// Set by the user: shown white.
        var corrected: Bool
    }

    var onTap: ((UUID) -> Void)?
    private var chips: [UUID: LiveChipView] = [:]
    private var leaving: Set<UUID> = []

    var isEmpty: Bool { chips.isEmpty }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = true
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        chipID(at: point) != nil
    }

    private func chipID(at point: CGPoint) -> UUID? {
        for (id, chip) in chips where !leaving.contains(id) && chip.alpha > 0.2 {
            if chip.tagFrame.insetBy(dx: -10, dy: -10).contains(point) { return id }
        }
        return nil
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        guard let id = chipID(at: tap.location(in: self)) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onTap?(id)
    }

    func show(_ list: [Chip], glide: TimeInterval) {
        let wanted = Set(list.map(\.id))
        for (id, chip) in chips where !wanted.contains(id) && !leaving.contains(id) {
            leaving.insert(id)
            UIView.animate(withDuration: 0.35, animations: { chip.alpha = 0 }, completion: { [weak self] _ in
                guard let self, self.leaving.contains(id) else { return }
                chip.removeFromSuperview()
                self.chips[id] = nil
                self.leaving.remove(id)
            })
        }
        for item in list {
            if let chip = chips[item.id] {
                leaving.remove(item.id)
                chip.set(item)
                UIView.animate(withDuration: glide, delay: 0, options: [.curveLinear, .beginFromCurrentState, .allowUserInteraction]) {
                    chip.alpha = 1
                    chip.place(item, in: self.bounds)
                }
            } else {
                let chip = LiveChipView(frame: bounds)
                chip.isUserInteractionEnabled = false
                chip.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                chip.set(item)
                chip.place(item, in: bounds)
                chip.alpha = 0
                addSubview(chip)
                chips[item.id] = chip
                UIView.animate(withDuration: 0.25) { chip.alpha = 1 }
            }
        }
    }
}

/// One label: the outline box (if the thing's box is on screen) and the chip with its name.
final class LiveChipView: UIView {
    static let green = UIColor(red: 0, green: 0xE6 / 255.0, blue: 0x76 / 255.0, alpha: 1)
    private let outline = UIView()
    private let chipLabel = UILabel()
    private var pulsing = false

    var tagFrame: CGRect { chipLabel.frame }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        outline.backgroundColor = .clear
        outline.layer.borderColor = UIColor.white.cgColor
        outline.layer.borderWidth = 1.5
        outline.layer.cornerRadius = 6
        addSubview(outline)
        chipLabel.font = .systemFont(ofSize: 12, weight: .medium)
        chipLabel.textAlignment = .center
        chipLabel.layer.cornerRadius = 11
        chipLabel.layer.masksToBounds = true
        addSubview(chipLabel)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func set(_ chip: LiveLabelOverlay.Chip) {
        if chipLabel.text != chip.text { chipLabel.text = chip.text }
        chipLabel.backgroundColor = chip.corrected ? UIColor.white.withAlphaComponent(0.92) : UIColor.black.withAlphaComponent(0.55)
        chipLabel.textColor = chip.corrected ? .black : .white
        pulse(chip.asking)
    }

    func place(_ chip: LiveLabelOverlay.Chip, in bounds: CGRect) {
        let size = chipLabel.sizeThatFits(CGSize(width: 200, height: 24))
        let w = min(200, size.width + 18), h: CGFloat = 22
        if let box = chip.box {
            outline.isHidden = !chip.asking
            outline.frame = box
            // The chip sits on the box's top edge, kept on screen.
            let x = min(max(box.midX - w / 2, 4), bounds.width - w - 4)
            let y = min(max(box.minY - h / 2, 4), bounds.height - h - 4)
            chipLabel.frame = CGRect(x: x, y: y, width: w, height: h)
        } else {
            outline.isHidden = !chip.asking
            outline.frame = CGRect(x: chip.pin.x - 40, y: chip.pin.y - 40, width: 80, height: 80)
            let x = min(max(chip.pin.x - w / 2, 4), bounds.width - w - 4)
            let y = min(max(chip.pin.y - h / 2, 4), bounds.height - h - 4)
            chipLabel.frame = CGRect(x: x, y: y, width: w, height: h)
        }
    }

    /// The outline of the thing a question is about breathes, on the render server (no per-frame work here).
    private func pulse(_ on: Bool) {
        guard on != pulsing else { return }
        pulsing = on
        outline.layer.borderWidth = on ? 3 : 1.5
        if on {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1
            a.toValue = 0.25
            a.duration = 0.7
            a.autoreverses = true
            a.repeatCount = .infinity
            outline.layer.add(a, forKey: "pulse")
        } else {
            outline.layer.removeAnimation(forKey: "pulse")
        }
    }
}
