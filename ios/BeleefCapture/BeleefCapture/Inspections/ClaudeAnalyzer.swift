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
        /// 429 or 529, with how long the service asked to wait (its retry-after), if it said.
        case busy(String, Double?)
        case other(Int, String)
        case network
        case empty
        /// The AI account needs attention; nothing is sent until it works again.
        case paused

        var errorDescription: String? {
            switch self {
            case .key: return "AI analysis isn't working in this version of the app. Fill the report in by hand for now."
            case .busy(let m, _): return m.isEmpty ? "The AI service is busy or your limit was reached. Try again shortly." : m
            case .other(let code, let m): return m.isEmpty ? "The AI service answered \(code)." : m
            case .network: return "The AI service couldn't be reached. Check the internet connection."
            case .empty: return "The AI service's answer couldn't be read."
            case .paused: return AIStatus.bannerText + ". Fill this in by hand for now."
            }
        }
    }

    /// The text of a reply, and why the model stopped writing ("end_turn", or "max_tokens" when the
    /// reply was cut off at the limit).
    struct Reply {
        var text: String
        var stopReason: String?
        var cutOff: Bool { stopReason == "max_tokens" }
    }

    /// One request, one answer. Returns the text of the reply.
    static func send(key: String, model: String, system: String?, parts: [Part], maxTokens: Int, timeout: TimeInterval) async throws -> String {
        try await sendReply(key: key, model: model, system: system, parts: parts, maxTokens: maxTokens, timeout: timeout).text
    }

    /// One request, one answer, with why the model stopped. When the service is busy (429, 529) the
    /// request is asked again after a short wait (2, 4, 8 s, or what the service asked for), up to
    /// four tries, inside a report run or for a long request; a request that timed out is tried once
    /// more inside a report run. Quick checks while filming are never held up by waiting.
    static func sendReply(key: String, model: String, system: String?, parts: [Part], maxTokens: Int, timeout: TimeInterval) async throws -> Reply {
        var attempt = 0
        while true {
            attempt += 1
            let deadline = AnalysisDeadline.current
            do {
                guard let deadline = deadline else {
                    // No run limit: the request still can't take longer than twice its own timeout (URLSession's timeout
                    // only counts silence, so a slow trickle could otherwise hold it open for a very long time).
                    return try await sendOnce(key: key, model: model, system: system, parts: parts, maxTokens: maxTokens, timeout: timeout,
                                              hardLimit: timeout * 2)
                }
                // Inside a report run with a time limit: each call gets at most what is left.
                let left = deadline.timeIntervalSinceNow
                if left < 8 { throw AnalysisDeadline.Expired() }
                return try await sendOnce(key: key, model: model, system: system, parts: parts, maxTokens: maxTokens,
                                          timeout: min(timeout, left), hardLimit: left)
            } catch let e as CancellationError {
                throw e
            } catch {
                var busyWait: Double?
                var busy = false
                if case .busy(_, let after) = (error as? ClaudeAPI.Failure) ?? .paused {
                    busy = true
                    busyWait = after
                }
                let slow = (error as? URLError)?.code == .timedOut || error is ClaudeAPI.TooSlow
                let mayWait = deadline != nil || timeout >= 60
                let tries = busy ? BusyRetry.attempts : (slow && deadline != nil ? 2 : 1)
                if !mayWait || attempt >= tries { throw error }
                let pause = busy ? BusyRetry.delay(afterAttempt: attempt, retryAfter: busyWait, spread: Double.random(in: 0...1)) : 1.5
                if let limit = deadline, limit.timeIntervalSinceNow < pause + 20 { throw error }
                try await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
            }
        }
    }

    /// The whole request took longer than allowed (URLSession's own timeout only counts silence).
    struct TooSlow: Error {}

    private static func sendOnce(key: String, model: String, system: String?, parts: [Part], maxTokens: Int, timeout: TimeInterval,
                                 hardLimit: TimeInterval? = nil) async throws -> Reply {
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
            case 429, 529:
                let after = ((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "retry-after")).flatMap { Double($0) }
                throw Failure.busy(message, after)
            default: throw Failure.other(code, message)
            }
        }
        // The reply is a list of blocks; only the text ones matter here.
        let blocks = json?["content"] as? [[String: Any]] ?? []
        let text = blocks.compactMap { ($0["type"] as? String) == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
        AIStatus.shared.noteWorking()
        guard !text.isEmpty else { throw Failure.empty }
        return Reply(text: text, stopReason: json?["stop_reason"] as? String)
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
    say whether it is clean and undamaged. Answer what the request asks for, briefly: ticks and a few words for every row \
    you can see. Reply with JSON only.
    """

    /// How a request reads an area: the whole form, or only what a second set of its stills adds.
    enum ReadMode: Sendable {
        case whole
        case adding
    }

    static func prompt(room: String, kind: String, items: [String], count: Int, commercial: Bool = false,
                       mode: ReadMode = .whole, examples: String? = nil, wholeBuilding: Bool = false) -> String {
        let style = examples ?? (commercial ? "" : ReferenceLibrary.promptBlock(items: items, perItem: 1))
        let premises = commercial ? "These are commercial premises (an office, shop or warehouse), not a home. " : ""
        let task: String
        switch mode {
        case .whole:
            task = "They are spread through all of this area's footage."
        case .adding:
            task = """
            They are MORE stills of this area, filmed between those of another reading that already answers every row from its own photos. \
            From these photos, give only what they add: a row ONLY when one of these photos shows a defect, dirt, mould, something broken, \
            missing or not working, or a count worth recording; and smoke alarms, meters and appliances you see. Leave out every other row, \
            and give no "ns", "a" or "o".
            """
        }
        return """
        Room: \(room). \(premises)This is the \(kind) inspection. The photos above are numbered Photo 1 to Photo \(count), in the order filmed. \(task)

        Rows on the form for this room:
        \(items.map { "- \($0)" }.joined(separator: "\n"))

        Reply with one JSON object and nothing else, in this short form. Leave out any key whose answer is null, unknown or empty. 1 means yes (true), 0 means no (false). Boxes are [x, y, w, h] in whole percent of the photo from the top left, for example [12, 40, 20, 15].
        {"f": [{"i": "row name", "c": 1|0, "u": 1|0, "w": 1|0, "d": ["scuff", "stain"], "n": "what it is and its condition, a few words", "p": [3, 5, 8], "b": {"3": [x, y, w, h], "5": [x, y, w, h]}, "lo": 1, "q": 1}],
         "ns": ["rows seen in none of these photos"],
         "a": ["rows for things this room clearly does not have"],
         "o": {"c": 1|0, "u": 1|0, "n": "the room as a whole, at most 12 words"},
         "sa": [{"p": 2, "l": "hallway ceiling", "b": [x, y, w, h], "su": 0, "on": 1|0}],
         "me": [{"t": "water"|"electricity"|"gas", "p": 4, "r": "01234.5", "b": [x, y, w, h], "su": 0}],
         "ap": [{"t": "oven"|"cooktop"|"rangehood"|"dishwasher"|"microwave"|"hot water system"|"split system air conditioner"|"ducted air conditioning"|"heater"|"washing machine"|"dryer"|"garbage disposal"|"pool pump", "fu": "gas"|"electric"|"solar"|"heat pump", "pl": "under the cooktop", "p": 3, "b": [x, y, w, h], "ps": 1|0, "pp": [4, 6], "pb": {"4": [x, y, w, h]}, "br": "...", "mo": "...", "se": "...", "ma": "...", "ur": ["serial"], "sv": {"d": "...", "by": "..."}, "sc": {"t": "gas"|"electrical", "d": "...", "by": "..."}, "co": "good"|"fair"|"poor"|"not working"}]}

        Rules:
        - Every row on the list goes in exactly one place, by the row's exact name: "f" when the item appears in at least one photo, even partly or in the background; "ns" when it is in none of these photos; "a" only when the photos show enough of the room to be sure it doesn't have the thing (no dishwasher, no bath, no pool, no blinds or curtains). No row may be left out.
        - In "f", answer "c" (clean) and "u" (undamaged) for every row. If it looks clean, "c": 1. If you can see no damage, "u": 1. Shadows and reflections are neither.
        - "c": 0 ONLY for real dirt: grime, dust, grease, stains or rubbish over an area, mould, or a fitting that is clearly unclean (a greasy cooktop, a dirty toilet or sink). An isolated small mark or a few scuffs on a wall, door, floor or cupboard is NOT dirty: give "c": 1 and name each mark in "n" ("Minor mark near the light switch", "Some scuffs on the lower door"), as an inspector writes "Some marks" with Clean Y.
        - "u": 0 for real damage: a crack, chip, burn, hole, dent, tear, peeling or flaking paint, water damage, swelling, something broken or missing.
        - The ticks are about the row's item ITSELF, the property's own surface or fitting. The tenant's things lying on, against or in front of it (loose cables or cords, boxes, toys, clothes, shoes, bags, personal items, the tenant's furniture, bins) are not damage to it: never give "u": 0 for them, and don't call the item loose or damaged because of them. Clutter is not dirt either: give "c": 0 only when the item's own surface is dirty, stained or marked (not for untidy rooms, dirty clothes or dishes lying about). Mention belongings in "n" only when they hide the item ("Partly obscured by boxes"), never as a defect.
        - "w" (working) is only for things that work: lights, switches, fans, taps, appliances, locks, blinds, doors and windows. 1 only when a photo shows it working (a light that is on, a blind that is drawn), 0 ONLY when it is visibly broken or faulty, otherwise leave it out: an oven, light or tap that is simply off was not tested, never 0. Never for walls, floors, ceilings, skirting boards and other surfaces.
        - "q": 1 only when a seen item is mostly hidden or too dark or blurred to judge at all. Then leave out "c" and "u" and say why in "n".
        - "other": anything worth noting that has no row of its own; if there is nothing, answer it from the room as a whole with no "n".
        - In a kitchen, look for each appliance and answer its row when you can see it: oven, griller, cooktop or stove, range hood or exhaust fan, dishwasher, sink and taps.
        - Look specifically for cracks (benchtops, tiles, walls, ceilings), chips (benchtop edges, door edges, tiles), burns (benchtops near the cooktop), patched or repainted areas on walls and doors (paint a slightly different colour or sheen: name them in "n", "Paint patch above the bed"), holes, peeling paint and water damage (stains, bubbling or swelling) on benchtops, walls, doors and floors. A line across a benchtop is a crack, not a mark. Use the closest, sharpest photo of each surface to judge it.
        - Look at EVERY photo that shows the item before answering, at full attention to small things: scuffs and marks low on walls and around light switches and door frames, chipped paint and edges, small holes, stains on carpet and grout, peeling paint, hairline cracks in tiles and ceilings, mould in corners and on silicone, dust and grease, missing parts (handles, covers, globes, screens, stoppers).
        - "d": the kinds of defect you can SEE on the item, from this list only: \(DefectType.promptWords.joined(separator: ", ")). Leave it out when there are none. Never list a defect you cannot see.
        - "n" (comment): on EVERY row in "f", as a professional inspector writes it: what the item is (material, colour, how many) and its condition, in at most 10 words when nothing is wrong ("White panel door and frame, clean and intact", "Grey large-format floor tiles, clean, no chips", "2 recessed downlights, both lit", "Stainless steel sink and mixer tap, clean"). Where there is a 0 tick, a defect, something missing, new, replaced, locked or not tested, say so in one or two short sentences. Plain third person, about the item only. Never write "I", and never mention photos, the video or the camera. Say what is visible and where ("near the skirting", "beside the window"), and name each defect by its kind. Every defect in "d" must be named in "n", and "n" must name no defect that is not in "d". Never leave a clause empty or end a list with a comma.
        - Ticks must agree with the defects: a stain, mould or dirt means "c": 0 (a few small marks alone do not); a scratch, scuff, chip, crack, peeling, hole, dent, tear, missing part or broken part means "u": 0; not working means "w": 0.
        - "p": the photos that show the item, best first, at most 6 (walls, floor and ceiling up to 10). The first shows the item best: sharp, straight (not tilted), with the item filling a good part of it; for walls, floors and ceilings a good stretch of that surface, not furniture, a plant or a person in front of it. Put photos with people in them last.
        - "lo": 1 when the item is small, far away, dark or partly hidden in every photo that shows it, so a defect could be missed.
        \(wholeBuilding ? Self.wholeBuildingRule(room) : Self.oneRoomRule(room))
        - "b": where the item ITSELF is in each photo in "p" where it is clearly visible; leave out a photo where it isn't. Box only the item named by the row, never something that looks like it: lights and smoke alarms are on the ceiling or high on a wall, floors and floor coverings are the floor at the bottom of the photo, blinds and curtains hang at a window, doors are tall door-shaped panels. A mirror is not a light, a toy is not a door, a toaster is not a floor covering. If you can't box the item exactly, leave it out of "b" and give "lo": 1.
        - "sa": every smoke alarm (smoke detector) you can see, once each even if several photos show it, with the photo that shows it best, where it is in a few words ("l"), and "on": whether its indicator light is visibly on. "me": every water, electricity or gas meter, with its reading "r" only when every digit can be read clearly. "su": 0 when it might be something else (a sensor, a light, a sprinkler).
        - "o": your impression of the whole room from all the photos: is it clean, is it undamaged.
        - "ap": every appliance supplied with the property that you can see (oven, cooktop, rangehood, dishwasher, built-in microwave, hot water system, air conditioner indoor or outdoor unit, ducted unit, heater, washing machine or dryer, garbage disposal, pool pump), once each however many photos show it, with the photo that shows it best and its box there.
        - "pp": the photos that show its data plate or compliance sticker (inside the oven door frame or drawer, on the edge of a dishwasher door, on the side of a hot water system, under the cover of an air conditioner), "pb" the plate's box in each, and "ps": 1 when any photo shows the plate.
        - Copy "br" (brand), "mo" (model), "se" (serial) and "ma" (manufacture date, year or date code) EXACTLY as printed on the plate, only when every character is clearly legible. NEVER guess, complete or correct a serial or model number: if any character is unclear, leave it out and name the field ("brand", "model", "serial", "made") in "ur". The brand may be read from the badge on the front.
        - "sv": a service tag or sticker, with the last service date "d" and who did it "by" as written; "sc": a gas or electrical safety check sticker, with its date and who did it. Copy dates exactly as written.
        \(style.isEmpty ? "" : "\n" + style + "\nThese show how to word a comment; keep each to a few words unless something is wrong.")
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
        /// Stills sent in a request that answered the whole form: the AI's boxes on them say where
        /// every item it saw is. Stills next to them may give more close-ups (`NeighbourShots`).
        var wholeRead: Set<Int> = []
    }

    typealias BatchReply = (findings: [InspectionFinding], impression: RoomImpression?, safety: [SafetySighting], appliances: [ApplianceSighting])

    /// Areas read at once: a typical home's areas all go in one round.
    static let parallelAreas = 12
    /// Room for a reply that writes ticks for every row and words only where there is something to
    /// note; a reply cut off at this is asked again once with `longReplyTokens`.
    static let replyTokens = 4000
    static let longReplyTokens = 12000

    /// Reads the video area by area: about 20 stills of each area spread through all of its footage
    /// (every visit, marked stills always) in one request that answers the whole form, and for an area
    /// filmed for a long time a second request with the stills between them, asked only for what they
    /// add. Every area's requests go out together. `only` narrows it to named rooms (the ones left last
    /// time). `read` and `unread` name the rooms that had footage and were, or were not, sent.
    /// `onAppliances` hears each area's appliances as soon as its request answers, so their plates can
    /// be read while the other areas are still being read.
    func analyseRooms(frames: [KeyFrame], report: ConditionReport, only: [String]?,
                      sharpness: [Int: Double] = [:],
                      progress: ((String) -> Void)? = nil,
                      onAppliances: (@Sendable ([ApplianceSighting]) -> Void)? = nil) async -> RoomsResult {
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
            if wideNames.contains(c.room) { counts[k].stills = min(frames.count, FrameSampling.perCall) }
        }
        let plan = ConditionReport.roomsWithinBudget(counts, perRoom: perRoom, budget: Self.stillBudget)
        result.unread = plan.unread
        struct RoomJob {
            let room: ReportRoom
            /// Sent in the request that answers the whole form.
            let full: [KeyFrame]
            /// Sent in a second request, asked only for what they add (long footage only).
            let extra: [KeyFrame]
        }
        var jobs: [RoomJob] = []
        for room in report.rooms where plan.read.contains(room.name) {
            let everywhere = wideNames.contains(room.name)
            let mine = everywhere ? frames : frames.filter { $0.room == room.name }
            let list = mine.map { (index: $0.index, time: $0.time, marked: $0.marked) }
            // Stills the phone's own guess put somewhere else may show something unusual: a few more of them are read.
            let family = RoomMatcher.family(of: room.name)
            let unusual = Set(mine.filter { f in
                guard let guess = f.guess, !RoomMatcher.isMeaningless(guess) else { return false }
                let theirs = RoomMatcher.family(of: guess)
                if let mine = family, let other = theirs { return mine != other }
                return ConditionReport.normalise(guess) != ConditionReport.normalise(room.name)
            }.map(\.index))
            let picked: (full: [Int], extra: [Int])
            if everywhere {
                picked = (FrameSampling.buildingWideSample(list, cap: min(perRoom, FrameSampling.perCall)), [])
            } else {
                let even = FrameSampling.areaRead(list, cap: perRoom, prefer: unusual)
                // The sharpest still of each moment is read: a smeared one hides cracks and chips.
                let sharpFull = FrameSampling.sharper(even.full, frames: list, sharpness: sharpness)
                let inFull = Set(sharpFull)
                let sharpExtra = FrameSampling.sharper(even.extra, frames: list.filter { !inFull.contains($0.index) }, sharpness: sharpness)
                picked = (sharpFull, sharpExtra)
            }
            let fullSet = Set(picked.full), extraSet = Set(picked.extra)
            let full = mine.filter { fullSet.contains($0.index) }.sorted { $0.time < $1.time }
            let extra = mine.filter { extraSet.contains($0.index) }.sorted { $0.time < $1.time }
            guard !full.isEmpty else { continue }
            jobs.append(RoomJob(room: room, full: full, extra: extra))
            result.wholeRead.formUnion(full.map(\.index))
        }
        // Every area's whole-form request first, so they all go in the first round; the short adding ones after.
        struct Flat: Sendable { let job: Int; let adding: Bool }
        let areaJobs = jobs
        let flat: [Flat] = jobs.indices.map { Flat(job: $0, adding: false) }
            + jobs.indices.filter { !jobs[$0].extra.isEmpty }.map { Flat(job: $0, adding: true) }
        struct Outcome: @unchecked Sendable { let flat: Flat; let reply: BatchReply?; let error: Error? }
        let areaCount = jobs.count
        let total = flat.count
        let tally = ReadTally()
        let started = Date()
        // Replies only arrive once complete, and every area is read at once: words and ring move on
        // every few seconds while they are out, not only when each one answers.
        let ticker: Task<Void, Never>? = progress.map { tell in
            Task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if Task.isCancelled { break }
                    let counts = await tally.counts()
                    let share = ProgressWords.readingShare(done: counts.all, total: total, elapsed: Date().timeIntervalSince(started))
                    tell(ProgressWords.readingLine(areas: areaCount, done: counts.areas, share: share))
                }
            }
        }
        progress?(ProgressWords.readingLine(areas: areaCount, done: 0, share: 0))
        let work: @Sendable (Flat) async -> Outcome = { f in
            let job = areaJobs[f.job]
            if Task.isCancelled { return Outcome(flat: f, reply: nil, error: CancellationError()) }
            if AnalysisDeadline.passed { return Outcome(flat: f, reply: nil, error: AnalysisDeadline.Expired()) }
            do {
                let reply = try await readBatch(f.adding ? job.extra : job.full, room: job.room.name, items: job.room.items.map(\.name),
                                                report: report, mode: f.adding ? .adding : .whole, wholeBuilding: wideNames.contains(job.room.name))
                // Plates can be read now, while the other areas are still being read.
                if !wideNames.contains(job.room.name), !reply.appliances.isEmpty { onAppliances?(reply.appliances) }
                let counts = await tally.add(adding: f.adding)
                let share = ProgressWords.readingShare(done: counts.all, total: total, elapsed: Date().timeIntervalSince(started))
                progress?(ProgressWords.readingLine(areas: areaCount, done: counts.areas, share: share))
                return Outcome(flat: f, reply: reply, error: nil)
            } catch {
                return Outcome(flat: f, reply: nil, error: error)
            }
        }
        var done: [Outcome] = await InspectionParallel.map(flat, limit: Self.parallelAreas, work)
        // A request the service was too busy for (after its own retries), or that lost the connection,
        // gets one more go while there is time, a few at a time, rather than leaving its area unread.
        let again = done.indices.filter { done[$0].reply == nil && Self.worthAnotherGo(done[$0].error) }
        if !again.isEmpty, !Task.isCancelled, !AnalysisDeadline.passed {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let firstGo = done
            let retried: [(Int, Outcome)] = await InspectionParallel.map(again, limit: 4) { i in (i, await work(firstGo[i].flat)) }
            for (i, o) in retried { done[i] = o }
        }
        ticker?.cancel()
        for (j, job) in jobs.enumerated() {
            let mine = done.filter { $0.flat.job == j }.sorted { !$0.flat.adding && $1.flat.adding }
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
                    // The adding request gives no view of the whole room: only the whole-form one speaks for it.
                    if !o.flat.adding, let i = reply.impression { impressions.append(i) }
                    // An area counts as read once its whole form was answered.
                    if !o.flat.adding { anyRead = true }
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

    /// A failed request worth one more go: the service was busy, or the connection dropped.
    static func worthAnotherGo(_ error: Error?) -> Bool {
        guard let failure = error as? ClaudeAPI.Failure else { return false }
        switch failure {
        case .busy, .network, .empty: return true
        default: return false
        }
    }

    /// Counts finished requests, and the areas whose whole form is answered, for progress words.
    actor ReadTally {
        private var all = 0
        private var areas = 0
        func add(adding: Bool) -> (all: Int, areas: Int) {
            all += 1
            if !adding { areas += 1 }
            return (all, areas)
        }
        func counts() -> (all: Int, areas: Int) { (all, areas) }
    }

    /// One request: an area's stills and every row of its form (or, for the second request of a long
    /// area, only what its stills add). A reply cut off at the token limit is asked again once with
    /// room for everything, so no row is lost.
    private func readBatch(_ batch: [KeyFrame], room: String, items: [String], report: ConditionReport,
                           mode: ReadMode, wholeBuilding: Bool = false) async throws -> BatchReply {
        var content: [ClaudeAPI.Part] = []
        var indexes: [Int] = []
        for f in batch {
            // Kitchens and bathrooms at more detail: hairline cracks in benchtops and tiles.
            let side = CGFloat(FrameSampling.side(forArea: room))
            guard let jpeg = ServerAnalyzer.smallJPEG(InspectionStore.frameURL(inspectionID, f.index), maxSide: side, quality: 0.6) else { continue }
            indexes.append(f.index)
            content.append(.text("Photo \(indexes.count)" + (f.marked ? " (the agent marked this moment)" : "")))
            content.append(.jpeg(jpeg))
        }
        guard !indexes.isEmpty else { return ([], nil, [], []) }
        content.append(.text(Self.prompt(room: room, kind: report.kind.rawValue, items: items, count: indexes.count,
                                         commercial: report.isCommercial, mode: mode, wholeBuilding: wholeBuilding)))
        // Ticks for every row and words only where there is something to note: a short reply, so the
        // wait is short. The reply only arrives once complete, so the timeout covers writing all of it.
        var reply = try await ClaudeAPI.sendReply(key: key, model: model, system: Self.system, parts: content,
                                                  maxTokens: Self.replyTokens, timeout: 300)
        if reply.cutOff {
            reply = try await ClaudeAPI.sendReply(key: key, model: model, system: Self.system, parts: content,
                                                  maxTokens: Self.longReplyTokens, timeout: 480)
        }
        let text = FindingParser.expandCompact(reply.text)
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
    func labelRooms(frames: [KeyFrame], roomNames: [String], progress: (@Sendable (Int, Int) -> Void)? = nil) async -> [Int: PhotoLabel] {
        let urls = frames.map { (key: $0.index, url: InspectionStore.frameURL(inspectionID, $0.index)) }
        return await Self.label(urls, roomNames: roomNames, key: key, progress: progress)
    }

    /// The same reading for photos already on the report (made before photos were labelled, or added
    /// from the video by hand). Returns photo id → label.
    static func labelPhotos(_ photos: [ReportPhoto], reportID: UUID, roomNames: [String], key: String) async -> [UUID: PhotoLabel] {
        let urls = photos.map { (key: $0.id, url: InspectionStore.photoURL(reportID, $0.fileName)) }
        return await label(urls, roomNames: roomNames, key: key)
    }

    /// Batches read at once when sorting stills into rooms (small pictures, short replies).
    static let parallelLabels = 6

    static func label<K: Hashable & Sendable>(_ items: [(key: K, url: URL)], roomNames: [String], key: String,
                                              progress: (@Sendable (Int, Int) -> Void)? = nil) async -> [K: PhotoLabel] {
        // Batches go out together (a few at a time) instead of one after another, so labelling a scan takes
        // about as long as one batch. The prompt judges each photo on what it shows, not on the one before.
        let batch = 16
        var slices: [[(key: K, url: URL)]] = []
        var start = 0
        while start < items.count {
            slices.append(Array(items[start..<min(start + batch, items.count)]))
            start += batch
        }
        let counter = InspectionParallel.Counter()
        let sliceCount = slices.count
        let batches = slices
        // One batch: nil when its request failed or its answer couldn't be read, so it can be asked again.
        let ask: @Sendable (Int, [(key: K, url: URL)]) async -> [K: PhotoLabel]? = { index, slice in
            if Task.isCancelled || AnalysisDeadline.passed { return nil }
            var parts: [ClaudeAPI.Part] = []
            var keys: [K] = []
            var out: [K: PhotoLabel] = [:]
            for item in slice {
                guard let jpeg = ServerAnalyzer.smallJPEG(item.url, maxSide: 384, quality: 0.45) else { continue }
                keys.append(item.key)
                parts.append(.text("Photo \(keys.count)"))
                parts.append(.jpeg(jpeg))
            }
            guard !keys.isEmpty else { return out }
            parts.append(.text(roomPrompt(rooms: roomNames, count: keys.count, before: nil)))
            guard let text = try? await ClaudeAPI.send(key: key, model: ClaudeAPI.liveModel, system: nil, parts: parts,
                                                       maxTokens: 2000, timeout: 60) else { return nil }
            let labels = FindingParser.photoLabels(from: text)
            // An answer that names no photo at all couldn't be read: asked again, not taken as "Unknown" for all.
            if labels.isEmpty { return nil }
            for (k, id) in keys.enumerated() {
                // A photo the model skipped is unsure, and is left off the routine report.
                out[id] = labels[k + 1] ?? PhotoLabel(room: "Unknown", view: nil)
            }
            let n = await counter.next()
            progress?(min(n, sliceCount), sliceCount)
            return out
        }
        var results: [(Int, [K: PhotoLabel]?)] = await InspectionParallel.map(Array(slices.enumerated()), limit: parallelLabels) { entry in
            (entry.offset, await ask(entry.offset, entry.element))
        }
        // Batches that failed (the service busy, a reply cut off) are asked once more, a few at a time, so
        // a stretch of the video is never left unsorted (164A Belmore Rd: six minutes in one area).
        let failed = results.filter { $0.1 == nil }.map { $0.0 }
        if !failed.isEmpty, !Task.isCancelled, !AnalysisDeadline.passed {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            let again: [(Int, [K: PhotoLabel]?)] = await InspectionParallel.map(failed, limit: 3) { index in
                (index, await ask(index, batches[index]))
            }
            for (index, got) in again {
                if let k = results.firstIndex(where: { $0.0 == index }) { results[k] = (index, got) }
            }
        }
        var out: [K: PhotoLabel] = [:]
        for (_, part) in results {
            if let part = part { out.merge(part) { _, new in new } }
        }
        return out
    }

    static func roomPrompt(rooms: [String], count: Int, before: String?) -> String {
        let earlier = before.map { " The photo just before Photo 1 was in the \($0)." } ?? ""
        return """
        These are Photo 1 to Photo \(count) from a video walk-through of a property, in the order filmed.\(earlier)
        The rooms on the report are: \(rooms.joined(separator: ", ")).

        For each photo, say which room the camera is in, judged only from what the photo shows (not from the photos before it). Use the report's name when the room is one of these, even if you would call it something else (a living, family or formal living room is the report's lounge room; "Bed 2" is Bedroom 2). The list comes from a floor plan that can be wrong: never give a name from it that the photo doesn't show. Don't call a room one of the list's bedrooms just because it is a room: a bedroom shows a bed, a mattress or a built-in robe, or is plainly a bedroom. A carpeted room with dark walls, a screen, a projector, speakers or tiered seating is "Cinema"; a room with a sofa or a TV that opens onto the rest of the house is a living room; a dining table, or the fireplace wall beside it, is the dining room. If the photo shows a room that is not on the list, such as a study, a study nook, a toilet, a laundry, a garage, a walk-in robe, the stairs, a butler's pantry or a cinema, give its plain name ("Stairs", "Butler's pantry", "Cinema"). Outside the house, say "Front exterior" for the front of the property or the street view of it; "Alfresco / Pool area" for an outdoor kitchen, barbecue, pool, patio, deck or alfresco on the ground; "Balcony" only for a balcony on an upper floor; and "Outside", "Back yard" or "Garage" otherwise. Say "Unknown" for a doorway, a blur, or a close-up of a floor or wall that could be anywhere.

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

        Also say which floor the camera is on, "floor": "ground" or "first" (or "second"), when the property has more than one floor and the photo shows it (the stairs were just climbed, a view down over a balustrade, an upstairs window); leave "floor" out when you can't tell.

        Also list the things in the photo that say which room it is, from this list only: bath, shower, vanity, toilet, bed, wardrobe, stove, oven, cooktop, rangehood, kitchen sink, dishwasher, washing machine, laundry tub, car, garage door, sofa, television, dining table, desk, person. Give [] when there are none. A bath, shower or toilet means a bathroom or toilet, a bed or a wardrobe a bedroom, a stove or oven a kitchen, whatever the room was called before. "person" is anyone in the photo, however small or turned away (a swimmer, someone walking past).

        Reply with JSON only: [{"photo": 1, "room": "...", "view": "wide", "floor": "ground", "things": ["bath", "vanity"]}]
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
        the video or AI. Describe only that area. If nothing is wrong, say so plainly, for example "Clean and well kept, with no damage seen." \
        The tenant's belongings (boxes, toys, clothes, their furniture, clutter) are not the property's condition: don't describe or judge them. \
        Only where they kept part of the area from being seen, add exactly "Some areas obscured by belongings."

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
