import Foundation
import UIKit

/// A still kept from the walk-through.
struct KeyFrame: Codable, Sendable {
    var index: Int
    /// Seconds into the video.
    var time: Double
    var room: String
    /// The agent tapped "Mark this" here.
    var marked: Bool
}

/// Turns the walk-through into entries on the condition report.
protocol InspectionAnalyzer: Sendable {
    /// Shown on the report so the agent knows how much was filled in for them.
    var name: String { get }
    func analyse(frames: [KeyFrame], report: ConditionReport) async throws -> [InspectionFinding]
}

/// What the phone can do on its own: sort the video into rooms and keep the stills.
/// It does not judge condition. A phone cannot tell a stain from a shadow reliably,
/// so every row is left "not checked" for the agent.
struct OnDeviceAnalyzer: InspectionAnalyzer {
    let name = "none"
    func analyse(frames: [KeyFrame], report: ConditionReport) async throws -> [InspectionFinding] { [] }
}

enum AnalysisError: LocalizedError {
    case badAddress
    case server(Int, String)
    case badReply

    var errorDescription: String? {
        switch self {
        case .badAddress: return "The analysis server address isn't a web address."
        case .server(let code, let message): return message.isEmpty ? "The analysis server answered \(code)." : message
        case .badReply: return "The analysis server's answer couldn't be read."
        }
    }
}

/// Sends key frames to the analysis server (see README, "Inspection analysis"), which asks a vision model.
/// The key for that model lives on the server, never in this app.
struct ServerAnalyzer: InspectionAnalyzer {
    let name = "server"
    var server: String
    var inspectionID: UUID
    /// At most this many frames are sent.
    var maxFrames = 150

    static func endpoint(_ server: String) -> URL? {
        let trimmed = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let base = URL(string: trimmed), let scheme = base.scheme?.lowercased(), scheme == "https" || scheme == "http",
              base.host != nil else { return nil }
        return base.appendingPathComponent("api/inspections/analyse")
    }

    struct RequestBody: Encodable {
        struct Frame: Encodable {
            var index: Int
            var time: Double
            var marked: Bool
            var jpegBase64: String
        }
        struct Room: Encodable {
            var name: String
            var items: [String]
            var frames: [Frame]
        }
        var kind: String
        var address: String
        var rooms: [Room]
    }

    struct Reply: Decodable {
        var findings: [InspectionFinding]
    }

    func analyse(frames: [KeyFrame], report: ConditionReport) async throws -> [InspectionFinding] {
        guard let url = Self.endpoint(server) else { throw AnalysisError.badAddress }
        // Keep every marked frame, and thin the rest evenly.
        var chosen = frames
        if chosen.count > maxFrames {
            let marked = chosen.filter(\.marked)
            let rest = chosen.filter { !$0.marked }
            let room = max(0, maxFrames - marked.count)
            let step = max(1, Int((Double(rest.count) / Double(max(room, 1))).rounded(.up)))
            let thinned = rest.enumerated().filter { $0.offset % step == 0 }.map(\.element)
            chosen = (marked + thinned).sorted { $0.index < $1.index }
            if chosen.count > maxFrames { chosen = Array(chosen.prefix(maxFrames)) }
        }
        var rooms: [RequestBody.Room] = []
        for room in report.rooms {
            let mine = chosen.filter { $0.room == room.name }
            guard !mine.isEmpty else { continue }
            var encoded: [RequestBody.Frame] = []
            for f in mine {
                guard let data = Self.smallJPEG(InspectionStore.frameURL(inspectionID, f.index)) else { continue }
                encoded.append(RequestBody.Frame(index: f.index, time: f.time, marked: f.marked, jpegBase64: data.base64EncodedString()))
            }
            rooms.append(RequestBody.Room(name: room.name, items: room.items.map(\.name), frames: encoded))
        }
        guard !rooms.isEmpty else { return [] }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(RequestBody(kind: report.kind.rawValue, address: report.address, rooms: rooms))
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String ?? ""
            throw AnalysisError.server(code, message)
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw AnalysisError.badReply }
        return reply.findings
    }

    struct LiveBody: Encodable {
        var live = true
        var room: String
        var jpegBase64: String
    }

    struct LiveReply: Decodable {
        var damage: Bool
        var box: [Double]?
        /// The thing that looks damaged, in a word or two.
        var what: String?
    }

    /// One frame while filming: is there something worth a closer look?
    static func liveCheck(server: String, room: String, jpeg: Data) async -> LiveReply? {
        guard let url = endpoint(server) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(LiveBody(room: room, jpegBase64: jpeg.base64EncodedString()))
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(LiveReply.self, from: data)
    }

    /// The frame, scaled down, as a light JPEG.
    static func smallJPEG(_ url: URL, maxSide: CGFloat = 768, quality: CGFloat = 0.55) -> Data? {
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        return smallJPEG(image, maxSide: maxSide, quality: quality)
    }

    static func smallJPEG(_ image: UIImage, maxSide: CGFloat = 768, quality: CGFloat = 0.55) -> Data? {
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return nil }
        let scale = min(1, maxSide / longest)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        return small.jpegData(compressionQuality: quality)
    }
}

