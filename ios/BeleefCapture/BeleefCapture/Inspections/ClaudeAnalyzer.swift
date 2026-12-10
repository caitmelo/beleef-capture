import Foundation
import UIKit

/// Talks to the Claude API (Anthropic's Messages API) straight from the phone, with the user's own key.
/// Endpoint, headers, image blocks and limits are as documented at platform.claude.com/docs
/// (Messages API, Vision, API versioning) in December 2026.
enum ClaudeAPI {
    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    /// The `anthropic-version` header. The docs list 2026-10-21 (recommended), 2023-06-01 and 2023-01-01.
    static let version = "2026-10-21"
    /// Balanced speed and quality, with image input.
    static let defaultModel = "claude-sonnet-5-5"
    /// The fastest model, for the cue while filming.
    static let liveModel = "claude-haiku-5-5"

    enum Part {
        case text(String)
        case jpeg(Data)
    }

    enum Failure: LocalizedError {
        case key
        case busy(String)
        case other(Int, String)
        case network
        case empty
        /// The AI account needs attention; nothing is sent until it works again.
        case paused

        var errorDescription: String? {
            switch self {
            case .key: return "AI analysis isn't working in this version of the app. Fill the report in by hand for now."
            case .busy(let m): return m.isEmpty ? "The AI service is busy or your limit was reached. Try again shortly." : m
            case .other(let code, let m): return m.isEmpty ? "The AI service answered \(code)." : m
            case .network: return "The AI service couldn't be reached. Check the internet connection."
            case .empty: return "The AI service's answer couldn't be read."
            case .paused: return AIStatus.bannerText + ". Fill this in by hand for now."
            }
        }
    }

