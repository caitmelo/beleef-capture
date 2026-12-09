import ARKit
import RealityKit
import RoomPlan
import UIKit

/// What RoomPlan's live result says about the room being scanned, read off its update. Cheap: no mesh,
/// no pixels, only the objects, doors, windows and openings RoomPlan already found.
struct LiveSnapshot {
    var things: [LiveThing]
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
        return LiveSnapshot(things: things, box: box, section: room.sections.first.map { sectionName($0.label) },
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
@MainActor
final class LiveLabeller {
    let overlay = LiveLabelOverlay()
    /// The room being scanned.
    private(set) var things: [LiveThing] = []
    private(set) var facts: LiveRoomFacts?
    private(set) var room: LiveThing?
    private var roomGuess: RoomKind = .other
    /// Rooms already scanned, for their name chips and to know a small room opens off a bedroom.
    private var earlierRooms: [(thing: LiveThing, kind: RoomKind, box: (min: Point2, max: Point2), axes: Int)] = []
    var planner = LiveQuestionPlanner()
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
        room = nil
        facts = nil
    }

    func clearScreen() { overlay.show([], glide: 0.2) }

    /// The thing a label is for: in the room being scanned, the room itself, or an earlier room.
    func thing(_ id: UUID) -> LiveThing? {
        if let hit = things.first(where: { $0.id == id }) { return hit }
        if let r = room, r.id == id { return r }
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
        guard let every else {
            if !overlay.isEmpty { overlay.show([], glide: 0.2) }
            return
        }
        guard force || now - lastShown >= every else { return }
        lastShown = now
        let t = frame.camera.transform
        let eye = Point2(Double(t.columns.3.x), Double(t.columns.3.z))
        let forward = Point2(Double(-t.columns.2.x), Double(-t.columns.2.z))
        var pool = things
        if let room { pool.append(room) }
        pool += earlierRooms.filter { $0.axes == axes }.map { $0.thing }
        let picked = LiveLabels.pick(pool, eye: eye, forward: forward, asking: asking)
        var chips: [LiveLabelOverlay.Chip] = []
        let bounds = view.bounds
        for thing in picked {
            let said = ScanCorrections.label(for: thing, in: corrections, axes: axes)
            let text: String?
            if thing.kind == .room {
                let kind = thing.id == room?.id ? roomGuess : (earlierRooms.first { $0.thing.id == thing.id }?.kind ?? .other)
                text = roomTitle(thing, kind: kind, corrections: corrections, axes: axes)
            } else {
                text = LiveLabels.chipText(thing, room: facts, corrected: said)
            }
            guard let words = text else { continue }
            // Rooms float above head height in the middle of the room; things get a pin at their middle.
            let lift: Float = thing.kind == .room ? 1.9 : 0
            let centre = SIMD3<Float>(Float(thing.x), Float(thing.y) + lift, Float(thing.z))
            guard let pin = view.project(centre), bounds.insetBy(dx: -10, dy: -10).contains(pin) else { continue }
            let box = thing.kind == .room ? nil : Self.screenBox(thing, in: view)
            chips.append(LiveLabelOverlay.Chip(id: thing.id, text: words, pin: pin, box: box,
                                               asking: thing.id == asking, corrected: said != nil))
        }
        overlay.show(chips, glide: min(every, 0.5))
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

    /// The question to ask now, if any: about something on screen the scanner can't tell, or the room.
    func nextQuestion(eye: Point2, forward: Point2, corrections: [ScanCorrection], axes: Int, now: CFTimeInterval) -> LiveQuestion? {
        guard let f = facts else { return nil }
        for c in corrections where c.axes == axes {
            if let hit = things.first(where: { ScanCorrections.label(for: $0, in: [c], axes: axes) != nil }) { planner.settled.insert(hit.id) }
            if let r = room, ScanCorrections.label(for: r, in: [c], axes: axes) != nil { planner.settled.insert(r.id) }
        }
        var pool = LiveLabels.pick(things, eye: eye, forward: forward, reach: 3)
        if let room { pool.append(room) }
        let candidates = pool.compactMap { LiveAmbiguity.question(for: $0, room: f, eye: eye) }
        return planner.next(candidates, now: now)
    }
}

/// The chips over the camera: a small rounded label for each thing, with a thin green outline round it.
/// Only the chips take touches; everything else falls through to the camera view (hold to label).
final class LiveLabelOverlay: UIView {
    struct Chip {
        var id: UUID
        var text: String
        var pin: CGPoint
        var box: CGRect?
        /// The thing a question is about: its outline pulses.
        var asking: Bool
        /// Set by the user: shown green.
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
        outline.layer.borderColor = Self.green.cgColor
        outline.layer.borderWidth = 1.5
        outline.layer.cornerRadius = 6
        addSubview(outline)
        chipLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        chipLabel.textAlignment = .center
        chipLabel.layer.cornerRadius = 12
        chipLabel.layer.masksToBounds = true
        chipLabel.layer.borderWidth = 1
        chipLabel.layer.borderColor = Self.green.cgColor
        addSubview(chipLabel)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func set(_ chip: LiveLabelOverlay.Chip) {
        if chipLabel.text != chip.text { chipLabel.text = chip.text }
        chipLabel.backgroundColor = chip.corrected ? Self.green : .white
        chipLabel.textColor = .black
        pulse(chip.asking)
    }

    func place(_ chip: LiveLabelOverlay.Chip, in bounds: CGRect) {
        let size = chipLabel.sizeThatFits(CGSize(width: 200, height: 24))
        let w = min(200, size.width + 20), h: CGFloat = 24
        if let box = chip.box {
            outline.isHidden = false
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
