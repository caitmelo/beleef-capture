import AVFoundation
import Foundation
import ImageIO
import UIKit
import Vision

/// A still kept from the walk-through.
struct KeyFrame: Codable, Sendable {
    var index: Int
    /// Seconds into the video.
    var time: Double
    var room: String
    /// The agent tapped "Mark this" here.
    var marked: Bool
    /// Degrees the picture was turned from level as it was taken (see `FrameLevel`). Nil when unknown.
    var roll: Double? = nil
    /// The room was picked by the agent (a room chip, guided filming, or the scan's plan), not guessed.
    /// Nil on stills saved before this existed.
    var chosen: Bool? = nil
    /// The room is the one the phone stood in (from the scan's camera position inside that room's
    /// outline), so it goes first and the AI's label only cross-checks it. Nil on camera-only filming.
    var placed: Bool? = nil
    /// The area the picture itself looked like (the on-device guess), kept to measure how often the
    /// guess agrees with the area picked. Nil when no guess was made.
    var guess: String? = nil
    /// Where the camera pointed: "floor", "walls" or "ceiling", from the phone's tilt.
    var aim: String? = nil
    /// The level the phone was on (index in level order), from a scan's camera height. Nil when unknown.
    var level: Int? = nil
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
    var maxFrames = FrameSampling.budget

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
        // Never longer than the run's time limit, and never 300 s of waiting even without one.
        let limit = min(180, AnalysisDeadline.current?.timeIntervalSinceNow ?? 180)
        request.timeoutInterval = max(10, limit)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(RequestBody(kind: report.kind.rawValue, address: report.address, rooms: rooms))
        let sent = request
        let (data, response) = try await ClaudeAPI.withHardLimit(max(10, limit)) { try await URLSession.shared.data(for: sent) }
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
        /// The main thing in view, named, when the check was sure of it.
        var sighting: LiveSighting?
        /// A meter's reading, when every digit was clear.
        var reading: String?

        enum CodingKeys: String, CodingKey { case damage, box, what }

