import Foundation

/// A bubble on the walk-through video, tied to a line of the report.
public struct ReportPin: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// The report room's name.
    public var room: String
    /// The id of the item it belongs to. Nil for a marked moment nobody has named yet.
    public var itemKey: String?
    /// Seconds into the video when it was put down.
    public var time: Double
    /// Where it is in the home, when the video came from a scan. The bubble follows this.
    public var world: Vec3?
    /// Where it was on the upright picture at `time`, 0…1 across and down.
    public var screenX: Double
    public var screenY: Double
    public var isMaintenance: Bool
    public var note: String
    /// The marked-up photo saved for it, if any.
    public var photoFile: String?

    public init(id: UUID = UUID(), room: String, itemKey: String? = nil, time: Double, world: Vec3? = nil,
                screenX: Double = 0.5, screenY: Double = 0.5, isMaintenance: Bool = false, note: String = "", photoFile: String? = nil) {
        self.id = id
        self.room = room
        self.itemKey = itemKey
        self.time = time
        self.world = world
        self.screenX = screenX
        self.screenY = screenY
        self.isMaintenance = isMaintenance
        self.note = note
        self.photoFile = photoFile
    }

    public var screen: Point2 { Point2(screenX, screenY) }

    public var timeLabel: String {
        let s = Int(time.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// How long either side of its moment a bubble that can't follow the picture stays up.
    public static let window = 3.0
}

/// From `start` seconds on, the camera was in `room`.
public struct RoomSpan: Codable, Equatable, Sendable {
    public var room: String
    public var start: Double
    public init(room: String, start: Double) {
        self.room = room
        self.start = start
    }
}

extension ConditionReport {
    public var pinList: [ReportPin] { pins ?? [] }

    /// Room changes from a list of (time, room) readings in any order.
    public static func spans(from readings: [(time: Double, room: String)]) -> [RoomSpan] {
        var out: [RoomSpan] = []
        for r in readings.sorted(by: { $0.time < $1.time }) where out.last?.room != r.room {
            out.append(RoomSpan(room: r.room, start: r.time))
        }
        return out
    }

    /// The room on screen at `time`.
    public func room(at time: Double) -> String? {
        guard let spans = roomSpans, !spans.isEmpty else { return nil }
        return (spans.last { $0.start <= time + 0.01 } ?? spans[0]).room
    }

    /// The first moment the camera was in the room.
    public func firstTime(in room: String) -> Double? {
        roomSpans?.first { $0.room == room }?.start
    }

    /// Rooms the video went into, in the order of the form.
    public var filmedRooms: [String] {
        let seen = Set((roomSpans ?? []).map(\.room))
        return rooms.map(\.name).filter { seen.contains($0) }
    }

    /// Where a pin's item is in the form.
    public func itemPath(of pin: ReportPin) -> (room: Int, item: Int)? {
        guard let key = pin.itemKey, let r = roomIndex(named: pin.room),
              let i = rooms[r].items.firstIndex(where: { $0.id.uuidString == key }) else { return nil }
        return (r, i)
    }

    public func item(of pin: ReportPin) -> ReportItem? {
        itemPath(of: pin).map { rooms[$0.room].items[$0.item] }
    }

    /// What the bubble says: the first part of the item's name, as on the mockup.
    public func label(of pin: ReportPin) -> String {
        guard let item = item(of: pin) else { return pin.isMaintenance ? "Maintenance: marked" : "Marked" }
        let first = item.name.split(separator: "/").first.map(String.init) ?? item.name
        let name = first.prefix(1).uppercased() + first.dropFirst()
        return pin.isMaintenance ? "Maintenance: \(name)" : name
    }

    /// Red when the line it points at says something is wrong, or maintenance was asked for.
    public func needsAttention(_ pin: ReportPin) -> Bool {
        pin.isMaintenance || (item(of: pin)?.state(phase).needsAttention ?? false)
    }

    /// The comment printed with a pin: the report line's, then the pin's own note.
    public func comment(of pin: ReportPin) -> String {
        [item(of: pin)?.state(phase).comment ?? "", pin.note].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    public var maintenancePins: [ReportPin] { pinList.filter(\.isMaintenance).sorted { $0.time < $1.time } }

    /// Bubbles to show at `time`, with where each sits on the upright picture. A pin placed in the
    /// home follows the camera while it is in the room on screen; any other shows for a few seconds
    /// around its moment, where it was tapped.
    public func visiblePins(at time: Double, track: WalkTrack?) -> [(pin: ReportPin, at: Point2)] {
        let current = room(at: time)
        var out: [(pin: ReportPin, at: Point2)] = []
        for pin in pinList {
            if let world = pin.world, let track, track.canTrack, PinGeometry.camera(at: time, in: track.cameras) != nil {
                if let current, ConditionReport.normalise(current) != ConditionReport.normalise(pin.room) { continue }
                if let p = PinGeometry.locate(world, at: time, in: track) { out.append((pin, p)) }
            } else if abs(time - pin.time) <= ReportPin.window {
                out.append((pin, pin.screen))
            }
        }
        return out
    }

    /// Adds a bubble for a line of the form and returns it.
    @discardableResult
    public mutating func addPin(room: String, itemKey: String?, time: Double, screen: Point2, track: WalkTrack?) -> ReportPin {
        let world = track.flatMap { PinGeometry.place(tap: screen, at: time, in: $0) }
        let pin = ReportPin(room: room, itemKey: itemKey, time: time, world: world, screenX: screen.x, screenY: screen.y)
        pins = pinList + [pin]
        return pin
    }

    /// Bubbles for what the analysis found: one per line it flagged, at the moment of the frame it
    /// pointed to and the middle of its box. `time` gives a key frame's moment in the video.
    /// A bubble names its row on the picture, so it is only put down where the AI boxed that very item
    /// in that still, was sure of it, and the box is where such a thing can be (never "Lights" on the
    /// floor or "Doors" on a toy). Rows without such a box keep what was written, with no bubble.
    @discardableResult
    public mutating func addPins(for findings: [InspectionFinding], track: WalkTrack?, time: (Int) -> Double?) -> Int {
        var added = 0
        for f in findings {
            guard let index = f.frameIndex, let t = time(index),
                  let r = roomIndex(named: f.room), let i = itemIndex(named: f.item, inRoom: r) else { continue }
            let flagged = f.clean == false || f.undamaged == false || f.working == false || !(f.comment ?? "").isEmpty
            let key = rooms[r].items[i].id.uuidString
            guard flagged, !pinList.contains(where: { $0.itemKey == key }) else { continue }
            guard f.photoCheck == LabelVerdict.verified.rawValue, let b = f.box, b.count == 4,
                  LabelSanity.fits(item: rooms[r].items[i].name, box: b, aim: nil, view: nil, firstPartOnly: true) else { continue }
            let spot = Point2(b[0] + b[2] / 2, b[1] + b[3] / 2)
            addPin(room: rooms[r].name, itemKey: key, time: t, screen: spot, track: track)
            added += 1
        }
        return added
    }

    /// Takes a pin off the video. The report line keeps what was written on it.
    public mutating func removePin(_ id: UUID) {
        pins = pinList.filter { $0.id != id }
    }

    /// Keeps pins with their room when it is renamed.
    public mutating func renamePins(from old: String, to new: String) {
        guard var list = pins else { return }
        for i in list.indices where list[i].room == old { list[i].room = new }
        pins = list
        if var spans = roomSpans {
            for i in spans.indices where spans[i].room == old { spans[i].room = new }
            roomSpans = spans
        }
    }
}
