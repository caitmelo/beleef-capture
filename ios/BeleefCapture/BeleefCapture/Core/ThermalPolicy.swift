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
/// The scan is light from the start: the camera runs at 30 frames a second in its smallest format,
/// the walk is kept as 720p video at 15 fps (24 fps when an inspection comes from the same walk),
/// the wireframe and the small map redraw at most once a second, and nothing is checked by AI or
/// built into a plan until Finish.
///
/// The ladder:
/// - nominal and fair: nothing changes, and nothing is said.
/// - serious: quietly does less: the video becomes one still a second, the wireframe and mesh grid
///   every 3 s, the screen dims. No banner, no prompt.
/// - critical only: the scan pauses on the same path as the Pause button, saving everything and
///   keeping the camera's place, and offers Resume as soon as the phone is below critical.
/// Heat never restarts the room capture or the camera: a restart is where a scan could lose its place.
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
        /// Video frames a second; 0 is paused. 1 is a still a second.
        public var videoFPS: Int
        /// Seconds between mesh-grid updates; nil is off.
        public var meshEvery: Double?
        /// The drawn wireframe over the camera. It stays on whenever the scan runs: it is how the user sees
        /// what has been captured, so a hot phone draws it less often instead of hiding it.
        public var wireframe: Bool
        /// Seconds between wireframe redraws. Never more than once a second.
        public var wireEvery: Double = 1.0
        /// Live AI damage checks. Always off while scanning: the checks run after Finish.
        public var liveChecks: Bool
        /// Turn the screen down: less to power, less heat.
        public var dimScreen: Bool
        /// The line shown on the scan screen, or nil. Only critical says anything.
        public var line: String?
        /// Kept for older callers: the scan never suggests a pause any more.
        public var suggestPause: Bool
        /// Pause the scan now, saving everything.
        public var autoPause: Bool
        /// Seconds between updates of the live labels over the camera (what RoomPlan sees, named): twice a
        /// second while cool, every 3 s while hot, off at critical. Nil is off.
        public var labelEvery: Double? = 0.5
        /// Seconds between AI naming requests for the live labels (one small picture each, only while the
        /// phone is held still and online): while cool only. Nil is off.
        public var labelAIEvery: Double? = LiveLabelAIGate.gap
        /// Seconds between frames sent to name what is outside (the pool, the shed), only while outside:
        /// every 3 s while cool, every 8 s while hot, off at critical. Nil is off.
        public var outdoorAIEvery: Double? = OutdoorAIGate.coolEvery
    }

    public static let lowBattery: Float = 0.20
    /// Kept for older callers: there is no long-scan nudge any more.
    public static let longScanMinutes: Double = 20
    /// Video while cool: a floor-plan walk, and a walk that is also an inspection.
    public static let planVideoFPS = 15
    public static let inspectionVideoFPS = 24
    /// Stills a second while the phone is hot: one for a floor plan, two for an inspection.
    public static let keyStillFPS = 2
    public static let planStillFPS = 1
    /// The shortest side of the recorded video, in pixels (720p).
    public static let videoShortSide = 720
    /// Seconds between wireframe and small-map redraws while cool, and while hot.
    public static let coolRedraw = 1.0
    public static let hotRedraw = 3.0
    /// Screen brightness while hot, as a fraction of what it was.
    public static let dimmedBrightness = 0.35
    /// Seconds between autosaves of the rooms and the camera's map, at most.
    public static let autosaveEvery = 20.0
    /// Seconds between heat-log lines while scanning.
    public static let heatLogEvery = 10.0
    /// Seconds to find the old place after a resume before carrying on as a new part.
    public static let relocaliseSeconds = 20.0
    /// The line shown when the phone gets critical.
    public static let criticalLine = "Phone is very hot — paused and saved. Resume when it cools"

    /// What to do to cool a phone that has stopped the scan. Never the fridge or freezer: cold
    /// followed by room air makes water form inside the phone.
    public static let coolingTips: [String] = [
        "Take the case off.",
        "Move out of the sun, into shade or a cool room.",
        "Use the car's air conditioning if you're in the car.",
        "Never put it in the fridge or freezer: the sudden cold can damage it.",
    ]
    public static let savedAndResumeLine = "Everything so far is saved. Resume once it has cooled, or finish with what you have: your scan won't be lost."

    /// Only a critical phone is kept from starting. A serious one starts with a tip; fair says nothing.
    public static func beforeScan(_ level: HeatLevel, charging: Bool, battery: Float?) -> BeforeScan {
        if level >= .critical {
            return BeforeScan(advice: "Too hot to scan safely — wait until it cools", blocked: true)
        }
        var tips: [String] = []
        if charging { tips.append("unplug the charger") }
        if level >= .serious || charging { tips.append("take it out of its case") }
        if let battery, battery >= 0, battery < lowBattery {
            tips.append(charging ? "the battery is low, so scan in short stretches" : "charge it first or scan in short stretches")
        }
        guard !tips.isEmpty else { return BeforeScan(advice: nil, blocked: false) }
        let head = level >= .serious ? "Phone is warm" : (charging ? "Phone is charging" : "Battery is low")
        return BeforeScan(advice: head + " — " + tips.joined(separator: ", "), blocked: false)
    }

    public static func settings(_ level: HeatLevel, inspection: Bool) -> Settings {
        switch level {
        case .nominal, .fair:
            return Settings(videoFPS: inspection ? inspectionVideoFPS : planVideoFPS, meshEvery: 2, wireframe: true,
                            wireEvery: coolRedraw, liveChecks: false, dimScreen: false, line: nil,
                            suggestPause: false, autoPause: false)
        case .serious:
            return Settings(videoFPS: inspection ? keyStillFPS : planStillFPS, meshEvery: hotRedraw, wireframe: true,
                            wireEvery: hotRedraw, liveChecks: false, dimScreen: true, line: nil,
                            suggestPause: false, autoPause: false, labelEvery: hotRedraw, labelAIEvery: nil,
                            outdoorAIEvery: OutdoorAIGate.hotEvery)
        case .critical:
            return Settings(videoFPS: 0, meshEvery: nil, wireframe: false, wireEvery: hotRedraw, liveChecks: false,
                            dimScreen: true, line: criticalLine, suggestPause: false, autoPause: true, labelEvery: nil,
                            labelAIEvery: nil, outdoorAIEvery: nil)
        }
    }

    /// A paused-for-heat scan is offered Resume as soon as the phone is below critical.
    public static func canResume(_ level: HeatLevel) -> Bool { level < .critical }

    /// No cool-down is offered between floors any more.
    public static func offerFloorCoolDown(_ level: HeatLevel) -> Bool { false }

    /// No break is suggested after a long stretch any more: a whole house is one walk.
    public static func suggestBreak(scanningSeconds: Double) -> Bool { false }

    /// What the scan is doing, in one line for the heat log.
    public static func workload(_ s: Settings, cameraFormat: String) -> String {
        let video: String
        switch s.videoFPS {
        case 0: video = "video paused"
        case ...2: video = "stills \(s.videoFPS)/s"
        default: video = "video \(videoShortSide)p \(s.videoFPS) fps"
        }
        let mesh = s.meshEvery.map { "mesh grid every \(fmt($0)) s" } ?? "mesh grid off"
        let wire = s.wireframe ? "wireframe every \(fmt(s.wireEvery)) s" : "wireframe off"
        let labels = s.labelEvery.map { "labels every \(fmt($0)) s" } ?? "labels off"
        let namer = s.labelAIEvery.map { "label AI at most every \(fmt($0)) s" } ?? "label AI off"
        return [video, wire, mesh, labels, namer, "map every \(fmt(coolRedraw)) s", "camera " + cameraFormat, s.dimScreen ? "screen dimmed" : "screen normal"].joined(separator: ", ")
    }

    private static func fmt(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }

    /// "m:ss" for a countdown.
    public static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}

