import Foundation

/// How warm the phone is, in the same four steps as `ProcessInfo.ThermalState`.
public enum HeatLevel: Int, Comparable, Codable, Sendable {
    case nominal = 0, fair, serious, critical

    public static func < (a: HeatLevel, b: HeatLevel) -> Bool { a.rawValue < b.rawValue }

    public var name: String {
        switch self {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        }
    }
}

/// What the scanner does at each heat level. Pure, so it is tested without a phone; the scan
/// engine reads it whenever the phone's thermal state changes.
///
/// Every scan runs in Cool mode: 1280×720 video at 24 fps, the mesh grid every 2 s, the drawn wireframe
/// a few times a second, AI cues only for inspections. The plan itself is only built after the scan.
/// As the phone warms it does less: at fair the wireframe redraws once a second, the screen dims and the
/// video slows; at serious the wireframe redraws every 2 s and the video is a few key stills a second.
/// Heat never restarts the room capture: a restart is where the scan can lose its place. The scan itself (RoomPlan) never stops
/// for heat until the phone says it is critical, when the scan pauses on the same path as a user
/// pause, saving everything so it can be carried on once the phone has cooled.
public enum ThermalPolicy {

    /// The before-scan page.
    public struct BeforeScan: Equatable, Sendable {
        /// One line of advice, or nil when all is well.
        public var advice: String?
        /// Too hot to start.
        public var blocked: Bool
    }

    /// The scan's settings at one heat level.
    public struct Settings: Equatable, Sendable {
        /// Video frames a second; 0 is paused. Inspections keep a slow video even when warm.
        public var videoFPS: Int
        /// Seconds between mesh-grid updates; nil is off.
        public var meshEvery: Double?
        /// The drawn wireframe over the camera. It stays on whenever the scan runs: it is how the user sees
        /// what has been captured, so a warm phone draws it less often instead of hiding it.
        public var wireframe: Bool
        /// Seconds between wireframe redraws.
        public var wireEvery: Double = 0.45
        /// Live AI damage checks.
        public var liveChecks: Bool
        /// Turn the screen down and keep it from sleeping the scan: less to power, less heat.
        public var dimScreen: Bool
        /// The line shown on the scan screen, or nil.
        public var line: String?
        /// Offer "Pause for 2 minutes".
        public var suggestPause: Bool
        /// Pause the scan now, saving everything.
        public var autoPause: Bool
    }

    public static let lowBattery: Float = 0.20
    /// Minutes of continuous scanning before suggesting a break.
    public static let longScanMinutes: Double = 20
    /// The suggested pause when warm, and the cool-down offered between floors.
    public static let warmPauseSeconds = 120
    public static let floorCoolSeconds = 60
    /// The shortest cool-down after the phone got too hot.
    public static let criticalCoolSeconds = 120
    /// Key stills a second while the phone is hot: enough for the AI check and the report.
    public static let keyStillFPS = 2
    /// Screen brightness while warm, as a fraction of what it was.
    public static let dimmedBrightness = 0.35

    /// What to do to cool a phone that has stopped the scan. Never the fridge or freezer: cold
    /// followed by room air makes water form inside the phone.
    public static let coolingTips: [String] = [
        "Take the case off.",
        "Move out of the sun, into shade or a cool room.",
        "Use the car's air conditioning if you're in the car.",
        "Never put it in the fridge or freezer: the sudden cold can damage it.",
    ]
    public static let savedAndResumeLine = "Everything so far is saved. Resume once it has cooled, or finish with what you have: your scan won't be lost."

    public static func beforeScan(_ level: HeatLevel, charging: Bool, battery: Float?) -> BeforeScan {
        if level >= .serious {
            return BeforeScan(advice: "Too hot to scan safely — wait until it cools", blocked: true)
        }
        var tips: [String] = []
        if level >= .fair { tips.append("let it cool for a few minutes") }
        if charging { tips.append("unplug the charger") }
        if level >= .fair || charging { tips.append("take it out of its case") }
        if let battery, battery >= 0, battery < lowBattery {
            tips.append(charging ? "the battery is low, so scan in short stretches" : "charge it first or scan in short stretches")
        }
        guard !tips.isEmpty else { return BeforeScan(advice: nil, blocked: false) }
        let head = level >= .fair ? "Phone is warm" : (charging ? "Phone is charging" : "Battery is low")
        return BeforeScan(advice: head + " — " + tips.joined(separator: ", "), blocked: false)
    }

    public static func settings(_ level: HeatLevel, inspection: Bool) -> Settings {
        switch level {
        case .nominal:
            return Settings(videoFPS: 24, meshEvery: 2, wireframe: true, liveChecks: inspection,
                            dimScreen: false, line: nil, suggestPause: false, autoPause: false)
        case .fair:
            return Settings(videoFPS: 12, meshEvery: 4, wireframe: true, wireEvery: 1.0, liveChecks: inspection,
                            dimScreen: true, line: "Phone warming, slowing down to keep going",
                            suggestPause: false, autoPause: false)
        case .serious:
            return Settings(videoFPS: inspection ? 8 : keyStillFPS, meshEvery: nil, wireframe: true, wireEvery: 2.0, liveChecks: false,
                            dimScreen: true,
                            line: "Phone is hot — keeping key stills only so scanning can continue",
                            suggestPause: true, autoPause: false)
        case .critical:
            return Settings(videoFPS: 0, meshEvery: nil, wireframe: false, liveChecks: false,
                            dimScreen: true,
                            line: "The iPhone got too hot, so the scan paused itself. Everything so far is saved.",
                            suggestPause: false, autoPause: true)
        }
    }

    /// A paused-for-heat scan carries on only once the phone is fair or cooler.
    public static func canResume(_ level: HeatLevel) -> Bool { level <= .fair }

    /// Offer a short cool-down when moving to another floor.
    public static func offerFloorCoolDown(_ level: HeatLevel) -> Bool { level >= .fair }

    /// Suggest finishing this floor or pausing after a long continuous stretch.
    public static func suggestBreak(scanningSeconds: Double) -> Bool { scanningSeconds >= longScanMinutes * 60 }

    /// "m:ss" for a countdown.
    public static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}
