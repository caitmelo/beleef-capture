import Foundation

// No blanks at Finalise. A row is complete when Clean and Undamaged have an answer (Y, N or N/A),
// or the row is marked Not inspected. Working is answered when it was tested (Y, N, or Not tested
// by the inspector); a blank Working never holds the report up, so the app never has to switch
// Not tested on by itself. A room the property
// doesn't have, or one that could not be seen, is complete as it stands. Nothing forces a
// particular answer: N/A and Not inspected are always there.

extension ConditionReport {
    public func isNotInspected(_ item: ReportItem) -> Bool { edgeData.notInspected?.contains(item.id.uuidString) == true }

    public mutating func setNotInspected(_ on: Bool, item id: UUID) {
        editEdge { $0.notInspected = ConditionReport.toggled($0.notInspected, id.uuidString, on: on) }
    }

    /// True for a row nobody needs to come back to.
    public func isComplete(_ item: ReportItem) -> Bool {
        if isNotInspected(item) { return true }
        let s = item.state(phase)
        if s.clean == .unset || s.undamaged == .unset { return false }
        return true
    }

    /// The room needs nothing more: not here, could not be seen, or every row is complete.
    public func roomIsSettled(_ room: ReportRoom) -> Bool {
        isNotApplicable(room) || isNotVisible(room) || isNotFilmed(room)
    }

    public func leftCount(in room: ReportRoom) -> Int {
        roomIsSettled(room) ? 0 : room.items.filter { !isComplete($0) }.count
    }

    /// Rows still blank across the whole report. Finalise waits for this to be 0.
    public var leftCount: Int { rooms.reduce(0) { $0 + leftCount(in: $1) } }

    /// The first room and row still blank, in the order of the form.
    public var firstIncomplete: (room: UUID, item: UUID)? {
        for room in rooms where !roomIsSettled(room) {
            if let item = room.items.first(where: { !isComplete($0) }) { return (room.id, item.id) }
        }
        return nil
    }

    /// Marks the row N/A in every column it asks about. Tapping again clears it.
    public mutating func setRowNotApplicable(_ on: Bool, item id: UUID) {
        for r in rooms.indices {
            guard let i = rooms[r].items.firstIndex(where: { $0.id == id }) else { continue }
            var s = rooms[r].items[i].state(phase)
            let v: Tri = on ? .notApplicable : .unset
            s.clean = v
            s.undamaged = v
            if ConditionReport.asksWorking(rooms[r].items[i].name) || !on { s.working = v }
            rooms[r].items[i].setState(s, phase)
        }
    }

    public func isRowNotApplicable(_ item: ReportItem) -> Bool {
        let s = item.state(phase)
        return s.clean == .notApplicable && s.undamaged == .notApplicable
    }

    /// "Rest of this room is clean, undamaged and working": fills only the blanks, never changes an answer.
    /// Rows marked Not inspected are left alone, and so is Working on a row that is Not tested.
    /// Returns how many rows changed.
    @discardableResult
    public mutating func fillBlanksAsGood(room id: UUID) -> Int {
        guard let r = rooms.firstIndex(where: { $0.id == id }) else { return 0 }
        var changed = 0
        for i in rooms[r].items.indices {
            let item = rooms[r].items[i]
            if isNotInspected(item) { continue }
            var s = item.state(phase)
            let before = s
            if s.clean == .unset { s.clean = .yes }
            if s.undamaged == .unset { s.undamaged = .yes }
            if s.working == .unset, ConditionReport.asksWorking(item.name), !isNotTested(item) { s.working = .yes }
            if s != before {
                rooms[r].items[i].setState(s, phase)
                changed += 1
            }
        }
        return changed
    }
}
