import Foundation

/// "Room removed · Undo": a reversible delete happens at once, and for a few seconds the thing as it
/// was before can be put back. Used instead of "Are you sure?" for anything that can be undone.
/// Whole homes and reports, a discarded scan and sending are still confirmed first.
public struct UndoOffer<Snapshot> {
    /// How long Undo stays on the screen.
    public static var life: TimeInterval { 5 }

    public let id: UUID
    /// "Room removed", shown beside Undo.
    public let label: String
    /// Everything as it was just before the delete.
    public let before: Snapshot
    public let madeAt: Date

    public init(label: String, before: Snapshot, madeAt: Date = Date()) {
        self.id = UUID()
        self.label = label
        self.before = before
        self.madeAt = madeAt
    }

    public func isLive(now: Date = Date()) -> Bool {
        now.timeIntervalSince(madeAt) < Self.life
    }
}

/// Holds the one undo offer on a screen. A new delete replaces the old offer: Undo always takes back
/// the last thing removed.
public struct UndoShelf<Snapshot> {
    public private(set) var offer: UndoOffer<Snapshot>?

    public init() {}

    /// Keeps `before` and returns the offer to show.
    @discardableResult
    public mutating func keep(_ label: String, before: Snapshot, now: Date = Date()) -> UndoOffer<Snapshot> {
        let made = UndoOffer(label: label, before: before, madeAt: now)
        offer = made
        return made
    }

    /// Undo tapped: the snapshot, if the offer is still live. The shelf is empty afterwards either way.
    public mutating func take(now: Date = Date()) -> Snapshot? {
        defer { offer = nil }
        guard let offer, offer.isLive(now: now) else { return nil }
        return offer.before
    }

    /// The toast timed out.
    public mutating func expire(now: Date = Date()) {
        if let offer, !offer.isLive(now: now) { self.offer = nil }
    }
}

/// The words on the toast.
public enum UndoLabels {
    public static func removed(_ what: String) -> String {
        let name = what.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return "Removed" }
        return name.prefix(1).uppercased() + name.dropFirst() + " removed"
    }
}

public extension ConditionReport {
    /// Takes a room off the report and returns the report as it was, for Undo.
    @discardableResult
    mutating func removeRoomKeepingUndo(_ id: UUID) -> ConditionReport {
        let before = self
        rooms.removeAll { $0.id == id }
        return before
    }
}