        init(damage: Bool, box: [Double]?, what: String?) {
            self.damage = damage
            self.box = box
            self.what = what
        }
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
    static func run(report: ConditionReport, frames given: [KeyFrame], server: String,
                    positions: [Int: Point2] = [:], homeID: UUID? = nil, track: WalkTrack? = nil,
                    keepFilled: Bool = false, addFindings: Bool = false, onlyRooms: [String]? = nil,
                    timeLimit: TimeInterval? = nil,
                    progress: ((String) -> Void)? = nil) async -> (ConditionReport, String?) {
        if let timeLimit, AnalysisDeadline.current == nil {
            // One time limit for the whole run: every AI call inside sees what is left of it.
            return await AnalysisDeadline.run(seconds: timeLimit) {
                await run(report: report, frames: given, server: server, positions: positions, homeID: homeID, track: track,
                          keepFilled: keepFilled, addFindings: addFindings, onlyRooms: onlyRooms, timeLimit: nil, progress: progress)
            }
        }
        let asGiven = report
        var report = report
        // What is needed to read the video later is kept beside it, in case this attempt can't get through.
        PendingAnalysis.save(PendingAnalysis(frames: given, positions: positions, homeID: homeID), for: report.id)
        let wantsAI = InspectionAI.key != nil || ServerAnalyzer.endpoint(server) != nil
        let online = Connectivity.isOnline

        // Which room each still is in: what the agent picked stands; stills filmed on Auto are read by the
        // AI when it is there. Every still then belongs to a room on the report, adding a study, toilet or
        // garage the report didn't have, so nothing filmed is left out.
        // Every still is read, not only those on Auto: what it shows decides whether it can be a photo,
        // and in which room (a glance into the laundry from the hall is the laundry, or nothing).
        let id = report.id
        // How good each still is (measured on the phone) doesn't depend on its room: it is measured while
        // the AI sorts the stills, not after.
        let measuring = Task.detached(priority: .userInitiated) { FrameMeasure.qualities(given, report: id) }
        var read: [Int: PhotoLabel] = [:]
        // A scan's stills are always sorted by what they show, reading the rest included: the plan's
        // rooms are only a hint.
        let fromScan = homeID != nil && !positions.isEmpty
        if wantsAI, online { progress?("Sorting the video into rooms…") }
        if let key = InspectionAI.key, online, onlyRooms == nil || fromScan || given.contains(where: { $0.chosen != true }) {
            let analyzer = ClaudeAnalyzer(key: key, model: InspectionAI.model, inspectionID: report.id)
            let tell = progress
            let sortingNames = RoomMatcher.sortingNames(report.rooms.map(\.name))
            read = await analyzer.labelRooms(frames: given, roomNames: sortingNames) { n, m in
                tell?("Sorting the video into rooms: \(n) of \(m) parts…")
            }
            // Stretches of the video the sorter gave no reading for are sorted again, so no part of the
            // footage is left out (1178 Forest Rd: 6:50 to 10:00 of a scan's video never used).
            let ordered = given.sorted { $0.time < $1.time }
            let gaps: [Range<Int>] = read.isEmpty ? [] : RoomGaps.unread(ordered.map { read[$0.index] != nil })
            if !gaps.isEmpty, !AnalysisDeadline.passed {
                let missing = gaps.flatMap { range in range.map { ordered[$0] } }
                let again = await analyzer.labelRooms(frames: missing, roomNames: sortingNames)
                read.merge(again) { old, _ in old }
            }
        }
        let seen = read
        let autoFrames = Set(given.filter { $0.chosen != true }.map(\.index))
        // Every still's reading goes in: stills on Auto are placed by it, and what a picked still shows
        // (a bath under "Lounge room") can overrule the pick when several in a row agree.
        // On commercial premises the floor goes with the room, so an open plan office upstairs and one
        // downstairs are two areas.
        let commercial = report.isCommercial
        let labels = seen.mapValues { commercial ? $0.roomWithFloor : $0.room }
        // A scan's video is sorted by what it shows, with the plan only as a hint: where the plan is wrong
        // (the phone lost its place, rooms merged, the pool not on it) the picture wins.
        let frames: [KeyFrame]
        if fromScan {
            frames = placeScanStills(given, seen: seen, positions: positions, homeID: homeID, report: &report)
        } else {
            frames = placeInRooms(given, labels: labels, things: seen.mapValues(\.things), report: &report,
                                  byFloor: commercial && positions.isEmpty && homeID == nil)
        }
        if report.roomSpans == nil || !keepFilled || seen.keys.contains(where: { autoFrames.contains($0) }) {
            let fresh = ConditionReport.spans(from: frames.map { (time: $0.time, room: $0.room) })
            // Reading another clip (or what was left): the rooms known from before those stills stay.
            report.roomSpans = keepFilled ? ClipTimeline.spans(keeping: report.roomSpans, fresh: fresh) : fresh
        }
        // Areas of the form the video never went into are shown once ("Not in this property / not
        // filmed") and printed as one line, not as a table of blank rows. Only once the AI has sorted
        // most of the stills: an area is never called unfilmed because its part of the video went unread.
        if seen.count * 2 >= given.count, onlyRooms == nil, !report.usesRoutineFormat, !report.isShortPeriodic {
            // A scan's plan can give the form copies nothing was filmed in (Lounge Room 2 to 5 from one
            // living area cut in five): they go, rather than print blank.
            if fromScan { report.dropEmptyCopies(filmed: Set(frames.map(\.room))) }
            report.markNotFilmed(filmed: Set(frames.map(\.room)))
        }
        // What of each area the stills show (ceiling, floor, walls), beside what was seen while filming.
        for f in frames {
            report.markCoverage(area: f.room, parts: CoveragePart.parts(fromView: seen[f.index]?.view))
        }

        // How good each still is: grey, dark and smeared ones are never sent or used as photos, and nor
        // are ones the AI called mostly ceiling, a plain wall, blurry or tilted, or of another room.
        // Someone the sorter saw in a still (a swimmer, a back turned to the camera) counts as much as a face.
        let measured = await measuring.value
        let qualities = FrameQuality.withPeople(measured, things: seen.mapValues(\.things))
        var planner = PhotoPlanner(frames: frames.map {
            PhotoCandidate(index: $0.index, time: $0.time, room: $0.room, marked: $0.marked, quality: qualities[$0.index],
                           label: seen[$0.index]?.room, view: seen[$0.index]?.view, placed: $0.placed == true,
                           aim: $0.aim, roll: $0.roll)
        })
        // Fire and services has no stills of its own: its rows take stills from any room.
        let filmedRooms = Set(frames.map(\.room))
        planner.buildingWide = Set(report.rooms.map(\.name).filter { FrameSampling.isBuildingWide($0) && !filmedRooms.contains($0) })
        claimExisting(report, frames: frames, planner: &planner)
        let readable = frames.filter { f in f.marked || (qualities[f.index]?.isUsable ?? true) }

        if wantsAI, !online {
            report.analysis = keepFilled ? report.analysis : "none"
            report.analysisPending = PendingAnalysis.offlineReason
            if !keepFilled {
                addMarked(to: &report, frames: frames, planner: &planner, positions: positions, homeID: homeID, track: track)
                addPhotos(to: &report, findings: [], frames: frames, planner: &planner, positions: positions, homeID: homeID, seen: seen)
            }
            return (report, nil)
        }
        func frameTime(_ index: Int) -> Double? { frames.first { $0.index == index }?.time }
        let phase = report.phase
        var note: String?

        func photo(_ index: Int) -> ReportPhoto? {
            guard let frame = frames.first(where: { $0.index == index }),
                  let image = StillLevel.still(id, frame) else { return nil }
            var p = InspectionStore.addPhoto(image, to: id, time: frame.time, phase: phase)
            if let spot = positions[index] {
                p?.planX = spot.x
                p?.planY = spot.y
                p?.homeID = homeID
            }
            p?.seenRoom = seen[index]?.room
            p?.seenView = seen[index]?.view
            if frame.placed == true { p?.placedRoom = frame.room }
            return p
        }

        var findings: [InspectionFinding] = []
        var impressions: [String: RoomImpression] = [:]
        var safety: [SafetySighting] = []
        var appliances: [ApplianceSighting] = []
        // Stills whose every item the AI boxed (nil when no reading said): close-ups may come from those beside them.
        var wholeRead: Set<Int>?
        let sharp = qualities.mapValues(\.sharpness)
        let plates = EarlyPlates()
        // The user's own key first, then an analysis server, then nothing.
        if let key = InspectionAI.key {
            let analyzer = ClaudeAnalyzer(key: key, model: InspectionAI.model, inspectionID: id)
            // Each area's appliance plates are read as soon as the area's reply names them, beside the other areas.
            let result = await analyzer.analyseRooms(frames: readable, report: report, only: onlyRooms, sharpness: sharp, progress: progress) { found in
                for s in found {
                    guard let best = ApplianceFrames.sharpest(s.plateFrames, boxed: Set(s.plateBoxes.keys), sharpness: sharp) else { continue }
                    let box = s.plateBoxes[best]
                    let kind = s.kind.title.lowercased()
                    Task { await plates.start(frame: best) { await InspectionAnalysis.readPlate(id, frame: best, box: box, kind: kind, key: key) } }
                }
            }
            wholeRead = result.wholeRead
            findings = result.findings
            impressions = result.impressions
            safety = result.safety
            appliances = result.appliances
            // Rooms that didn't fit the limit are named on the report, with a way to read them.
            if !result.read.isEmpty || !result.unread.isEmpty { report.noteAnalysed(read: result.read, unread: result.unread) }
            // Rooms the AI didn't get to (time ran out, or their requests failed) are listed as not read, so the
            // report offers to read them and the background pass tries them again.
            let wanted = report.rooms.map(\.name).filter { onlyRooms == nil || onlyRooms!.contains($0) }
            let withStills = Set(readable.map(\.room))
            let missed = wanted.filter { withStills.contains($0) && !result.read.contains($0) && !report.unreadRooms.contains($0) }
            if !missed.isEmpty, result.note != nil {
                report.noteAnalysed(read: report.rooms.map(\.name).filter { !missed.contains($0) && !report.unreadRooms.contains($0) && !result.unread.contains($0) },
                                    unread: report.unreadRooms + result.unread.filter { !report.unreadRooms.contains($0) } + missed)
            }
            if !findings.isEmpty { report.analysis = "claude" } else if !keepFilled { report.analysis = "none" }
            note = result.note
            report.analysisPending = result.note
        } else if ServerAnalyzer.endpoint(server) != nil {
            do {
                findings = try await ServerAnalyzer(server: server, inspectionID: id).analyse(frames: readable, report: report)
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

        if !findings.isEmpty { progress?("Choosing a photo for every row…") }
        if !findings.isEmpty {
            findings = choosePhotos(for: findings, report: &report, planner: &planner)
            var cache: [Int: ReportPhoto] = [:]
            report.apply(findings, keepFilled: keepFilled, addFindings: addFindings) { index in
                if let p = cache[index] { return p }
                let p = photo(index)
                cache[index] = p
                return p
            }
            // A bubble only where the AI boxed the item in that still; a wall, floor or ceiling only on a
            // still aimed at it.
            report.addPins(for: findings, track: track, time: frameTime,
                           aim: { index in frames.first { $0.index == index }?.aim }, view: { index in seen[index]?.view })
            // The kinds of defect named, and rows the AI wasn't sure about ("check").
            report.recordAIExtras(findings)
        }
        // Smoke alarms and meters seen in the video go on the Checks card, with a still of each.
        if !safety.isEmpty { report.applySafety(safety, time: frameTime) { index in photo(index)?.fileName } }
        // Appliances go on the register, each with a photo and a close-up of its data plate.
        if !appliances.isEmpty {
            progress?("Reading the appliance plates…")
            // Each appliance under the area of the still it was seen in (the oven in the Kitchenette).
            var stillAreas: [Int: String] = [:]
            for f in frames { stillAreas[f.index] = f.room }
            let placed = report
            appliances = appliances.map { s in
                var t = s
                t.room = placed.applianceArea(s, stillAreas: stillAreas)
                return t
            }
            // A stove seen from the dining room is the kitchen's; one ducted system, once.
            appliances = ApplianceSighting.rehome(appliances, areas: placed.rooms.map(\.name))
            await addAppliances(appliances, to: &report, sharpness: sharp, early: plates, frameTime: frameTime, photo: photo)
        }
        // Every row of every room that was read gets an answer: what the video showed, N/A for things
        // the home doesn't have, the room's overall impression, or "Not seen in video".
        for (room, impression) in impressions { report.completeRows(room: room, impression: impression) }

        // Rows the video filled in are marked as such until someone confirms them. The video can show
        // damage but not that something works, and a "No" with nothing to back it is only a question.
        report.markAIFilled(since: asGiven)
        report.dropUnbackedAINos()
        report.temperAIWorking()

        // Marked moments were placed the first time; a later reading only fills in rows.
        if !keepFilled { addMarked(to: &report, frames: frames, planner: &planner, positions: positions, homeID: homeID, track: track) }
        // Several different photos of every room filmed, spread through the time spent in it.
        let neighbours = wholeRead.map { read in
            (read: read, stills: neighbourStills(frames, qualities: qualities, positions: positions, track: track))
        }
        addPhotos(to: &report, findings: findings, frames: frames, planner: &planner, positions: positions, homeID: homeID, seen: seen,
                  neighbours: neighbours)
        if !report.usesRoutineFormat, !report.isShortPeriodic {
            // Nothing is claimed without a still: a Y or N stands only on a row with a photo, a reading that
            // pointed at a still of it, or words about it. Not tried is NT, never N. A row seen and ticked
            // with a photo has a few words.
            var seenRows = Set<String>()
            for f in findings where f.uncertain != true && (f.frameIndex != nil || !(f.frames ?? []).isEmpty) {
                guard let r = report.roomIndex(named: f.room), let i = report.itemIndex(named: f.item, inRoom: r) else { continue }
                seenRows.insert(ConditionReport.rowKey(room: report.rooms[r].name, item: report.rooms[r].items[i].name))
            }
            report.withdrawUnbackedTicks(seen: seenRows)
            report.untestedIsNotBroken()
            report.fillPlainComments()
        }
        if report.usesRoutineFormat {
            addCover(to: &report, planner: planner, frames: frames, seen: seen)
            // A note for every area with photos or findings, written as one or two natural sentences.
            if let key = InspectionAI.key, !AnalysisDeadline.passed {
                let notes = await ClaudeAnalyzer.areaNotes(report.routineAreas(), reportID: id, key: key)
                report.applyRoutineAI(labels: [:], notes: notes)
            }
        }
        if report.analysisPending == nil, report.unreadRooms.isEmpty { PendingAnalysis.clear(report.id) }
        return (report, note)
    }

    /// The register from what the video showed. Each plate is cut from the sharpest still that shows
    /// it, at full size, and read again on its own so small print is legible; what still can't be
    /// read is left blank and marked "Not readable".
    private static func addAppliances(_ seen: [ApplianceSighting], to report: inout ConditionReport, sharpness: [Int: Double],
                                      early: EarlyPlates? = nil,
                                      frameTime: (Int) -> Double?, photo: (Int) -> ReportPhoto?) async {
        let id = report.id
        let phase = report.phase
        var list = ApplianceSighting.merge(seen)
        var plates: [Int: (frame: Int, box: [Double]?)] = [:]
        for (k, s) in list.enumerated() {
            guard let best = ApplianceFrames.sharpest(s.plateFrames, boxed: Set(s.plateBoxes.keys), sharpness: sharpness) else { continue }
            plates[k] = (best, s.plateBoxes[best])
        }
        // Plates already read while the areas were being read (the same still) are not read again.
        var waiting = Set(plates.keys)
        if let early = early {
            for k in plates.keys.sorted() {
                guard let plate = plates[k], let reading = await early.result(frame: plate.frame) else { continue }
                waiting.remove(k)
                if let read = reading { list[k].adopt(read) }
            }
        }
        if let key = InspectionAI.key, !waiting.isEmpty, !AnalysisDeadline.passed {
            // All the plates are read together rather than one after another, and none once the time limit passed.
            let jobs: [(k: Int, jpeg: Data, kind: String)] = waiting.sorted().compactMap { k in
                guard let plate = plates[k], let crop = plateCrop(id, frame: plate.frame, box: plate.box),
                      let jpeg = ServerAnalyzer.smallJPEG(crop, maxSide: 1400, quality: 0.85) else { return nil }
                return (k, jpeg, list[k].kind.title.lowercased())
            }
            let readings: [(Int, PlateReading?)] = await InspectionParallel.map(jobs, limit: 6) { job in
                if AnalysisDeadline.passed { return (job.k, nil) }
                return (job.k, await ClaudeAnalyzer.readPlate(key: key, appliance: job.kind, jpeg: job.jpeg))
            }
            for (k, reading) in readings { if let reading { list[k].adopt(reading) } }
        }
        report.applyAppliances(list, time: frameTime) { s, wantPhoto, wantPlate in
            var out: (photo: ReportPhoto?, plate: ReportPhoto?) = (nil, nil)
            if wantPhoto, let f = s.frameIndex ?? s.plateFrames.first { out.photo = photo(f) }
            if wantPlate, let k = list.firstIndex(of: s), let plate = plates[k],
               let crop = plateCrop(id, frame: plate.frame, box: plate.box),
               var p = InspectionStore.addPhoto(crop, to: id, time: frameTime(plate.frame), phase: phase, caption: "Data plate") {
                p.labelCheck = "kept"
                out.plate = p
            }
            return out
        }
    }

    /// One plate read on its own: cut from the full-size still and sent at a size its small print can be read.
    static func readPlate(_ id: UUID, frame: Int, box: [Double]?, kind: String, key: String) async -> PlateReading? {
        if AnalysisDeadline.passed { return nil }
        guard let crop = plateCrop(id, frame: frame, box: box),
              let jpeg = ServerAnalyzer.smallJPEG(crop, maxSide: 1400, quality: 0.85) else { return nil }
        return await ClaudeAnalyzer.readPlate(key: key, appliance: kind, jpeg: jpeg)
    }

    /// Each still for close-ups beside the ones read: its room, level, look, and where the camera was.
    static func neighbourStills(_ frames: [KeyFrame], qualities: [Int: FrameQuality], positions: [Int: Point2],
                                track: WalkTrack?) -> [NeighbourShots.Still] {
        let cameras = track?.cameras ?? []
        return frames.map { f in
            var still = NeighbourShots.Still(index: f.index, time: f.time, room: f.room, level: f.level, hash: qualities[f.index]?.hash)
            if !cameras.isEmpty, let cam = PinGeometry.camera(at: f.time, in: cameras) {
                still.position = cam.position
                still.facing = cam.back
            } else if let spot = positions[f.index] {
                still.position = Vec3(spot.x, 0, spot.y)
            }
            return still
        }
    }

    /// The plate and a margin round it, from the full-size still. The whole still when there is no box.
    static func plateCrop(_ id: UUID, frame: Int, box: [Double]?) -> UIImage? {
        guard let loaded = UIImage(contentsOfFile: InspectionStore.frameURL(id, frame).path) else { return nil }
        guard let box else { return loaded }
        var image = loaded
        if loaded.imageOrientation != .up {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            image = UIGraphicsImageRenderer(size: loaded.size, format: format).image { _ in loaded.draw(at: .zero) }
        }
        guard let cg = image.cgImage else { return loaded }
        let b = ApplianceFrames.cropBox(box)
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let rect = CGRect(x: b[0] * w, y: b[1] * h, width: b[2] * w, height: b[3] * h).integral
        guard let cut = cg.cropping(to: rect) else { return loaded }
        return UIImage(cgImage: cut)
    }

    /// The front of the property, when the AI saw it in the video, goes on the cover of a routine
    /// report that has none yet.
    private static func addCover(to report: inout ConditionReport, planner: PhotoPlanner, frames: [KeyFrame], seen: [Int: PhotoLabel]) {
        guard report.routineCoverPhoto() == nil, let index = planner.frontFrame(),
              let frame = frames.first(where: { $0.index == index }),
              let image = StillLevel.still(report.id, frame),
              var p = InspectionStore.addPhoto(image, to: report.id, time: frame.time, phase: report.phase) else { return }
        p.seenRoom = seen[index]?.room
        p.seenView = seen[index]?.view
        var data = report.routineData
        data.cover = p
        report.routine = data
    }

    /// Every still in a room on the report. The AI's reading of Auto stills is smoothed so a glance
    /// through a doorway doesn't start a new room; rooms the report lacks are added.
    static func placeInRooms(_ frames: [KeyFrame], labels: [Int: String], things: [Int: [String]] = [:],
                             report: inout ConditionReport, byFloor: Bool = false) -> [KeyFrame] {
        guard !frames.isEmpty else { return frames }
        let sorted = frames.sorted { $0.time < $1.time }
        // Without the AI, a still on Auto takes the phone's own guess of the area.
        let names = report.frameRooms(filmed: sorted.map(\.room), chosen: sorted.map { $0.chosen == true },
                                      labels: sorted.map { labels[$0.index] ?? ($0.chosen == true ? nil : $0.guess) },
                                      things: sorted.map { things[$0.index] ?? [] }, byFloor: byFloor)
        // A still keeps the room the camera stood in, and never goes to a room on another level.
        let locked = FrameRoomLock.apply(assigned: names, original: sorted.map(\.room), placed: sorted.map { $0.placed == true },
                                         levels: sorted.map(\.level))
        // The area changes only at a doorway: a glance of a still or two between two stretches of the
        // same area is that area, unless it shows a fitting of another room (a toilet, a stove).
        let joined = RoomSegments.joinSandwiched(locked, times: sorted.map(\.time),
                                                 evidence: sorted.map { RoomEvidence.family(of: things[$0.index] ?? []) },
                                                 keep: sorted.map { $0.placed == true })
        var byIndex: [Int: String] = [:]
        for (i, f) in sorted.enumerated() { byIndex[f.index] = joined[i] }
        return frames.map { f in
            var g = f
            g.room = byIndex[f.index] ?? f.room
            return g
        }
    }

    /// Every still of a scan's video in an area by what it shows (see `ConditionReport.sortScanStills`):
    /// the plan room the camera stood in stands only where the picture agrees. A still the picture
    /// moved is no longer "placed", so its photo isn't tied to the plan room.
    static func placeScanStills(_ frames: [KeyFrame], seen: [Int: PhotoLabel], positions: [Int: Point2], homeID: UUID? = nil,
                                report: inout ConditionReport) -> [KeyFrame] {
        guard !frames.isEmpty else { return frames }
        let sorted = frames.sorted { $0.time < $1.time }
        let commercial = report.isCommercial
        let stills: [ScanSorting.Still] = sorted.map { f in
            let label = seen[f.index]
            let floor = label?.floor.flatMap { Int($0) ?? CommercialAreas.floor(of: $0 + " floor") }
            return ScanSorting.Still(time: f.time, planRoom: f.room, inside: f.placed == true, position: positions[f.index],
                                     level: f.level, label: label.map { commercial ? $0.roomWithFloor : $0.room },
                                     floor: floor, things: label?.things ?? [])
        }
        // A unit's balcony stays a balcony; in a house, outdoors on the ground is the alfresco.
        let apartment = homeID.flatMap { ProjectStore.load($0) }?.property == .apartment
        let result = report.sortScanStills(stills, apartment: apartment)
        guard result.areas.count == sorted.count else { return frames }
        var byIndex: [Int: (room: String, kept: Bool)] = [:]
        for (i, f) in sorted.enumerated() { byIndex[f.index] = (result.areas[i], result.trusted[i]) }
        return frames.map { f in
            var g = f
            if let got = byIndex[f.index] {
                g.room = got.room
                g.placed = got.kept && f.placed == true
            }
            return g
        }
    }

    /// Photos already on the report (an earlier reading, or added by hand from the video) are not used again.
    static func claimExisting(_ report: ConditionReport, frames: [KeyFrame], planner: inout PhotoPlanner) {
        let times = report.rooms.flatMap { r in r.loosePhotos + r.items.flatMap(\.photos) }.compactMap(\.time)
        for t in times {
            if let f = frames.min(by: { abs($0.time - t) < abs($1.time - t) }), abs(f.time - t) < 0.3 { planner.claim(f.index) }
        }
    }

    /// Each finding's photo: a good still of its own room, never one already used. Damage first, so it
    /// gets the still the model pointed at. Findings for rooms the report lacked get a room.
    static func choosePhotos(for findings: [InspectionFinding], report: inout ConditionReport, planner: inout PhotoPlanner) -> [InspectionFinding] {
        var out = findings
        for i in out.indices {
            if let r = report.resolveRoom(named: out[i].room) { out[i].room = report.rooms[r].name }
            if !out[i].room.isEmpty, let c = out[i].comment {
                let items = report.matchRoom(named: out[i].room).map { report.rooms[$0].items.map(\.name) } ?? []
                let kept = CommentScrub.scrub(c, room: out[i].room, items: items)
                out[i].comment = kept.isEmpty ? nil : kept
            }
        }
        // Problems first, so they get the still the model pointed at; then every other row it saw.
        let chosen = planner.assignRows(out)
        for i in out.indices {
            let picked = chosen[i]
            // The row's photo carries the item's box in that still, and whether its name was checked.
            let boxes = FrameBoxes.of(out[i])
            out[i].box = picked.flatMap { p in boxes.first { $0.frame == p }?.box }
            out[i].photoCheck = picked.flatMap { planner.labelVerdicts[$0]?.rawValue }
            out[i].frameIndex = picked
        }
        return out
    }

    /// Anything the agent marked that didn't end up on a row waits in its room, and is a bubble on the video.
    private static func addMarked(to report: inout ConditionReport, frames: [KeyFrame], planner: inout PhotoPlanner,
                                  positions: [Int: Point2], homeID: UUID?, track: WalkTrack?) {
        let id = report.id
        let phase = report.phase
        for frame in frames where frame.marked {
            // The marked still, or the nearest good one a moment either side; nothing if it is already on the report.
            guard let index = planner.pick(near: frame.index, room: frame.room, reach: 2),
                  let r = report.roomIndex(named: frame.room) ?? report.rooms.indices.first,
                  let still = frames.first(where: { $0.index == index }),
                  let image = StillLevel.still(id, still),
                  var p = InspectionStore.addPhoto(image, to: id, time: still.time, phase: phase) else { continue }
            if let spot = positions[index] {
                p.planX = spot.x
                p.planY = spot.y
                p.homeID = homeID
            }
            if still.placed == true { p.placedRoom = still.room }
            report.rooms[r].loosePhotos.append(p)
        }
        for frame in frames where frame.marked {
            let room = report.roomIndex(named: frame.room).map { report.rooms[$0].name } ?? frame.room
            guard !report.pinList.contains(where: { abs($0.time - frame.time) < 0.5 }) else { continue }
            report.addPin(room: room, itemKey: nil, time: frame.time, screen: Point2(0.5, 0.5), track: track)
        }
    }

    /// Ingoing and outgoing: photos on every row, as the reference report has them (17 to 40 an
    /// area). A routine report keeps its few photos an area.
    private static func addPhotos(to report: inout ConditionReport, findings: [InspectionFinding], frames: [KeyFrame], planner: inout PhotoPlanner,
                                  positions: [Int: Point2], homeID: UUID?, seen: [Int: PhotoLabel],
                                  neighbours: (read: Set<Int>, stills: [NeighbourShots.Still])? = nil) {
        if report.usesRoutineFormat || report.isShortPeriodic {
            addGallery(to: &report, frames: frames, planner: &planner, positions: positions, homeID: homeID, seen: seen)
        } else {
            addItemPhotos(to: &report, findings: findings, frames: frames, planner: &planner, positions: positions, homeID: homeID, seen: seen,
                          neighbours: neighbours)
        }
    }

    /// For each area filmed: the stills the AI said show each row, a still for every row that has
    /// none, and more of the area's good stills up to its share, each on the row it shows.
    /// `neighbours`: the stills read for the whole form, and every still, so an item boxed on a read
    /// still can also get a close-up from the still beside it where the camera barely moved.
    private static func addItemPhotos(to report: inout ConditionReport, findings: [InspectionFinding], frames: [KeyFrame],
                                      planner: inout PhotoPlanner, positions: [Int: Point2], homeID: UUID?, seen: [Int: PhotoLabel],
                                      neighbours: (read: Set<Int>, stills: [NeighbourShots.Still])? = nil) {
        let id = report.id
        let phase = report.phase
        // Stills a second and a quarter apart are different moments; near-repeats are still caught by their look.
        planner.window = 1.0
        var aims: [Int: String] = [:]
        for f in frames { if let a = f.aim { aims[f.index] = a } }
        let closeUps = CloseUpSource(report: id)
        for r in report.rooms.indices {
            let room = report.rooms[r]
            guard !report.isNotApplicable(room), frames.contains(where: { $0.room == room.name }) else { continue }
            let key = ConditionReport.normalise(room.name)
            var requests: [ItemPhotoRequest] = []
            for item in room.items where !report.isRowNotApplicable(item) {
                let said = findings.first { ConditionReport.normalise($0.room) == key && ConditionReport.normalise($0.item) == ConditionReport.normalise(item.name) }
                requests.append(ItemPhotoRequest(id: item.id, key: item.stableKey, asked: said?.frames ?? said?.frameIndex.map { [$0] } ?? [],
                                                 have: item.photos.filter { $0.phase == phase }.count,
                                                 name: item.name, boxes: said.map { f in
                    let boxes = FrameBoxes.of(f)
                    guard let near = neighbours else { return boxes }
                    return NeighbourShots.extend(boxes, stills: near.stills, read: near.read)
                } ?? []))
            }
            let existing = room.loosePhotos.filter { $0.phase == phase }.count + requests.reduce(0) { $0 + $1.have }
            // Each item's photos, close-ups cropped to its box; rows in the area's order.
            let plan = planner.planItemShots(room: room.name, items: requests, aims: aims, existing: existing)
            for item in requests {
                guard let shots = plan[item.id], let i = report.rooms[r].items.firstIndex(where: { $0.id == item.id }) else { continue }
                for shot in shots {
                    let index = shot.index
                    guard let frame = frames.first(where: { $0.index == index }),
                          let image = closeUps.image(index: index, time: frame.time, crop: shot.crop, roll: frame.roll),
                          var p = InspectionStore.addPhoto(image, to: id, time: frame.time, phase: phase) else { continue }
                    if let spot = positions[index] {
                        p.planX = spot.x
                        p.planY = spot.y
                        p.homeID = homeID
                    }
                    p.seenRoom = seen[index]?.room
                    p.seenView = seen[index]?.view
                    if frame.placed == true { p.placedRoom = frame.room }
                    // Only shots whose row name was checked against the picture are planned.
                    p.labelCheck = shot.verdict.rawValue
                    report.rooms[r].items[i].photos.append(p)
                }
            }
        }
    }

    /// Different, good photos of each room filmed, spread through the time spent in it (every visit):
    /// up to six a room with its rows' photos on a routine report, a few overviews beside the rows'
    /// photos on an ingoing or outgoing one.
    private static func addGallery(to report: inout ConditionReport, frames: [KeyFrame], planner: inout PhotoPlanner,
                                   positions: [Int: Point2], homeID: UUID?, seen: [Int: PhotoLabel] = [:]) {
        let id = report.id
        let phase = report.phase
        for r in report.rooms.indices {
            let room = report.rooms[r]
            guard !report.isNotApplicable(room), frames.contains(where: { $0.room == room.name }) else { continue }
            func count(_ list: [ReportPhoto]) -> Int { Set(list.filter { $0.phase == phase && $0.time != nil }.map(\.fileName)).count }
            let want = PhotoQuota.galleryWant(periodic: report.usesRoutineFormat || report.isShortPeriodic,
                                              rowPhotos: count(room.items.flatMap(\.photos)), loosePhotos: count(room.loosePhotos))
            guard want > 0 else { continue }
            for index in planner.gallery(room: room.name, want: want) {
                guard let frame = frames.first(where: { $0.index == index }),
                      let image = StillLevel.still(id, frame),
                      var p = InspectionStore.addPhoto(image, to: id, time: frame.time, phase: phase) else { continue }
                if let spot = positions[index] {
                    p.planX = spot.x
                    p.planY = spot.y
                    p.homeID = homeID
                }
                p.seenRoom = seen[index]?.room
                p.seenView = seen[index]?.view
                if frame.placed == true { p.placedRoom = frame.room }
                report.rooms[r].loosePhotos.append(p)
            }
        }
    }
}

/// The pictures for row photos: a saved still whole, or cropped to an item's box. A close-up is cut
/// from the walk-through video's own frame at that moment when the video is there and sharper than
/// the still (stills from a scan are 1280 px at most), otherwise from the still.
final class CloseUpSource {
    let id: UUID
    private lazy var generator: AVAssetImageGenerator? = {
        let url = InspectionStore.videoURL(self.id)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = .zero
        // The crop is the AI's box on the still: the same frame, not one a moment either side.
        g.requestedTimeToleranceBefore = CMTime(seconds: 0.02, preferredTimescale: 600)
        g.requestedTimeToleranceAfter = CMTime(seconds: 0.02, preferredTimescale: 600)
        return g
    }()

    init(report id: UUID) { self.id = id }

    /// `roll` is the still's tilt as filmed: the picture is levelled (see `StillLevel`).
    func image(index: Int, time: Double, crop given: [Double]?, roll: Double? = nil) -> UIImage? {
        guard let still = UIImage(contentsOfFile: InspectionStore.frameURL(id, index).path) else { return nil }
        guard var crop = given else { return StillLevel.levelled(still, roll: roll) }
        // A crop that will be levelled is taken a little wider, so the item keeps its margin.
        if let turn = FrameLevel.straighten(roll), still.size.height > 0 {
            crop = FrameLevel.grownCrop(crop, degrees: turn, aspect: Double(still.size.width / still.size.height))
        }
        var source = still
        let stillSide = max(still.size.width * still.scale, still.size.height * still.scale)
        if stillSide < 1500, let g = generator,
           let cg = try? g.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil),
           Double(max(cg.width, cg.height)) > Double(stillSide) * 1.2,
           abs(Double(cg.width) / Double(cg.height) - Double(still.size.width / still.size.height)) < 0.05 {
            source = UIImage(cgImage: cg)
        }
        guard let cut = Self.cropped(source, to: crop) ?? Self.cropped(still, to: crop) else { return nil }
        return StillLevel.levelled(cut, roll: roll)
    }

    /// The picture cut to `crop` (fractions of the upright picture).
    static func cropped(_ image: UIImage, to crop: [Double]) -> UIImage? {
        let upright: UIImage
        if image.imageOrientation == .up {
            upright = image
        } else {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            upright = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(at: .zero) }
        }
        guard let cg = upright.cgImage,
              let r = CloseUp.pixelRect(crop, width: Double(cg.width), height: Double(cg.height)),
              let cut = cg.cropping(to: CGRect(x: r.x, y: r.y, width: r.width, height: r.height)) else { return nil }
        return UIImage(cgImage: cut)
    }
}