/// One of the camera formats ARKit offers.
public struct CameraFormat: Equatable, Sendable {
    public var width: Int
    public var height: Int
    public var fps: Int

    public init(width: Int, height: Int, fps: Int) {
        self.width = width
        self.height = height
        self.fps = fps
    }

    public var name: String { "\(width)x\(height)@\(fps)" }
    var pixels: Int { width * height }
    var aspect: Double { Double(max(width, height)) / Double(max(1, min(width, height))) }

    /// The format the floor-plan scan asks the camera for: the smallest picture at 30 frames a second
    /// with the same shape as the default (so RoomPlan, the marks and the video see the same view) and
    /// at least 720 pixels on its short side. Failing that, the smallest such picture at no more frames
    /// a second than the default. Nil keeps the default.
    public static func scanPick(_ formats: [CameraFormat], defaultFormat: CameraFormat?) -> Int? {
        guard let base = defaultFormat ?? formats.first else { return nil }
        let fits = formats.indices.filter { i in
            let f = formats[i]
            return abs(f.aspect - base.aspect) < 0.02 && min(f.width, f.height) >= ThermalPolicy.videoShortSide
        }
        func smallest(_ list: [Int]) -> Int? {
            list.min { a, b in
                let fa = formats[a], fb = formats[b]
                return fa.pixels != fb.pixels ? fa.pixels < fb.pixels : fa.fps < fb.fps
            }
        }
        let thirty = fits.filter { (25...30).contains(formats[$0].fps) }
        if let pick = smallest(thirty) { return pick }
        let slower = fits.filter { formats[$0].fps <= base.fps && formats[$0].pixels <= base.pixels }
        return smallest(slower)
    }
}

