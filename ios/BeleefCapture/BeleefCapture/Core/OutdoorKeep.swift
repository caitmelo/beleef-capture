import Foundation

// A balcony, deck or terrace is never lost: it is kept through a rescan and a rebuild, a rescan of it
// adds to it (a measured outline replaces an estimate, never the other way), and it is always drawn
// with its size like a room. When the app can't measure one it says so, with one tap to type the size.

extension PlanCheck {
    /// "Balcony's size is estimated / couldn't be measured": answered with Remove or Type size.
    public static let outdoorSize = "outdoorSize"
    /// Something seen in the video and put on the plan (`roomID` is the item): kept unless removed.
    public static let feature = "feature"
}

extension Floor {
    func displayName(_ room: Room) -> String {
        let n = room.name.trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? room.kind.title : n
    }

    /// Outdoor areas drawn on this level: balconies, decks, patios and terraces.
    public var outdoorRooms: [Room] {
        rooms.filter { Floor.isOutdoorKind($0.kind) && !$0.isVoid && !$0.isHiddenOnPlan }
    }

    /// Whether this outdoor area's size is only an estimate (the AI's, from the video).
    public func isEstimatedOutdoor(_ id: UUID) -> Bool {
        (checks ?? []).contains { $0.kind == PlanCheck.outdoorSize && $0.roomID == id }
    }

    mutating func addCheck(_ check: PlanCheck) {
        var list = checks ?? []
        list.append(check)
        checks = list
    }

    /// An outdoor area whose size the app estimated: its size is printed, and a check says it is an
    /// estimate, with Type size or Remove.
    public mutating func noteEstimatedOutdoor(_ id: UUID) {
        guard let i = rooms.firstIndex(where: { $0.id == id }) else { return }
        rooms[i].showSize = true
        guard !isEstimatedOutdoor(id) else { return }
        let name = displayName(rooms[i])
        addCheck(PlanCheck(kind: PlanCheck.outdoorSize,
                           text: "\(name): size estimated from the video, not measured. Type its size, or outline it on a rescan (More › Outline a balcony or deck).",
                           roomID: id))
    }

    /// A built-in put on the plan from the video: noted, so it can be traced and removed in one tap.
    public mutating func noteVideoBuiltIn(_ iconID: UUID, text: String) {
        addCheck(PlanCheck(kind: PlanCheck.feature, text: text, roomID: iconID))
    }

    /// Every outdoor area prints its size, like a room. One that can't be measured (too thin, no
    /// outline) gets a check saying so, with one tap to type its size. Returns what it did.
    @discardableResult
    public mutating func measureOutdoorAreas() -> [String] {
        var done: [String] = []
        for room in outdoorRooms {
            guard let i = rooms.firstIndex(where: { $0.id == room.id }) else { continue }
            let name = displayName(room)
            if let s = size(of: room), s.length >= 0.5, s.width >= 0.3, area(of: room) >= 0.5 {
                if !rooms[i].showSize {
                    rooms[i].showSize = true
                    done.append("\(name) shows its size")
                }
            } else if !isEstimatedOutdoor(room.id) {
                addCheck(PlanCheck(kind: PlanCheck.outdoorSize,
                                   text: "\(name) couldn't be measured from the scan. Type its size, or outline it on a rescan (More › Outline a balcony or deck).",
                                   roomID: room.id))
                done.append("\(name) couldn't be measured: asked for its size")
            }
        }
        return done
    }