    /// One request, one answer. Returns the text of the reply.
    static func send(key: String, model: String, system: String?, parts: [Part], maxTokens: Int, timeout: TimeInterval) async throws -> String {
        guard let deadline = AnalysisDeadline.current else {
            // No run limit: the request still can't take longer than twice its own timeout (URLSession's timeout
            // only counts silence, so a slow trickle could otherwise hold it open for a very long time).
            return try await sendOnce(key: key, model: model, system: system, parts: parts, maxTokens: maxTokens, timeout: timeout,
                                      hardLimit: timeout * 2)
        }
        // Inside a report run with a time limit: each call gets at most what is left, and a call that fails
        // for a passing reason (timed out, busy) is tried once more if there is time.
        var attempt = 0
        while true {
            attempt += 1
            let left = deadline.timeIntervalSinceNow
            if left < 8 { throw AnalysisDeadline.Expired() }
            do {
                return try await sendOnce(key: key, model: model, system: system, parts: parts, maxTokens: maxTokens,
                                          timeout: min(timeout, left), hardLimit: left)
            } catch let e as CancellationError {
                throw e
            } catch {
                var busy = false
                if case .busy = (error as? ClaudeAPI.Failure) ?? .paused { busy = true }
                let passing = (error as? URLError)?.code == .timedOut || busy || error is ClaudeAPI.TooSlow
                if attempt >= 2 || !passing || deadline.timeIntervalSinceNow < 20 { throw error }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    /// The whole request took longer than allowed (URLSession's own timeout only counts silence).
    struct TooSlow: Error {}

    private static func sendOnce(key: String, model: String, system: String?, parts: [Part], maxTokens: Int, timeout: TimeInterval,
                                 hardLimit: TimeInterval? = nil) async throws -> String {
        // Out of credit or refused earlier: don't wait on a call that will fail (one quiet try a launch).
        guard AIStatus.shared.mayTry() else { throw Failure.paused }
        var content: [[String: Any]] = []
        for part in parts {
            switch part {
            case .text(let t):
                content.append(["type": "text", "text": t])
            case .jpeg(let data):
                content.append(["type": "image",
                                "source": ["type": "base64", "media_type": "image/jpeg", "data": data.base64EncodedString()]])
            }
        }
        var body: [String: Any] = [
            "model": model.isEmpty ? defaultModel : model,
            "max_tokens": maxTokens,
            "messages": [["role": "user", "content": content]],
        ]
        if let system, !system.isEmpty { body["system"] = system }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(version, forHTTPHeaderField: "anthropic-version")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data: Data, response: URLResponse
        do {
            if let hardLimit {
                (data, response) = try await Self.withHardLimit(hardLimit) { try await URLSession.shared.data(for: request) }
            } else {
                (data, response) = try await URLSession.shared.data(for: request)
            }
        } catch is TooSlow {
            throw TooSlow()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if (error as? URLError)?.code == .cancelled { throw CancellationError() }
            Connectivity.note(error)
            throw Failure.network
        }
        // The service answered, so the phone's connection works.
        Connectivity.noteSuccess()
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard code == 200 else {
            let message = ((json?["error"] as? [String: Any])?["message"] as? String) ?? ""
            let lower = message.lowercased()
            if lower.contains("credit balance") || lower.contains("billing") {
                AIStatus.shared.noteAccountProblem()
                throw Failure.paused
            }
            switch code {
            case 401, 403:
                AIStatus.shared.noteAccountProblem()
                throw Failure.key
            case 429, 529: throw Failure.busy(message)
            default: throw Failure.other(code, message)
            }
        }
        // The reply is a list of blocks; only the text ones matter here.
        let blocks = json?["content"] as? [[String: Any]] ?? []
        let text = blocks.compactMap { ($0["type"] as? String) == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
        AIStatus.shared.noteWorking()
        guard !text.isEmpty else { throw Failure.empty }
        return text
    }

    /// A tiny text-only request, to check a key before relying on it.
    static func test(key: String, model: String) async -> String {
        do {
            _ = try await send(key: key, model: model, system: nil, parts: [.text("Reply with the single word OK.")],
                               maxTokens: 16, timeout: 20)
            return "Key works"
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? "The key couldn't be checked."
        }
    }
}

/// Fills the report from the walk-through's stills, a room at a time.
struct ClaudeAnalyzer: InspectionAnalyzer {
    let name = "claude"
    var key: String
    var model: String
    var inspectionID: UUID

    static let system = """
    You are helping a property manager fill in a residential tenancy condition report from photos taken \
    during a video walk-through of one room. This report is the baseline every later inspection is compared \
    against, so look closely at every photo and record every visible defect, however small. Be careful and \
    literal: write only what the photos show, never guess or invent. Be decisive: when you can see an item, \
    say whether it is clean and undamaged. Answer every row of the form. Reply with JSON only.
    """

    static func prompt(room: String, kind: String, items: [String], count: Int, commercial: Bool = false,
                       part: Int = 1, parts: Int = 1, examples: String? = nil, wholeBuilding: Bool = false) -> String {
        let style = examples ?? (commercial ? "" : ReferenceLibrary.promptBlock(items: items))
        let premises = commercial ? "These are commercial premises (an office, shop or warehouse), not a home. " : ""
        let share = parts > 1 ? " They are part \(part) of \(parts) of this room's footage; the other parts are read separately." : ""
        return """
        Room: \(room). \(premises)This is the \(kind) inspection. The photos above are numbered Photo 1 to Photo \(count), in the order filmed.\(share)

        Rows on the form for this room:
        \(items.map { "- \($0)" }.joined(separator: "\n"))

        Reply with one JSON object and nothing else:
        {"findings": [{"item": "...", "seen": true|false, "present": true|false, "defects": ["scuff", "stain"] or ["none visible"], "clean": true|false|null, "undamaged": true|false|null, "working": true|false|null, "comment": "...", "frameIndex": 3, "photos": [3, 5, 8], "box": [x, y, w, h], "boxes": {"3": [x, y, w, h], "5": [x, y, w, h]}, "confidence": "high"|"low", "uncertain": true|false}],
         "overall": {"clean": true|false|null, "undamaged": true|false|null, "comment": "the room as a whole, at most 12 words"},
         "absent": ["rows for things this room clearly does not have"],
         "safety": {"smokeAlarms": [{"photo": 2, "location": "hallway ceiling", "box": [x, y, w, h], "sure": true|false, "lightOn": true|false|null}],
                    "meters": [{"type": "water"|"electricity"|"gas", "photo": 4, "reading": "01234.5" or null, "box": [x, y, w, h], "sure": true|false}]},
         "appliances": [{"type": "oven"|"cooktop"|"rangehood"|"dishwasher"|"microwave"|"hot water system"|"split system air conditioner"|"ducted air conditioning"|"heater"|"washing machine"|"dryer"|"garbage disposal"|"pool pump", "fuel": "gas"|"electric"|"solar"|"heat pump"|"unknown", "place": "under the cooktop", "photo": 3, "box": [x, y, w, h], "plateSeen": true|false, "plate": {"photos": [4, 6], "boxes": {"4": [x, y, w, h]}}, "brand": "..." or null, "model": "..." or null, "serial": "..." or null, "made": "..." or null, "unreadable": ["serial"], "service": {"date": "..." or null, "by": "..." or null} or null, "safetyCheck": {"type": "gas"|"electrical", "date": "..." or null, "by": "..." or null} or null, "condition": "good"|"fair"|"poor"|"not working"|null}]}

        Rules:
        - Give one object for EVERY row on the list, using the row's exact name. No row may be left out.
        - "seen": true when the item appears in at least one photo, even partly or in the background. Then answer "clean" and "undamaged" with true or false. If it looks clean, say true. If you can see no damage, say true. If your comment would say "intact", "clean", "no damage" or "good condition", the matching answer must be true, never null.
        - "seen": false when the item is in none of these photos. Then give only {"item": "...", "seen": false, "present": true} and nothing else.
        - "present": false only when the photos show enough of the room to be sure the home doesn't have the thing (no dishwasher, no bath, no pool, no blinds or curtains). List those rows in "absent" too. Otherwise true.
        - Only say clean or undamaged is false when a photo clearly shows dirt, a stain, mould, a scuff, a crack, a chip, a hole or something broken. Shadows and reflections are not damage.
        - The ticks are about the row's item ITSELF. Things lying on, against or in front of it (loose cables or cords across a floor, furniture, boxes, bins, personal belongings, rubbish) are not damage to it: never set "undamaged" false for them, and don't call the item loose or damaged because of them. Mention them in the comment only as what they are ("cables lie across the floor").
        - "working" is only for things that work: lights, switches, fans, taps, appliances, locks, blinds, doors and windows. Say true only when a photo shows it working (a light that is on, a blind that is drawn), false when it is visibly broken, otherwise null. For walls, floors, ceilings, skirting boards and other surfaces it is always null.
        - "uncertain": true only when a seen item is mostly hidden or too dark or blurred to judge at all. Then leave clean and undamaged null and say why in the comment. Otherwise false.
        - "other": anything worth noting that has no row of its own; if there is nothing, answer it from the room as a whole with comment "".
        - In a kitchen, look for each appliance and answer its row when you can see it: oven, griller, cooktop or stove, range hood or exhaust fan, dishwasher, sink and taps. Say in the comment which one you saw, for example "Oven and cooktop, stainless steel, clean".
        - Look at EVERY photo that shows the item before answering, at full attention to small things: scuffs and marks low on walls and around light switches and door frames, chipped paint and edges, small holes, stains on carpet and grout, peeling paint, hairline cracks in tiles and ceilings, mould in corners and on silicone, dust and grease, missing parts (handles, covers, globes, screens, stoppers).
        - "defects": the kinds of defect you can SEE on the item, from this list only: \(DefectType.promptWords.joined(separator: ", ")). Give ["none visible"] when there are none. Never list a defect you cannot see.
        - "comment": 2 to 4 short sentences in plain third person, about the item only. Never write "I", and never mention photos, the video or the camera. Say what is visible and where ("near the skirting", "beside the window"), count things where you can ("2 ceiling light fittings", "6 picture hooks"), name each defect by its kind, and end with an overall judgement ("structurally intact", "appears clean and in good condition"). Every defect in "defects" must be named in the comment, and the comment must name no defect that is not in "defects". When there is no defect, say the item appears clean and in good condition. Never leave a clause empty or end a list with a comma. For an item not seen, give no comment.
        - Ticks must agree with the defects: a stain, mould, marks or dirt means "clean": false; a scratch, scuff, chip, crack, peeling, hole, dent, tear, missing part or broken part means "undamaged": false; not working means "working": false.
        - "photos": the numbers of EVERY photo that shows the item, best first. "frameIndex" is the first of them. The best photo shows the item itself clearly: for walls, floors and ceilings a good stretch of that surface, not furniture, a plant or a person in front of it. Put photos with people in them last, after every photo without people that shows the item.
        - "confidence": "low" when the item is small, far away, dark or partly hidden in every photo that shows it, so a defect could be missed; otherwise "high".
        \(wholeBuilding ? Self.wholeBuildingRule(room) : Self.oneRoomRule(room))
        - "frameIndex": the number of the photo that shows the item best: sharp, straight (not tilted), and with the item filling a good part of it.
        - "box": where the item ITSELF is in the frameIndex photo, as [x, y, width, height] in fractions of the photo from the top left. "boxes": the item's box in every photo in "photos" where it is clearly visible; leave out a photo where it isn't. Box only the item named by the row, never something that looks like it: lights and smoke alarms are on the ceiling or high on a wall, floors and floor coverings are the floor at the bottom of the photo, blinds and curtains hang at a window, doors are tall door-shaped panels. A mirror is not a light, a toy is not a door, a toaster is not a floor covering. If you can't box the item exactly, give null and "confidence": "low".
        - "safety": every smoke alarm (smoke detector) you can see, once each even if several photos show it, with the photo that shows it best, where it is in a few words and whether its indicator light is visibly on; and every water, electricity or gas meter, with its reading only when every digit can be read clearly (otherwise null). "sure": false when it might be something else (a sensor, a light, a sprinkler). Give empty lists when there are none.
        - "overall": your impression of the whole room from all the photos: is it clean, is it undamaged.
        - "appliances": every appliance supplied with the property that you can see (oven, cooktop, rangehood, dishwasher, built-in microwave, hot water system, air conditioner indoor or outdoor unit, ducted unit, heater, washing machine or dryer, garbage disposal, pool pump), once each however many photos show it, with the photo that shows it best and its box there. Give [] when there are none.
        - "plate": the photos that show its data plate or compliance sticker (inside the oven door frame or drawer, on the edge of a dishwasher door, on the side of a hot water system, under the cover of an air conditioner) and the plate's box in each. "plateSeen": true when any photo shows the plate.
        - Copy "brand", "model", "serial" and "made" (manufacture date, year or date code) EXACTLY as printed on the plate, only when every character is clearly legible. NEVER guess, complete or correct a serial or model number: if any character is unclear, give null and name the field in "unreadable". The brand may be read from the badge on the front.
        - "service": a service tag or sticker, with the last service date and who did it as written; "safetyCheck": a gas or electrical safety check sticker, with its date and who did it. Copy dates exactly as written. null when there is none.
        \(style.isEmpty ? "" : "\n" + style)
        """
    }

    static func oneRoomRule(_ room: String) -> String {
        "- This is the \(room) only. Describe only what is in this room, and never name another room in a comment: write \"Doorway frame clean\", not \"Bedroom doorway frame clean\"; \"Ceiling clean\", not \"Living area ceiling clean\". Ignore anything seen through a doorway into another room."
    }

    /// For an area of the whole building (Fire and services): the photos come from every room.
    static func wholeBuildingRule(_ room: String) -> String {
        "- \(room) covers the whole building, and these photos come from all of its rooms and levels. Answer each row from wherever it appears: exit signs, emergency lights, fire extinguishers, hose reels, smoke detectors, sprinklers, switchboards, meters, alarm panels and keypads, card readers and security cameras anywhere in the building. Say where each is in a few words (\"exit sign above the entry door\", \"smoke detector on the first-floor ceiling\") and count them where you can. A row is seen when any photo shows such a thing."
    }

    func analyse(frames: [KeyFrame], report: ConditionReport) async throws -> [InspectionFinding] {
        let (findings, note) = await analysePartial(frames: frames, report: report)
        if findings.isEmpty, let note { throw AnalysisError.server(0, note) }
        return findings
    }

    /// Everything that could be read, and a note if some rooms failed. A wrong key stops at once.
    /// At most this many stills are sent for one report in one go. Rooms that don't fit are left for
    /// "Analyse the rest" rather than being read from too few pictures.
    static let stillBudget = FrameSampling.budget
    static let timeUpNote = "Some rooms took too long to read. Tap Analyse the rest to read them now."

    func analysePartial(frames: [KeyFrame], report: ConditionReport) async -> ([InspectionFinding], String?) {
        let result = await analyseRooms(frames: frames, report: report, only: nil)
        return (result.findings, result.note)
    }

    struct RoomsResult {
        var findings: [InspectionFinding]
        var note: String?
        var read: [String]
        var unread: [String]
        /// Room name → what the AI thought of the room as a whole, and what it doesn't have.
        var impressions: [String: RoomImpression]
        /// Smoke alarms and meters seen.
        var safety: [SafetySighting] = []
        /// Appliances seen, with what their plates said.
        var appliances: [ApplianceSighting] = []
    }

    /// Reads the video room by room: the whole of each room's footage, a batch of stills a request,
    /// every visit to the room together. `only` narrows it to named rooms (the ones left last time).
    /// `read` and `unread` name the rooms that had footage and were, or were not, sent.
    func analyseRooms(frames: [KeyFrame], report: ConditionReport, only: [String]?,
                      progress: ((String) -> Void)? = nil) async -> RoomsResult {
        var result = RoomsResult(findings: [], note: nil, read: [], unread: [], impressions: [:])
        var counts: [(room: String, stills: Int)] = []
        // A building-wide area (Fire and services) has no footage of its own: it is read from stills of
        // every room, so exit signs, extinguishers and smoke detectors seen anywhere are answered.
        let filmedRooms = Set(frames.map(\.room))
        let wideNames = Set(report.rooms.filter { room in
            FrameSampling.isBuildingWide(room.name) && !filmedRooms.contains(room.name) && !report.isNotApplicable(room)
        }.map(\.name))
        for room in report.rooms {
            if let only, !only.contains(room.name) { continue }
            counts.append((room.name, frames.filter { $0.room == room.name }.count))
        }
        // Fewer stills a room when there are many rooms, so every room filmed is read in one go.
        let filmed = max(1, counts.filter { $0.stills > 0 }.count)
        let perRoom = FrameSampling.perRoom(filmedRooms: filmed)
        for (k, c) in counts.enumerated() where c.stills == 0 {
            if wideNames.contains(c.room) { counts[k].stills = min(frames.count, perRoom) }
        }
        let plan = ConditionReport.roomsWithinBudget(counts, perRoom: perRoom, budget: Self.stillBudget)
        result.unread = plan.unread
        // Every room's batches go out together (a few at a time) instead of room after room, so reading the
        // scan takes about as long as the slowest batch rather than the sum of all of them.
        struct RoomJob {
            let room: ReportRoom
            let chosen: [KeyFrame]
            let batches: [[KeyFrame]]
        }
        var jobs: [RoomJob] = []
        for room in report.rooms where plan.read.contains(room.name) {
            let everywhere = wideNames.contains(room.name)
            let mine = everywhere ? frames : frames.filter { $0.room == room.name }
            let list = mine.map { (index: $0.index, time: $0.time, marked: $0.marked) }
            let picked = Set(everywhere ? FrameSampling.buildingWideSample(list, cap: perRoom) : FrameSampling.sample(list, cap: perRoom))
            let chosen = mine.filter { picked.contains($0.index) }.sorted { $0.time < $1.time }
            guard !chosen.isEmpty else { continue }
            jobs.append(RoomJob(room: room, chosen: chosen, batches: FrameSampling.batches(chosen)))
        }
        struct Flat { let job: Int; let k: Int; let parts: Int }
        var flat: [Flat] = []
        for (j, job) in jobs.enumerated() {
            for k in job.batches.indices { flat.append(Flat(job: j, k: k, parts: job.batches.count)) }
        }
        struct Outcome: @unchecked Sendable { let flat: Flat; let reply: (findings: [InspectionFinding], impression: RoomImpression?, safety: [SafetySighting], appliances: [ApplianceSighting])?; let error: Error? }
        let roomCount = jobs.count
        let counter = InspectionParallel.Counter()
        // Six at once: a long walk-through (400+ stills, 10+ rooms) otherwise ran out of time with rooms unread.
        let done: [Outcome] = await InspectionParallel.map(flat, limit: 6) { f in
            let job = jobs[f.job]
            if Task.isCancelled { return Outcome(flat: f, reply: nil, error: CancellationError()) }
            if AnalysisDeadline.passed { return Outcome(flat: f, reply: nil, error: AnalysisDeadline.Expired()) }
            do {
                let reply = try await readBatch(job.batches[f.k], room: job.room.name, items: job.room.items.map(\.name), report: report,
                                                part: f.k + 1, parts: f.parts, wholeBuilding: wideNames.contains(job.room.name))
                let n = await counter.next()
                progress?("Read \(min(n, flat.count)) of \(flat.count) batches across \(roomCount) rooms…")
                return Outcome(flat: f, reply: reply, error: nil)
            } catch {
                return Outcome(flat: f, reply: nil, error: error)
            }
        }
        for (j, job) in jobs.enumerated() {
            let mine = done.filter { $0.flat.job == j }.sorted { $0.flat.k < $1.flat.k }
            var found: [InspectionFinding] = []
            var impressions: [RoomImpression] = []
            var anyRead = false
            for o in mine {
                if let reply = o.reply {
                    found += reply.findings
                    // A building-wide area sees the same smoke alarms and appliances as the rooms they are in.
                    if !wideNames.contains(job.room.name) {
                        result.safety += reply.safety
                        result.appliances += reply.appliances
                    }
                    if let i = reply.impression { impressions.append(i) }
                    anyRead = true
                } else if let error = o.error, !(error is CancellationError) {
                    if error is AnalysisDeadline.Expired || error is ClaudeAPI.TooSlow || (error as? URLError)?.code == .timedOut {
                        result.note = Self.timeUpNote
                    } else {
                        result.note = (error as? LocalizedError)?.errorDescription ?? "The video couldn't be analysed."
                    }
                }
            }
            guard anyRead else { continue }
            let merged = RowAnswers.merge(found)
            result.findings += merged
            let seen = Set(merged.map { ConditionReport.normalise($0.item) })
            result.impressions[job.room.name] = RoomImpression.merge(impressions, seen: seen)
            result.read.append(job.room.name)
        }
        if let n = result.note, !result.findings.isEmpty { result.note = "Some rooms couldn't be read: " + n }
        return result
    }

    /// One request: a batch of a room's stills and every row of its form.
    private func readBatch(_ batch: [KeyFrame], room: String, items: [String], report: ConditionReport,
                           part: Int, parts: Int, wholeBuilding: Bool = false) async throws -> (findings: [InspectionFinding], impression: RoomImpression?, safety: [SafetySighting], appliances: [ApplianceSighting]) {
        var content: [ClaudeAPI.Part] = []
        var indexes: [Int] = []
        for f in batch {
            guard let jpeg = ServerAnalyzer.smallJPEG(InspectionStore.frameURL(inspectionID, f.index), maxSide: 896, quality: 0.6) else { continue }
            indexes.append(f.index)
            content.append(.text("Photo \(indexes.count)" + (f.marked ? " (the agent marked this moment)" : "")))
            content.append(.jpeg(jpeg))
        }
        guard !indexes.isEmpty else { return ([], nil, [], []) }
        content.append(.text(Self.prompt(room: room, kind: report.kind.rawValue, items: items, count: indexes.count,
                                         commercial: report.isCommercial, part: part, parts: parts, wholeBuilding: wholeBuilding)))
        // Two to four sentences for every row, plus the appliances and their plates: room for them all.
        // The reply only arrives once it is complete, so the wait must cover writing all of it: a kitchen
        // with its appliances ran past 3 minutes, timed out, and the room was never read.
        let text = try await ClaudeAPI.send(key: key, model: model, system: Self.system, parts: content, maxTokens: 12000, timeout: 480)
        return (FindingParser.findings(from: text, room: room, items: items, photoIndexes: indexes),
                FindingParser.impression(from: text, items: items),
                FindingParser.safety(from: text, room: room, photoIndexes: indexes),
                FindingParser.appliances(from: text, room: room, photoIndexes: indexes))
    }

    /// A close-up of an appliance's data plate (cut from the sharpest still, at full size), read on
    /// its own so small print is legible. Nil when it couldn't be asked.
    static func readPlate(key: String, appliance: String, jpeg: Data) async -> PlateReading? {
        let ask = """
        This is a close-up from a rental inspection video, cut around the data plate, compliance sticker, service tag or safety check sticker of the \(appliance). \
        Transcribe what is printed. Copy text EXACTLY as printed, and only when every character is clearly legible. NEVER guess, complete or correct a serial or model number: \
        if any character of a field is unclear, give null and name the field in "unreadable". Copy dates exactly as written.
        Reply with JSON only: {"plateSeen": true|false, "brand": "..." or null, "model": "..." or null, "serial": "..." or null, "made": "manufacture date, year or date code" or null, \
        "unreadable": ["serial"], "fuel": "gas"|"electric"|"solar"|"heat pump"|"unknown", "service": {"date": "..." or null, "by": "..." or null} or null, \
        "safetyCheck": {"type": "gas"|"electrical", "date": "..." or null, "by": "..." or null} or null}
        """
        guard let text = try? await ClaudeAPI.send(key: key, model: InspectionAI.model, system: nil, parts: [.jpeg(jpeg), .text(ask)],
                                                   maxTokens: 400, timeout: 60) else { return nil }
        return FindingParser.plateReading(from: text)
    }

    /// Which room each still is in, and what it shows as a photo (a wide view, a close-up, the front of
    /// the property, or a poor picture: mostly ceiling, a plain wall, blurry or tilted). Small copies go
    /// a batch at a time; the model answers with the report's room names, or a plain name for a room
    /// the report lacks. Returns still index → label. Empty when nothing could be read.
    func labelRooms(frames: [KeyFrame], roomNames: [String]) async -> [Int: PhotoLabel] {
        let urls = frames.map { (key: $0.index, url: InspectionStore.frameURL(inspectionID, $0.index)) }
        return await Self.label(urls, roomNames: roomNames, key: key)
    }

    /// The same reading for photos already on the report (made before photos were labelled, or added
    /// from the video by hand). Returns photo id → label.
    static func labelPhotos(_ photos: [ReportPhoto], reportID: UUID, roomNames: [String], key: String) async -> [UUID: PhotoLabel] {
        let urls = photos.map { (key: $0.id, url: InspectionStore.photoURL(reportID, $0.fileName)) }
        return await label(urls, roomNames: roomNames, key: key)
    }

    static func label<K: Hashable & Sendable>(_ items: [(key: K, url: URL)], roomNames: [String], key: String) async -> [K: PhotoLabel] {
        // Batches go out together (a few at a time) instead of one after another, so labelling a scan takes
        // about as long as one batch. The prompt judges each photo on what it shows, not on the one before.
        let batch = 16
        var slices: [[(key: K, url: URL)]] = []
        var start = 0
        while start < items.count {
            slices.append(Array(items[start..<min(start + batch, items.count)]))
            start += batch
        }
        let results: [(Int, [K: PhotoLabel])] = await InspectionParallel.map(Array(slices.enumerated()), limit: 3) { entry in
            let (index, slice) = entry
            if Task.isCancelled || AnalysisDeadline.passed { return (index, [:]) }
            var parts: [ClaudeAPI.Part] = []
            var keys: [K] = []
            var out: [K: PhotoLabel] = [:]
            for item in slice {
                guard let jpeg = ServerAnalyzer.smallJPEG(item.url, maxSide: 384, quality: 0.45) else { continue }
                keys.append(item.key)
                parts.append(.text("Photo \(keys.count)"))
                parts.append(.jpeg(jpeg))
            }
            guard !keys.isEmpty else { return (index, out) }
            parts.append(.text(roomPrompt(rooms: roomNames, count: keys.count, before: nil)))
            guard let text = try? await ClaudeAPI.send(key: key, model: ClaudeAPI.liveModel, system: nil, parts: parts,
                                                       maxTokens: 1400, timeout: 60) else { return (index, out) }
            let labels = FindingParser.photoLabels(from: text)
            for (k, id) in keys.enumerated() {
                // A photo the model skipped is unsure, and is left off the routine report.
                out[id] = labels[k + 1] ?? PhotoLabel(room: "Unknown", view: nil)
            }
            return (index, out)
        }
        var out: [K: PhotoLabel] = [:]
        for (_, part) in results { out.merge(part) { _, new in new } }
        return out
    }

    static func roomPrompt(rooms: [String], count: Int, before: String?) -> String {
        let earlier = before.map { " The photo just before Photo 1 was in the \($0)." } ?? ""
        return """
        These are Photo 1 to Photo \(count) from a video walk-through of a property, in the order filmed.\(earlier)
        The rooms on the report are: \(rooms.joined(separator: ", ")).

        For each photo, say which room the camera is in, judged only from what the photo shows (not from the photos before it). Use the report's name when the room is one of these, even if you would call it something else (a living, family or formal living room is the report's lounge room; "Bed 2" is Bedroom 2). If the photo shows a room that is not on the list, such as a study, a study nook, a toilet, a laundry, a garage or a walk-in robe, give its plain name. Outside the house, say "Front exterior" for the front of the property or the street view of it, and "Outside", "Back yard", "Garage" or "Balcony" otherwise. Say "Unknown" for a doorway, a blur, or a close-up of a floor or wall that could be anywhere.

        Also say what the photo shows, as a photo for an inspection report, with one word:
        - "wide": a level view showing most of the room or area
        - "detail": a clear close view of one thing (an appliance, a stain, a fixture)
        - "front": the front of the property, the facade seen from the street or driveway
        - "ceiling": mostly ceiling or lights
        - "wall": mostly a plain wall, door or cupboard face with little else
        - "floor": mostly floor or feet
        - "blurry": smeared or out of focus
        - "tilted": the camera is clearly tilted or sideways
        - "dark": too dark to see

        Also list the things in the photo that say which room it is, from this list only: bath, shower, vanity, toilet, bed, stove, oven, cooktop, rangehood, kitchen sink, dishwasher, washing machine, laundry tub, car, garage door, sofa, television, dining table, desk. Give [] when there are none. A bath, shower or toilet means a bathroom or toilet, a bed a bedroom, a stove or oven a kitchen, whatever the room was called before.

        Reply with JSON only: [{"photo": 1, "room": "...", "view": "wide", "things": ["bath", "vanity"]}]
        """
    }

    /// One or two sentences for each area of a routine report, written from its photos and what was
    /// recorded on its rows. Returns area id → note.
    static func areaNotes(_ areas: [RoutineAreaView], reportID: UUID, key: String) async -> [String: String] {
        var parts: [ClaudeAPI.Part] = []
        var asked: [String] = []
        for area in areas where !area.notApplicable && (!area.photos.isEmpty || !area.findings.isEmpty) {
            asked.append(area.id)
            // Everything recorded on the area's rows, so the note and the rows say the same thing.
            let findings = area.findings.isEmpty ? "nothing recorded" : area.findings.prefix(30).joined(separator: "; ")
            parts.append(.text("Area id \"\(area.id)\": \(area.name). Recorded: \(findings). Photos of this area follow (\(min(area.photos.count, 4)))."))
            for p in area.photos.prefix(4) {
                if let jpeg = ServerAnalyzer.smallJPEG(InspectionStore.photoURL(reportID, p.fileName), maxSide: 512, quality: 0.5) {
                    parts.append(.jpeg(jpeg))
                }
            }
        }
        guard !asked.isEmpty else { return [:] }
        parts.append(.text("""
        You are writing the condition notes of a routine (periodic) rental inspection report that goes to the landlord. \
        For each area above, write one or two short, natural sentences (at most 30 words) about its condition, from its photos and what was recorded. \
        Say first anything that needs cleaning, repair or maintenance, and never leave out a problem that was recorded. Don't repeat yourself, don't list every item, and don't mention photos, \
        the video or AI. Describe only that area. If nothing is wrong, say so plainly, for example "Clean and well kept, with no damage seen."

        Reply with JSON only, one entry per area id: {"\(asked[0])": "..."}
        """))
        guard let text = try? await ClaudeAPI.send(key: key, model: InspectionAI.model, system: nil, parts: parts,
                                                   maxTokens: 1200, timeout: 90) else { return [:] }
        let notes = FindingParser.areaNotes(from: text)
        return notes.filter { asked.contains($0.key) }
    }

    /// Every marked still, then the rest spread evenly through the room.
    static func pick(_ frames: [KeyFrame], limit: Int) -> [KeyFrame] {
        guard frames.count > limit else { return frames }
        let marked = Array(frames.filter(\.marked).prefix(limit))
        let rest = frames.filter { !$0.marked }
        let room = limit - marked.count
        guard room > 0, !rest.isEmpty else { return marked.sorted { $0.index < $1.index } }
        var chosen = marked
        for k in 0..<room {
            chosen.append(rest[min(rest.count - 1, k * rest.count / room)])
        }
        var seen = Set<Int>()
        return chosen.filter { seen.insert($0.index).inserted }.sorted { $0.index < $1.index }
    }

    /// One still while filming: is there something worth a closer look?
    static func liveCheck(key: String, room: String, jpeg: Data) async -> ServerAnalyzer.LiveReply? {
        let ask = """
        This is one frame from a rental inspection video\(room.isEmpty ? "" : " in the \(room)"). Is there visible damage or dirt \
        worth a closer look (a stain, mould, a crack, a hole, a scuff, something broken)? Ordinary wear, shadows and reflections do not count. \
        Also name the main fixture or fitting in view (oven, cooktop, rangehood, dishwasher, hot water system, air conditioner, heater, sink, toilet, bath, shower, vanity, blinds, window, door, lights, \
        smoke alarm, water meter, electricity meter, gas meter, wardrobe, cupboards, floor coverings, ...), with its box, and whether it looks clean and undamaged. \
        Say "sure": true only when you are certain what it is and the box holds it. \
        Reply with JSON only: {"damage": true|false, "what": "the damaged thing in one or two words, such as wall, floor, ceiling, door, window, blinds, carpet, bench top, cupboard", "box": [x, y, w, h] or null, \
        "item": "the main thing in view" or null, "itemBox": [x, y, w, h] or null, "clean": true|false|null, "undamaged": true|false|null, "sure": true|false, "reading": "a meter's reading if every digit is clear" or null}, boxes as fractions of the frame from the top left.
        """
        guard let text = try? await ClaudeAPI.send(key: key, model: ClaudeAPI.liveModel, system: nil, parts: [.jpeg(jpeg), .text(ask)],
                                                   maxTokens: 200, timeout: 8),
              let reply = FindingParser.live(from: text) else { return nil }
        var out = ServerAnalyzer.LiveReply(damage: reply.damage, box: reply.box, what: reply.what)
        out.sighting = FindingParser.liveItem(from: text, time: 0)
        out.reading = FindingParser.liveReading(from: text)
        return out
    }
}

/// The time limit for one report run (making a report from a scan, or reading a video again). Calls made
/// inside `run` see it through a task-local value, so nothing spins past the limit.
enum AnalysisDeadline {
    @TaskLocal static var current: Date?
    struct Expired: Error {}

    static func run<T>(seconds: TimeInterval, _ body: () async -> T) async -> T {
        await $current.withValue(Date().addingTimeInterval(seconds)) { await body() }
    }

    static var passed: Bool { current.map { $0.timeIntervalSinceNow <= 0 } ?? false }
}

extension ClaudeAPI {
    /// Runs `work`, and gives up with `TooSlow` after `seconds` even if the connection stays open.
    static func withHardLimit<T: Sendable>(_ seconds: TimeInterval, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(max(1, seconds) * 1_000_000_000))
                throw TooSlow()
            }
            let first = try await group.next()!
            group.cancelAll()
            return first
        }
    }
}

/// AI settings. The key is built into the app and is read only when a request is made.
enum InspectionAI {
    static let keyAccount = "claude-api-key"
    static let modelKey = "claudeModel"
    static let liveKey = "claudeLiveCues"
    static let serverKey = "analysisServerURL"