/// Stills put on the report level: one filmed with the phone turned a little (see `FrameLevel`) is
/// turned back by the roll saved with it and cropped to a clean rectangle of the same shape.
enum StillLevel {
    /// A saved still, levelled.
    static func still(_ id: UUID, _ frame: KeyFrame) -> UIImage? {
        guard let image = UIImage(contentsOfFile: InspectionStore.frameURL(id, frame.index).path) else { return nil }
        return levelled(image, roll: frame.roll)
    }

    /// The picture turned clockwise by the roll and cropped clean; as it was when it needs no turning.
    static func levelled(_ image: UIImage, roll: Double?) -> UIImage {
        guard let degrees = FrameLevel.straighten(roll), image.size.width > 0, image.size.height > 0 else { return image }
        let w = image.size.width, h = image.size.height
        let keep = CGFloat(FrameLevel.keptScale(width: Double(w), height: Double(h), degrees: degrees))
        let size = CGSize(width: (w * keep).rounded(.down), height: (h * keep).rounded(.down))
        guard size.width >= 1, size.height >= 1 else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let c = ctx.cgContext
            c.translateBy(x: size.width / 2, y: size.height / 2)
            // Positive turns clockwise on screen (y runs down).
            c.rotate(by: CGFloat(degrees * .pi / 180))
            image.draw(in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        }
    }
}