    /// A room just closed by walls where a balcony or deck was outlined or estimated is that outdoor
    /// area, now measured: it takes the outline's kind and name, and the outline goes.
    mutating func absorbOutdoorSections(newRooms: Set<UUID>) {
        guard !newRooms.isEmpty else { return }
        let sections = rooms.filter(\.isOutdoorArea)
        guard !sections.isEmpty else { return }
        var gone = Set<UUID>()
        for id in newRooms {
            guard let i = rooms.firstIndex(where: { $0.id == id }) else { continue }
            let poly = polygon(of: rooms[i])
            guard poly.count >= 3 else { continue }
            for s in sections where !gone.contains(s.id) {
                let outline = polygon(of: s)
                guard outline.count >= 3, PolygonOverlap.share(poly, outline) >= 0.5 else { continue }
                if rooms[i].kind == .other || rooms[i].kind == .hallway { rooms[i].kind = s.kind }
                if rooms[i].name.isEmpty { rooms[i].name = s.name }
                rooms[i].showSize = true
                gone.insert(s.id)
            }
        }
        guard !gone.isEmpty else { return }
        rooms.removeAll { gone.contains($0.id) }
        checks?.removeAll { c in c.roomID.map { gone.contains($0) } ?? false }
        pruneVertices()
    }

    /// The walls' extent, without outdoor outlines.
    var wallBox: PlanQuality.Box? {
        let pts = wallSegments.flatMap { [$0.0, $0.1] }
        return pts.isEmpty ? nil : PlanQuality.Box(pts)
    }

    /// After a rebuild: each balcony, deck or terrace the plan had is put back where the rebuilt plan
    /// has nothing there. Only when the rebuilt walls sit where the old ones did (the plan wasn't moved
    /// by hand). An estimated one stays marked as estimated. Returns how many came back.
    @discardableResult
    public mutating func keepOutdoorAreas(from old: Floor) -> Int {
        guard let now = wallBox, let then = old.wallBox else { return 0 }
        let reach = 0.6
        guard abs(now.minX - then.minX) < reach, abs(now.maxX - then.maxX) < reach,
              abs(now.minY - then.minY) < reach, abs(now.maxY - then.maxY) < reach else { return 0 }
        var added = 0
        for room in old.outdoorRooms {
            let outline = old.polygon(of: room)
            guard outline.count >= 3, Geometry.area(outline) >= 0.5 else { continue }
            let covered = rooms.contains { r in
                let p = polygon(of: r)
                return p.count >= 3 && PolygonOverlap.share(outline, p) >= 0.3
            }
            if covered { continue }
            guard let id = addOutdoorArea(outline, kind: room.kind),
                  let i = rooms.firstIndex(where: { $0.id == id }) else { continue }
            if !PlanNames.isAutomatic(room.name) { rooms[i].name = room.name }
            rooms[i].showSize = true
            if old.isEstimatedOutdoor(room.id) { noteEstimatedOutdoor(id) }
            added += 1
        }
        if added > 0 { renumberRooms() }
        return added
    }

    /// Balconies and decks outlined in a scan being added to the plan come with it. One already on
    /// the plan there is never replaced with nothing: an estimate gives way to the outline, and of two
    /// outlines the bigger stays. Returns how many were added.
    @discardableResult
    mutating func takeOutdoorAreas(of piece: Floor, angle: Double, offset: Point2) -> Int {
        var added = 0
        for room in piece.rooms where room.isOutdoorArea {
            let outline = piece.polygon(of: room).map { piece.placed($0, angle: angle, offset: offset) }
            guard outline.count >= 3, Geometry.area(outline) >= 0.5 else { continue }
            // Walls now closing it: that room is the measured outdoor area already.
            if rooms.contains(where: { r in !r.isSection && PolygonOverlap.share(outline, polygon(of: r)) >= 0.5 }) { continue }
            if let old = rooms.first(where: { r in r.isOutdoorArea && PolygonOverlap.share(outline, polygon(of: r)) >= 0.3 }) {
                guard isEstimatedOutdoor(old.id) || Geometry.area(outline) > area(of: old) else { continue }
                rooms.removeAll { $0.id == old.id }
                checks?.removeAll { $0.roomID == old.id }
                pruneVertices()
            }
            guard let id = addOutdoorArea(outline, kind: room.kind),
                  let i = rooms.firstIndex(where: { $0.id == id }) else { continue }
            rooms[i].showSize = true
            added += 1
        }
        return added
    }
}