    /// The key built into the app (set from a build secret). A key saved by an older version is used only if there is none.
    static var key: String? {
        let built = (Bundle.main.object(forInfoDictionaryKey: "BeleefAIKey") as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !built.isEmpty { return built }
        return KeychainStore.get(keyAccount)
    }
    static var hasKey: Bool { key != nil }
    static var model: String {
        let m = (UserDefaults.standard.string(forKey: modelKey) ?? "").trimmingCharacters(in: .whitespaces)
        return m.isEmpty ? ClaudeAPI.defaultModel : m
    }
    /// On unless turned off in AI settings.
    static var liveCues: Bool { UserDefaults.standard.object(forKey: liveKey) as? Bool ?? true }

    /// Live checks pause while the phone is hot (serious and above), as the scan does.
    static var coolEnough: Bool { LiveCuePolicy.allowed(ScanViewController.heatLevel(ProcessInfo.processInfo.thermalState)) }

    typealias LiveCheck = @Sendable (_ room: String, _ jpeg: Data) async -> ServerAnalyzer.LiveReply?

    /// What checks a frame while filming, and how many seconds to leave between checks. Nil when nothing is set up.
    static func liveChecker(server: String) -> (check: LiveCheck, every: Double)? {
        if liveCues, let key = key {
            return ({ room, jpeg in await ClaudeAnalyzer.liveCheck(key: key, room: room, jpeg: jpeg) }, 4)
        }
        if !hasKey, ServerAnalyzer.endpoint(server) != nil {
            return ({ room, jpeg in await ServerAnalyzer.liveCheck(server: server, room: room, jpeg: jpeg) }, 3)
        }
        return nil
    }
}

/// Runs work on many items at once, at most `limit` at a time, and returns the results in the order of
/// the items. Used so the AI reads a scan's rooms and batches together instead of one after another.
enum InspectionParallel {
    static func map<T: Sendable, R: Sendable>(_ items: [T], limit: Int,
                                              _ work: @escaping @Sendable (T) async -> R) async -> [R] {
        guard !items.isEmpty else { return [] }
        var results = [R?](repeating: nil, count: items.count)
        await withTaskGroup(of: (Int, R).self) { group in
            var next = 0
            let width = max(1, min(limit, items.count))
            while next < width {
                let i = next
                group.addTask { (i, await work(items[i])) }
                next += 1
            }
            while let (i, r) = await group.next() {
                results[i] = r
                if next < items.count {
                    let j = next
                    group.addTask { (j, await work(items[j])) }
                    next += 1
                }
            }
        }
        return results.compactMap { $0 }
    }

    /// Counts finished pieces of work, for progress words.
    actor Counter {
        private var n = 0
        func next() -> Int { n += 1; return n }
    }
}
