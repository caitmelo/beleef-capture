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
                    positions: [Int: Point2] = [:], homeID: UUID? = nil, track: WalkTrack? = nil) async -> (ConditionReport, String?) {
        var report = report
        report.roomSpans = ConditionReport.spans(from: frames.map { (time: $0.time, room: $0.room) })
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
            let (findings, problem) = await analyzer.analysePartial(frames: frames, report: report)
            var cache: [Int: ReportPhoto] = [:]
            report.apply(findings) { index in
                if let p = cache[index] { return p }
                let p = photo(index)
                cache[index] = p
                if p != nil { used.insert(index) }
                return p
            }
            report.addPins(for: findings, track: track, time: frameTime)
            report.analysis = findings.isEmpty ? "none" : "claude"
            note = problem
        } else if ServerAnalyzer.endpoint(server) != nil {
            do {
                let findings = try await ServerAnalyzer(server: server, inspectionID: id).analyse(frames: frames, report: report)
                var cache: [Int: ReportPhoto] = [:]
                report.apply(findings) { index in
                    if let p = cache[index] { return p }
                    let p = photo(index)
                    cache[index] = p
                    if p != nil { used.insert(index) }
                    return p
                }
                report.addPins(for: findings, track: track, time: frameTime)
                report.analysis = "server"
            } catch {
                note = (error as? LocalizedError)?.errorDescription ?? "The video couldn't be analysed."
                report.analysis = "none"
            }
        } else {
            _ = try? await OnDeviceAnalyzer().analyse(frames: frames, report: report)
            report.analysis = "none"
        }

        // Anything the agent marked that didn't end up on a row waits in its room.
        for frame in frames where frame.marked && !used.contains(frame.index) {
            guard let r = report.roomIndex(named: frame.room) ?? report.rooms.indices.first, let p = photo(frame.index) else { continue }
            report.rooms[r].loosePhotos.append(p)
        }
        // Every marked moment is a bubble on the video, waiting to be told what it is.
        for frame in frames where frame.marked {
            let room = report.roomIndex(named: frame.room).map { report.rooms[$0].name } ?? frame.room
            guard !report.pinList.contains(where: { abs($0.time - frame.time) < 0.5 }) else { continue }
            report.addPin(room: room, itemKey: nil, time: frame.time, screen: Point2(0.5, 0.5), track: track)
        }
        return (report, note)
    }
}
