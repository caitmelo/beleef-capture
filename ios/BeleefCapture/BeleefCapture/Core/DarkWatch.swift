import Foundation

/// "Turn the lights on": the camera's light estimate watched through the scan. Low light for more than two
/// seconds shows the line on the coach pill and says it out loud once a room, before tracking gets worse
/// (ARKit tracks badly under about 50 lux; the line comes well before that). A quick shadow (a hand over the
/// camera, a turn past a dark doorway) is never enough, and once shown the room must be clearly lit again
/// before it counts as light, so the line does not flicker.
public struct DarkWatch: Equatable, Sendable {
    /// ARKit's ambient intensity (lumens; about 1000 is a well-lit room). Below this is dark.
    public static let darkBelow = 120.0
    /// Back above this, the room is lit again.
    public static let lightAbove = 200.0
    /// How long it must stay dark before the line shows.
    public static let holdSeconds = 2.0
    /// The coach pill's words, and the spoken line.
    public static let line = "Turn the lights on"

    private var darkSince: Double?
    public private(set) var isDark = false
    private var spoken = false

    public init() {}

    /// A new reading (nil when the camera gives none). Returns whether the room is dark now.
    @discardableResult
    public mutating func note(intensity: Double?, now: Double) -> Bool {
        guard let lux = intensity else {
            darkSince = nil
            return isDark
        }
        if isDark {
            if lux > Self.lightAbove {
                isDark = false
                darkSince = nil
            }
            return isDark
        }
        if lux < Self.darkBelow {
            let since = darkSince ?? now
            darkSince = since
            if now - since > Self.holdSeconds { isDark = true }
        } else {
            darkSince = nil
        }
        return isDark
    }

    /// Whether to say the line out loud now: once a room, only while it is dark.
    public mutating func shouldSpeak() -> Bool {
        guard isDark, !spoken else { return false }
        spoken = true
        return true
    }

    /// A new room: the line may be said again (it still needs two dark seconds).
    public mutating func newRoom() {
        spoken = false
    }
}