enum InspectionAnalysis {
    /// Fills the report from the walk-through. Marked moments always become photos in their room.
    /// Returns the updated report and a note for the agent if the server could not be used.
    /// `positions` gives where the camera stood on the plan for a key frame, when the video came from a scan of `homeID`.
    /// `track` is the camera's path through that scan, so bubbles on the video can be placed in the home.
    static func run(report: ConditionReport, frames: [KeyFrame], server: String,
                    positions: [Int: Point2] = [:], homeID: UUID? = nil, track: WalkTrack? = nil,
                    keepFilled: Bool = false, onlyRooms: [String]? = nil) async -> (ConditionReport, String?) {
        let asGiven = report
        var report = report
        if report.roomSpans == nil || !keepFilled {
            report.roomSpans = ConditionReport.spans(from: frames.map { (time: $0.time, room: $0.room) })
        }
        // What is needed to read the video later is kept beside it, in case this attempt can't get through.
        PendingAnalysis.save(PendingAnalysis(frames: frames, positions: positions, homeID: homeID), for: report.id)
        let wantsAI = InspectionAI.key != nil || ServerAnalyzer.endpoint(server) != nil
        if wantsAI, !Connectivity.isOnline {
            report.analysis = keepFilled ? report.analysis : "none"
            report.analysisPending = PendingAnalysis.offlineReason
            if !keepFilled { addMarked(to: &report, frames: frames, used: [], positions: positions, homeID: homeID, track: track) }
            return (report, nil)
        }
        func frameTime(_ index: Int) -> Double? { frames.first { $0.index == index }?.time }
        let id = report.id
        let phase = report.phase
        var note: String?

        func photo(_ index: Int) -> ReportPhoto? {
            guard let frame = frames.first(where: { $0.index == index }),
                  let image = UIImage(contentsOfFile: InspectionStore.frameURL(id, index).path) else { return nil }
            var p = InspectionStore.addPhoto(image, to: id, time: frame.time, phase: phase)
            if let spot = positions[index] {
                p?.planX = spot.x
                p?.planY = spot.y
                p?.homeID = homeID
            }
            return p
        }

        var used = Set<Int>()
        // The user's own key first, then an analysis server, then nothing.
        if let key = InspectionAI.key {
            let analyzer = ClaudeAnalyzer(key: key, model: InspectionAI.model, inspectionID: id)
            let result = await analyzer.analyseRooms(frames: frames, report: report, only: onlyRooms)
            let findings = result.findings, problem = result.note
            // Rooms that didn't fit the limit are named on the report, with a way to read them.
            if !result.read.isEmpty || !result.unread.isEmpty { report.noteAnalysed(read: result.read, unread: result.unread) }
            var cache: [Int: ReportPhoto] = [:]
            report.apply(findings, keepFilled: keepFilled) { index in
                if let p = cache[index] { return p }
                let p = photo(index)
                cache[index] = p
                if p != nil { used.insert(index) }
                return p
            }
            report.addPins(for: findings, track: track, time: frameTime)
            if !findings.isEmpty { report.analysis = "claude" } else if !keepFilled { report.analysis = "none" }
            note = problem
            report.analysisPending = problem
        } else if ServerAnalyzer.endpoint(server) != nil {
            do {
                let findings = try await ServerAnalyzer(server: server, inspectionID: id).analyse(frames: frames, report: report)
                var cache: [Int: ReportPhoto] = [:]
                report.apply(findings, keepFilled: keepFilled) { index in
                    if let p = cache[index] { return p }
                    let p = photo(index)
                    cache[index] = p
                    if p != nil { used.insert(index) }
                    return p
                }
                report.addPins(for: findings, track: track, time: frameTime)
                report.analysis = "server"
                report.analysisPending = nil
            } catch {
                Connectivity.note(error)
                note = (error as? LocalizedError)?.errorDescription ?? "The video couldn't be analysed."
                if !keepFilled { report.analysis = "none" }
                report.analysisPending = note
            }
        } else {
            _ = try? await OnDeviceAnalyzer().analyse(frames: frames, report: report)
            if !keepFilled { report.analysis = "none" }
        }

        // Rows the video filled in are marked as such until someone confirms them. The video can show
        // damage but not that something works, and a "No" with nothing to back it is only a question.
        report.markAIFilled(since: asGiven)
        report.dropUnbackedAINos()
        report.temperAIWorking()

        // Marked moments were placed the first time; a later reading only fills in rows.
        if !keepFilled { addMarked(to: &report, frames: frames, used: used, positions: positions, homeID: homeID, track: track) }
        if report.analysisPending == nil, report.unreadRooms.isEmpty { PendingAnalysis.clear(report.id) }
        return (report, note)
    }

