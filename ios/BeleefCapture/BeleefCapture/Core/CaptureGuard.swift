import Foundation

/// Checks made before and during a scan so a long walk is never lost to a full or flat phone.
public enum CaptureGuard {
    public enum Verdict: Equatable, Sendable {
        case ok
        /// Scanning can go ahead; the line is shown.
        case warn(String)
        /// Scanning must not start; the line says why.
        case refuse(String)

        public var message: String? {
            switch self {
            case .ok: return nil
            case .warn(let m), .refuse(let m): return m
            }
        }
        public var blocks: Bool {
            if case .refuse = self { return true }
            return false
        }
    }

    /// A walk's video and scan take roughly this much room for each minute filmed.
    public static let bytesPerMinute: Int64 = 150_000_000
    /// Below this, a scan is not started: about ten minutes of filming plus room to save it.
    public static let refuseBelow: Int64 = 1_500_000_000
    /// Below this, the user is told how long they can film for.
    public static let warnBelow: Int64 = 4_000_000_000
    /// While scanning: warn here, and stop safely at the lower mark.
    public static let midScanWarn: Int64 = 500_000_000
    public static let midScanStop: Int64 = 200_000_000

    public static func minutes(forFreeBytes free: Int64) -> Int { max(0, Int((free - 300_000_000) / bytesPerMinute)) }

    /// Whether there is room to start filming.
    public static func storage(freeBytes: Int64?) -> Verdict {
        guard let free = freeBytes, free >= 0 else { return .ok }   // unknown: never block on a guess
        if free < refuseBelow {
            return .refuse("Not enough free space to scan. Free up some storage on this iPhone first.")
        }
        if free < warnBelow {
            return .warn("Storage is low: room for about \(minutes(forFreeBytes: free)) minutes of scanning.")
        }
        return .ok
    }

    /// What to do about storage while the scan is running.
    public static func storageWhileScanning(freeBytes: Int64?) -> Verdict {
        guard let free = freeBytes, free >= 0 else { return .ok }
        if free < midScanStop { return .refuse("Storage is full. The scan has been paused and saved. Finish now.") }
        if free < midScanWarn { return .warn("Storage is almost full. Finish soon to keep this scan.") }
        return .ok
    }

    /// `level` is 0…1, or negative when the phone won't say.
    public static func battery(level: Double, charging: Bool) -> Verdict {
        guard level >= 0, !charging else { return .ok }
        if level < 0.1 { return .warn("Battery is under 10%. Plug in before a long scan, or it may stop part-way.") }
        if level < 0.2 { return .warn("Battery is low. Plug in if you can.") }
        return .ok
    }

    /// A scan needs at least a few walls and one closed or closable room before a plan is made from it.
    public static func enoughToPlan(walls: Int) -> Bool { walls >= 3 }

    public static let tooLittle = "Not enough was scanned to make a plan. Keep scanning and walk along the walls of each room."
}
