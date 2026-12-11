import Foundation

// The inspector's own close-ups: photos taken with the camera button, picked from the library, or
// taken with the phone's camera while filming. Each goes to the room and row it shows. The AI names
// the room and row from the report's own lists; when the photo was taken is a strong hint, because
// the video says which room the inspector was in at that moment. Pure Foundation, tested with
// `swift test`.

/// What the AI said one photo shows.
public struct OwnPhotoGuess: Equatable, Sendable {
    public var room: String?
    public var row: String?
    public var sure: Bool

    public init(room: String? = nil, row: String? = nil, sure: Bool = false) {
        self.room = room
        self.row = row
        self.sure = sure
    }
}

public enum OwnPhotoSorter {
    /// How long after filming ended a photo still counts as taken during the inspection.
    public static let after: TimeInterval = 30 * 60

    /// The room the video was in when a photo was taken by the clock: the moment inside a clip, or the
    /// last room filmed before it (a photo taken after the video stopped, or between two clips). Nil
    /// outside the inspection (before filming, or more than 30 minutes after it).
    public static func timeRoom(takenAt: Date, clips: [ReportClip], spans: [RoomSpan]) -> String? {
        guard let window = ClipTimeline.window(clips, after: after), takenAt >= window.start.addingTimeInterval(-60),
              takenAt <= window.end, !spans.isEmpty else { return nil }
        let t = ClipTimeline.videoTime(at: takenAt, in: clips) ?? 0
        return (spans.last { $0.start <= t + 0.01 } ?? spans[0]).room
    }

    /// True when a photo was taken while the inspection was filmed or within 30 minutes after.
    public static func duringInspection(_ date: Date, clips: [ReportClip]) -> Bool {
        guard let window = ClipTimeline.window(clips, after: after) else { return false }
        return date >= window.start && date <= window.end
    }

    /// Where a photo goes: the report room (by index) and, when one was named, its row (by index).
    /// The time is the strong hint: among rooms of one kind (Bedroom 2 or Bedroom 3) it decides; the AI
    /// overrules it only when it is sure the photo shows another kind of room. Nil when neither says.
    public static func place(_ guess: OwnPhotoGuess?, timeRoom: String?, rooms: [(name: String, rows: [String])]) -> (room: Int, row: Int?)? {
        let names = rooms.map(\.name)
        func index(_ name: String?) -> Int? {
            guard let name, !RoomMatcher.isMeaningless(name) else { return nil }
            return RoomMatcher.index(of: name, in: names)
        }
        let byAI = index(guess?.room), byTime = index(timeRoom)
        let room: Int
        switch (byAI, byTime) {
        case (nil, nil): return nil
        case (let a?, nil): room = a
        case (nil, let t?): room = t
        case (let a?, let t?):
            if a == t || RoomMatcher.family(of: names[a]) == RoomMatcher.family(of: names[t]) {
                room = t
            } else {
                room = guess?.sure == true ? a : t
            }
        }
        return (room, row(guess?.row, in: rooms[room].rows))
    }

    /// The row a name means among a room's rows: the same name, then the same item key, then a name
    /// that contains it.
    public static func row(_ name: String?, in rows: [String]) -> Int? {
        guard let name, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let key = ConditionReport.normalise(name)
        if let i = rows.firstIndex(where: { ConditionReport.normalise($0) == key }) { return i }
        let item = ComparisonKeys.itemKey(name)
        if item != "other", let i = rows.firstIndex(where: { ComparisonKeys.itemKey($0) == item }) { return i }
        return rows.firstIndex { ConditionReport.normalise($0).contains(key) || key.contains(ConditionReport.normalise($0)) }
    }

    /// The AI's reply: `{"photos": [{"n": 1, "room": "Bedroom 2", "row": "walls/picture hooks", "sure": true}]}`
    /// or the list alone. By photo number.
    public static func parse(_ text: String) -> [Int: OwnPhotoGuess] {
        guard let start = text.firstIndex(where: { $0 == "{" || $0 == "[" }) else { return [:] }
        let slice = String(text[start...])
        let end = slice.lastIndex(where: { $0 == "}" || $0 == "]" }).map { slice.index(after: $0) } ?? slice.endIndex
        guard let data = String(slice[..<end]).data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) else { return [:] }
        let object = json as? [String: Any]
        let list: [Any] = (object?["photos"] as? [Any]) ?? (json as? [Any]) ?? []
        var out: [Int: OwnPhotoGuess] = [:]
        for case let row as [String: Any] in list {
            guard let n = (row["n"] as? NSNumber)?.intValue ?? (row["photo"] as? NSNumber)?.intValue else { continue }
            func text(_ key: String) -> String? {
                guard let s = row[key] as? String else { return nil }
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty || RoomMatcher.isMeaningless(t) ? nil : t
            }
            let sure = (row["sure"] as? Bool) ?? ((row["sure"] as? NSNumber)?.intValue == 1)
            out[n] = OwnPhotoGuess(room: text("room"), row: text("row"), sure: sure)
        }
        return out
    }
}

extension ConditionReport {
    /// Puts one of the inspector's photos where it was sorted to: on the row, or with the room's photos.
    public mutating func addOwnPhoto(_ photo: ReportPhoto, room r: Int, row: Int?) {
        guard rooms.indices.contains(r) else { return }
        if let row, rooms[r].items.indices.contains(row) {
            rooms[r].items[row].photos.append(photo)
        } else {
            rooms[r].loosePhotos.append(photo)
        }
    }

    /// "Move to…": takes a photo off wherever it is and puts it on another row, or with a room's photos
    /// when `item` is nil. A photo moved by hand is kept under its new row's name.
    @discardableResult
    public mutating func movePhoto(_ id: UUID, toRoom roomID: UUID, item itemID: UUID?) -> Bool {
        guard let to = rooms.firstIndex(where: { $0.id == roomID }) else { return false }
        if let itemID, !rooms[to].items.contains(where: { $0.id == itemID }) { return false }
        var found: ReportPhoto?
        for r in rooms.indices {
            if let k = rooms[r].loosePhotos.firstIndex(where: { $0.id == id }) {
                found = rooms[r].loosePhotos.remove(at: k)
            }
            for i in rooms[r].items.indices {
                if let k = rooms[r].items[i].photos.firstIndex(where: { $0.id == id }) {
                    found = rooms[r].items[i].photos.remove(at: k)
                }
            }
        }
        guard var photo = found else { return false }
        if let itemID, let i = rooms[to].items.firstIndex(where: { $0.id == itemID }) {
            photo.labelCheck = "kept"
            rooms[to].items[i].photos.append(photo)
        } else {
            rooms[to].loosePhotos.append(photo)
        }
        return true
    }
}
