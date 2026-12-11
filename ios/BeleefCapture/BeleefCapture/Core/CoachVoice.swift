import Foundation

/// The coach's words on the scan screen. Keep these in step with processor/src/scan-coach.ts.
/// The spoken coach (`CoachVoiceLines`) reads from the same lines, so text and voice never drift apart.
public enum CoachCopy {
    public static let move = "Move iPhone to start"
    public static let brief = "Walk slowly. White lines stay on what you have scanned."
    public static let slow = "Slow down"
    public static let ceiling = "Point at the ceiling corner"
    public static let edge = "Walk the edge of the room"
    public static let missed = "You missed this wall"
    public static let stairs = "Walk up the stairs, then scan the landing"
    public static let slower = "Move slower"
    public static let relocalize = "Point at where you stopped"
    public static let dark = "It's quite dark. Turn on a light."
    public static let battery = "Battery is low. Plug in if you can."
    public static let hot = "The iPhone is very hot. Your scan is saved: resume when it cools."
    public static let onStairs = "On the stairs: point the phone up the stairs, keep the steps in view, go slowly."
    public static let plain = "Plain dark walls are hard to track. Keep the floor and furniture in view."
    /// A question card while scanning.
    public static let liveQuestion = "What's this? Tap the card"
    public static let lost = "Hold still, then point back where you were"
    public static let finish = "Tap Finish scan when you're done"
    /// Said once at the start of a scan: the user can name anything by tapping it.
    public static let tapToName = "Tap anything to say what it is"
}

/// What the coach says out loud for each line on the screen: short, and never more than the screen says.
public enum CoachVoiceLines {
    /// Screen line → spoken line. Anything not listed is spoken as its first short sentence.
    public static let table: [String: String] = [
        CoachCopy.move: "Move the phone to start",
        CoachCopy.brief: "Walk slowly",
        CoachCopy.slow: "Slow down",
        CoachCopy.slower: "Slow down",
        CoachCopy.ceiling: "Show me the ceiling",
        CoachCopy.edge: "Walk the edge of the room",
        CoachCopy.missed: "You missed this wall",
        CoachCopy.stairs: "Walk up the stairs, then scan the landing",
        CoachCopy.relocalize: "Point at where you stopped",
        CoachCopy.dark: "Turn on a light",
        CoachCopy.battery: "Battery is low",
        CoachCopy.hot: "Phone is very hot, paused and saved",
        CoachCopy.onStairs: "Go slowly on the stairs",
        CoachCopy.plain: "Keep the floor in view",
        CoachCopy.liveQuestion: "What's this? Tap the card",
        CoachCopy.lost: "Hold still, then point back where you were",
        CoachCopy.tapToName: "Tap anything to say what it is",
        ScanCue.stepBack.rawValue: "Step back a little",
        ScanCue.glass.rawValue: "Glass ahead, walk along it slowly",
        ScanCue.bigRoom.rawValue: "Big room, walk the edges first",
        ThermalPolicy.criticalLine: "Phone is very hot, paused and saved",
        CaptureCoach.areaTip: "Move closer and hold",
    ]

    /// Lines that matter more than a coverage tip: they go ahead of one that is waiting.
    public static func isUrgent(_ spoken: String) -> Bool {
        spoken.hasPrefix("Phone is very hot") || spoken.hasPrefix("Floor done") || spoken.hasPrefix("Now scanning")
            || spoken.hasPrefix("Back on the")
    }

    /// The spoken form of a screen line, or nil when it is too long to say while walking.
    public static func spoken(for screen: String) -> String? {
        let text = screen.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        // "Turn the lights on" is said by the scan itself, once a room (DarkWatch), never each time it shows.
        if text == ScanCue.dark.rawValue { return nil }
        if let line = table[text] { return line }
        var first = text
        if let end = text.firstIndex(where: { $0 == "." || $0 == ":" || $0 == "!" }) {
            first = String(text[..<end])
        }
        first = first.replacingOccurrences(of: " — ", with: ", ").replacingOccurrences(of: " ✓", with: "")
        let words = first.split(separator: " ").count
        guard words > 0, words <= 9 else { return nil }
        return first
    }

    /// "Floor done, head upstairs" when there is a floor above to go to.
    public static func floorDone(goUp: Bool) -> String { goUp ? "Floor done, head upstairs" : "Floor done" }
}

/// When the coach may speak. Pure, so the rules are tested without a phone:
/// - never two lines within `minGap` seconds,
/// - never the same line again within `repeatWindow` seconds,
/// - never while the user is speaking (a note, or naming something they held on).
/// A line that can't be said yet waits a few seconds; a newer line takes its place, and a line
/// that has waited too long is dropped, so the coach never says something that is no longer on screen.
public struct CoachVoiceScheduler: Equatable, Sendable {
    public static let minGap: TimeInterval = 6
    public static let repeatWindow: TimeInterval = 60
    public static let pendingLife: TimeInterval = 8

    public private(set) var lastSpokenAt: Date?
    public private(set) var said: [String: Date] = [:]
    public private(set) var pending: String?
    private var pendingAt: Date?
    private var pendingUrgent = false
    public private(set) var userSpeaking = false

    public init() {}

    /// A new line is on the screen. Returns it if it may be said now; otherwise it may wait.
    public mutating func offer(_ line: String, now: Date) -> String? {
        let line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, !recentlySaid(line, now: now) else { return nil }
        let urgent = CoachVoiceLines.isUrgent(line)
        if canSpeak(now: now) {
            return speak(line, now: now)
        }
        // A coverage tip never pushes out a heat or floor line that is waiting.
        if pending == nil || urgent || !pendingUrgent {
            pending = line
            pendingAt = now
            pendingUrgent = urgent
        }
        return nil
    }

    /// Called about once a second: the waiting line, if it may be said now.
    public mutating func tick(now: Date) -> String? {
        guard let line = pending, let at = pendingAt else { return nil }
        if now.timeIntervalSince(at) > Self.pendingLife {
            clearPending()
            return nil
        }
        guard canSpeak(now: now), !recentlySaid(line, now: now) else { return nil }
        clearPending()
        return speak(line, now: now)
    }

    /// The user started talking (a spoken note, or naming something by voice). Nothing is said meanwhile.
    public mutating func userStarted() { userSpeaking = true }

    /// The user stopped talking. The gap starts again, so the coach doesn't talk straight over the end of a note.
    public mutating func userStopped(now: Date) {
        guard userSpeaking else { return }
        userSpeaking = false
        lastSpokenAt = max(lastSpokenAt ?? .distantPast, now.addingTimeInterval(-Self.minGap + 2))
    }

    public func canSpeak(now: Date) -> Bool {
        guard !userSpeaking else { return false }
        guard let last = lastSpokenAt else { return true }
        return now.timeIntervalSince(last) >= Self.minGap
    }

    public func recentlySaid(_ line: String, now: Date) -> Bool {
        guard let at = said[line] else { return false }
        return now.timeIntervalSince(at) < Self.repeatWindow
    }

    private mutating func speak(_ line: String, now: Date) -> String {
        lastSpokenAt = now
        said[line] = now
        // Old entries are let go so the record stays small over a long scan.
        said = said.filter { now.timeIntervalSince($0.value) < Self.repeatWindow }
        if pending == line { clearPending() }
        return line
    }

    private mutating func clearPending() {
        pending = nil
        pendingAt = nil
        pendingUrgent = false
    }
}