/// Reads how good each saved still is, from a small grey copy.
enum FrameMeasure {
    static func qualities(_ frames: [KeyFrame], report id: UUID) -> [Int: FrameQuality] {
        var out: [Int: FrameQuality] = [:]
        for f in frames {
            if let q = quality(InspectionStore.frameURL(id, f.index)) { out[f.index] = q }
        }
        return out
    }

    static func quality(_ url: URL) -> FrameQuality? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 160] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options), cg.width > 0, cg.height > 0 else { return nil }
        let w = 128
        let h = max(48, min(256, w * cg.height / cg.width))
        var pixels = [UInt8](repeating: 0, count: w * h)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var q = FrameQuality.measure(gray: pixels, width: w, height: h)
        let found = people(url)
        q.faces = found.faces
        q.people = found.people
        return q
    }

    /// How many people's faces, and how many people (a swimmer, someone with their back turned), are
    /// in the still, so a picture of the room without people is chosen before one with them. Nil
    /// when it couldn't be looked at.
    static func people(_ url: URL) -> (faces: Int?, people: Int?) {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 640] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return (nil, nil) }
        let faceRequest = VNDetectFaceRectanglesRequest()
        let bodyRequest = VNDetectHumanRectanglesRequest()
        bodyRequest.upperBodyOnly = false
        guard (try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([faceRequest, bodyRequest])) != nil else { return (nil, nil) }
        // A face smaller than this is someone far off in the background, not a picture of a person.
        let faces = (faceRequest.results ?? []).filter { $0.boundingBox.width * $0.boundingBox.height >= 0.004 }.count
        // Someone filling less than this of the picture is far off and doesn't spoil it.
        let bodies = (bodyRequest.results ?? []).filter { $0.confidence >= 0.5 && $0.boundingBox.width * $0.boundingBox.height >= 0.02 }.count
        return (faces, bodies)
    }
}