/// One line of the heat log kept in the scan file: every 10 s while scanning, and at every change.
public struct HeatLogEntry: Codable, Equatable, Sendable {
    /// Seconds since the scan started.
    public var t: Int
    /// nominal, fair, serious or critical.
    public var state: String
    /// What was running: video mode and fps, wireframe and mesh intervals, the camera format.
    public var running: String
    /// What was done, if anything ("paused and saved").
    public var action: String?

    public init(t: Int, state: String, running: String, action: String? = nil) {
        self.t = t
        self.state = state
        self.running = running
        self.action = action
    }

    public var json: [String: Any] {
        var out: [String: Any] = ["t": t, "state": state, "running": running]
        if let action { out["action"] = action }
        return out
    }

    /// The log is kept to its last `limit` lines so a very long scan can't grow it without end.
    public static func append(_ entry: HeatLogEntry, to log: inout [HeatLogEntry], limit: Int = 1500) {
        log.append(entry)
        if log.count > limit { log.removeFirst(log.count - limit) }
    }
}

/// Where the phone stood and which way it faced, seen from above, in one set of scan axes.
public struct ScanPose: Codable, Equatable, Sendable {
    public var x: Double
    /// The scan's z, which is y on the small map.
    public var z: Double
    /// Height of the phone.
    public var y: Double
    /// The way the camera faced, as an angle on the map (radians, from +x towards +z).
    public var facing: Double

    public init(x: Double, z: Double, y: Double, facing: Double) {
        self.x = x
        self.z = z
        self.y = y
        self.facing = facing
    }
}

/// Carrying what was scanned before a pause into the axes the camera uses after it, when the camera
/// could not find its old place and starts afresh. The user is asked to point at where they stopped,
/// so the phone's pose at the pause and its pose when the new axes begin are taken to be the same spot:
/// the old walls are turned and moved so that holds. Only for the small map: the plan itself fits the
/// parts together from their shared walls after Finish.
public enum ResumeCarry {
    /// A point (x, z on the map) and a height, moved from the old axes into the new.
    public static func carry(_ p: (x: Double, z: Double), height: Double, from old: ScanPose, to new: ScanPose)
        -> (x: Double, z: Double, height: Double) {
        let turn = new.facing - old.facing
        let c = cos(turn), s = sin(turn)
        let dx = p.x - old.x, dz = p.z - old.z
        return (new.x + dx * c - dz * s, new.z + dx * s + dz * c, height - old.y + new.y)
    }
}

/// Which rooms of a scan that is carried on after the app closed belong to the camera's current axes,
/// and where the next part starts. Pure, so a resume is tested without a phone.
public enum ScanResume {
    public struct State: Equatable, Sendable {
        /// The part each room belongs to.
        public var roomParts: [Int]
        /// The floor each part was scanned on, and its axes.
        public var partLevels: [Int]
        public var partAxes: [Int]
        /// The part and axes scanning carries on in.
        public var part: Int
        public var axes: Int
        /// Rooms whose walls belong on the small map once the camera has found its old place.
        public var onMap: [Int]
    }

    /// Rebuilds the bookkeeping from a saved checkpoint. Every saved room is kept; missing or short
    /// lists (an older checkpoint) are filled in as part 0, level 0, axes 0.
    public static func restore(rooms: Int, parts: [Int], levels: [Int], axes: [Int]?) -> State {
        let roomParts = (0..<max(0, rooms)).map { $0 < parts.count ? max(0, parts[$0]) : 0 }
        let lastPart = max(roomParts.max() ?? 0, levels.count - 1, 0)
        var partLevels = levels
        while partLevels.count <= lastPart { partLevels.append(partLevels.last ?? 0) }
        // An older checkpoint did not say which axes each part used: each part is taken to have its own.
        var partAxes = axes ?? Array(0...lastPart)
        while partAxes.count <= lastPart { partAxes.append(partAxes.last ?? 0) }
        let current = partAxes[lastPart]
        let onMap = roomParts.indices.filter { i in
            let p = roomParts[i]
            return p < partAxes.count && partAxes[p] == current
        }
        return State(roomParts: roomParts, partLevels: partLevels, partAxes: partAxes,
                     part: lastPart, axes: current, onMap: onMap)
    }
}