    /// Anything the agent marked that didn't end up on a row waits in its room, and is a bubble on the video.
    private static func addMarked(to report: inout ConditionReport, frames: [KeyFrame], used: Set<Int>,
                                  positions: [Int: Point2], homeID: UUID?, track: WalkTrack?) {
        let id = report.id
        let phase = report.phase
        for frame in frames where frame.marked && !used.contains(frame.index) {
            guard let r = report.roomIndex(named: frame.room) ?? report.rooms.indices.first,
                  let image = UIImage(contentsOfFile: InspectionStore.frameURL(id, frame.index).path),
                  var p = InspectionStore.addPhoto(image, to: id, time: frame.time, phase: phase) else { continue }
            if let spot = positions[frame.index] {
                p.planX = spot.x
                p.planY = spot.y
                p.homeID = homeID
            }
            report.rooms[r].loosePhotos.append(p)
        }
        for frame in frames where frame.marked {
            let room = report.roomIndex(named: frame.room).map { report.rooms[$0].name } ?? frame.room
            guard !report.pinList.contains(where: { abs($0.time - frame.time) < 0.5 }) else { continue }
            report.addPin(room: room, itemKey: nil, time: frame.time, screen: Point2(0.5, 0.5), track: track)
        }
    }
}

/// The stills list for a report whose video hasn't been read yet. The stills themselves stay in the
/// report's frames folder; this says which room and moment each one is.
struct PendingAnalysis: Codable {
    var frames: [KeyFrame]
    var positionKeys: [Int] = []
    var positionValues: [Point2] = []
    var homeID: UUID?

    static let offlineReason = "Waiting for internet. The video will be read when this phone is back online."

    init(frames: [KeyFrame], positions: [Int: Point2], homeID: UUID?) {
        self.frames = frames
        let keys = positions.keys.sorted()
        positionKeys = keys
        positionValues = keys.compactMap { positions[$0] }
        self.homeID = homeID
    }

    var positions: [Int: Point2] {
        var out: [Int: Point2] = [:]
        for (i, k) in positionKeys.enumerated() where i < positionValues.count { out[k] = positionValues[i] }
        return out
    }

    static func url(_ id: UUID) -> URL { InspectionStore.folder(id).appendingPathComponent("frames.json") }

    static func save(_ pending: PendingAnalysis, for id: UUID) {
        guard !pending.frames.isEmpty, let data = try? JSONEncoder().encode(pending) else { return }
        try? data.write(to: url(id), options: .atomic)
    }

    static func load(_ id: UUID) -> PendingAnalysis? {
        guard let data = try? Data(contentsOf: url(id)) else { return nil }
        return try? JSONDecoder().decode(PendingAnalysis.self, from: data)
    }

    static func clear(_ id: UUID) { try? FileManager.default.removeItem(at: url(id)) }
}