/// The stills list for a report whose video hasn't been read yet. The stills themselves stay in the
/// report's frames folder; this says which room and moment each one is.
struct PendingAnalysis: Codable {
    var frames: [KeyFrame]
    var positionKeys: [Int] = []
    var positionValues: [Point2] = []
    var homeID: UUID?

    static let offlineReason = "Will fill in when back online."
    /// What reports saved before said for the same thing.
    static let olderOfflineReason = "Waiting for internet. The video will be read when this phone is back online."

    /// True when the report is only waiting for a connection.
    static func isOffline(_ reason: String?) -> Bool { reason == offlineReason || reason == olderOfflineReason }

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

/// Plates read while the areas are still being read: one read per still, started as soon as an area's
/// reply names an appliance with a plate, and picked up when the register is filled.
actor EarlyPlates {
    private var reads: [Int: Task<PlateReading?, Never>] = [:]

    func start(frame: Int, _ read: @escaping @Sendable () async -> PlateReading?) {
        guard reads[frame] == nil else { return }
        reads[frame] = Task { await read() }
    }

    /// The reading of the plate on `frame`: nil when it was never started, `.some(nil)` when it was
    /// started and couldn't be read.
    func result(frame: Int) async -> PlateReading?? {
        guard let task = reads[frame] else { return nil }
        return .some(await task.value)
    }
}
