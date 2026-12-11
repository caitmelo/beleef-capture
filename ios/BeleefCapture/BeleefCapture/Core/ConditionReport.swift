import Foundation

// The NSW Residential Tenancies Regulation 2019, Schedule 2 condition report, as data.
// Pure Foundation, so it is tested with `swift test`.

/// A Yes / No answer that may not have been given yet.
public enum Tri: String, Codable, Sendable, CaseIterable {
    case unset, yes, no, notApplicable

    public var letter: String {
        switch self {
        case .unset: return ""
        case .yes: return "Y"
        case .no: return "N"
        case .notApplicable: return "N/A"
        }
    }

    /// Unset → Yes → No → Unset. N/A is only reached where a question allows it.
    public func next(allowsNA: Bool = false) -> Tri {
        switch self {
        case .unset: return .yes
        case .yes: return .no
        case .no: return allowsNA ? .notApplicable : .unset
        case .notApplicable: return .unset
        }
    }
}

public enum InspectionKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case ingoing, outgoing, periodic
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .ingoing: return "Ingoing"
        case .outgoing: return "Outgoing"
        case .periodic: return "Periodic"
        }
    }
    /// The report's name: a periodic visit is an inspection report, not the tenancy's condition report.
    public var reportTitle: String { self == .periodic ? "Periodic inspection report" : "\(title) condition report" }
    /// Which half of the form this inspection fills in. A periodic visit stands alone and uses the first.
    public var phase: ReportPhase { self == .outgoing ? .end : .start }
}

public enum ReportPhase: String, Codable, Sendable {
    case start, end
    public var title: String { self == .start ? "START of tenancy" : "END of tenancy" }
}

/// One side (start or end) of an item row.
public struct ItemState: Codable, Equatable, Sendable {
    public var clean: Tri
    public var undamaged: Tri
    public var working: Tri
    public var comment: String
    public var tenantAgrees: Tri
    public var tenantComment: String

    public init(clean: Tri = .unset, undamaged: Tri = .unset, working: Tri = .unset, comment: String = "",
                tenantAgrees: Tri = .unset, tenantComment: String = "") {
        self.clean = clean
        self.undamaged = undamaged
        self.working = working
        self.comment = comment
        self.tenantAgrees = tenantAgrees
        self.tenantComment = tenantComment
    }

    public var isChecked: Bool { clean != .unset || undamaged != .unset || working != .unset }
    public var needsAttention: Bool { clean == .no || undamaged == .no || working == .no }
}

public struct ReportPhoto: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var fileName: String
    /// Seconds into the video, when it came from the video.
    public var time: Double?
    public var phase: ReportPhase
    public var caption: String
    /// Where the camera stood on the floor plan, in metres, when the picture came from a scan.
    public var planX: Double?
    public var planY: Double?
    /// The scanned home that plan belongs to.
    public var homeID: UUID?
    /// When the picture was taken or added. Optional so reports saved before this existed still load.
    public var takenAt: Date?
    /// Where the photo was taken, when the user asked for locations to be kept.
    public var latitude: Double?
    public var longitude: Double?
    /// The photo this one is a marked-up copy of. The original is kept.
    public var markupOf: UUID?
    /// The room the AI saw in this picture ("Laundry", "Front exterior", "Unknown"), when it was asked.
    /// A routine report shows the photo only under the area this names.
    public var seenRoom: String?
    /// What the AI said of the picture as a photo: wide, detail, front, ceiling, wall, floor, blurry,
    /// tilted or dark (see `PhotoView`).
    public var seenView: String?
    /// The room the phone was standing in when the picture was taken (from where the camera was on the
    /// plan during the scan). Where it goes comes from this first; `seenRoom` is only a cross-check.
    public var placedRoom: String?
    /// Whether the row this photo sits under was checked against the picture: "verified" (the AI boxed
    /// that item in it and the box is where such a thing can be), "unsure" (shown without its row's
    /// name until someone keeps it), "kept" (kept by hand). Nil for photos put on a row by hand.
    public var labelCheck: String?
    /// Only the day of `takenAt` is known (a video from the library with no date of its own): the
    /// photo is stamped with the date alone, never a made-up time.
    public var dayOnly: Bool?

    public init(id: UUID = UUID(), fileName: String, time: Double? = nil, phase: ReportPhase, caption: String = "",
                planX: Double? = nil, planY: Double? = nil, homeID: UUID? = nil) {
        self.id = id
        self.fileName = fileName
        self.time = time
        self.phase = phase
        self.caption = caption
        self.planX = planX
        self.planY = planY
        self.homeID = homeID
    }

    public var timeLabel: String {
        guard let time else { return "" }
        let s = Int(time.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

public struct ReportItem: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var start: ItemState
    public var end: ItemState
    public var photos: [ReportPhoto]
    /// The row's stable key ("walls", "toilet"), the same at every inspection of the property. See InspectionLayout.swift.
    public var key: String?

    public init(id: UUID = UUID(), name: String, start: ItemState = ItemState(), end: ItemState = ItemState(), photos: [ReportPhoto] = []) {
        self.id = id
        self.name = name
        self.start = start
        self.end = end
        self.photos = photos
    }

    public func state(_ phase: ReportPhase) -> ItemState { phase == .start ? start : end }

    public mutating func setState(_ s: ItemState, _ phase: ReportPhase) {
        if phase == .start { start = s } else { end = s }
    }

    public var title: String { name.prefix(1).uppercased() + name.dropFirst() }
}

public struct ReportRoom: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var items: [ReportItem]
    /// Moments the agent marked in this room that are not yet attached to an item.
    public var loosePhotos: [ReportPhoto]
    /// The area's stable key ("bedroom-2"), the same at every inspection of the property. See InspectionLayout.swift.
    public var areaKey: String?

    public init(id: UUID = UUID(), name: String, items: [ReportItem], loosePhotos: [ReportPhoto] = []) {
        self.id = id
        self.name = name
        self.items = items
        self.loosePhotos = loosePhotos
    }

    public func attentionCount(_ phase: ReportPhase) -> Int { items.filter { $0.state(phase).needsAttention }.count }
}

public struct ReportQuestion: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var section: String
    public var text: String
    public var answer: Tri
    public var allowsNA: Bool
    /// A date the form asks for beside this question, for example "Date last checked".
    public var dateLabel: String?
    public var date: String
    /// Answered by the tenant rather than the landlord or agent.
    public var forTenant: Bool
    /// Free text the form asks for under this question ("If no, specify which items").
    public var noteLabel: String?
    public var note: String

    public init(id: String, section: String, text: String, allowsNA: Bool = false, dateLabel: String? = nil,
                forTenant: Bool = false, noteLabel: String? = nil) {
        self.id = id
        self.section = section
        self.text = text
        self.answer = .unset
        self.allowsNA = allowsNA
        self.dateLabel = dateLabel
        self.date = ""
        self.forTenant = forTenant
        self.noteLabel = noteLabel
        self.note = ""
    }
}

public struct ReportSignature: Codable, Equatable, Sendable {
    public var fileName: String?
    public var date: String
    public init(fileName: String? = nil, date: String = "") {
        self.fileName = fileName
        self.date = date
    }
    public var isSigned: Bool { fileName != nil }
}

public struct ConditionReport: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var kind: InspectionKind
    public var address: String
    public var createdAt: Date
    public var updatedAt: Date
    public var rooms: [ReportRoom]
    public var questions: [ReportQuestion]

    public var tenantReceivedCopyOn: String
    public var workDates: [String: String]
    public var landlordPromise: String
    public var landlordPromiseBy: String
    public var waterLastChecked: String
    public var meterStart: String
    public var meterStartDate: String
    public var meterEnd: String
    public var meterEndDate: String
    public var furniture: String
    public var additionalComments: String

    public var startAgent: ReportSignature
    public var startTenant: ReportSignature
    public var endAgent: ReportSignature
    public var endTenant: ReportSignature
    public var promiseSignature: ReportSignature

    public var hasVideo: Bool
    public var videoSeconds: Double
    /// "claude" or "server" when the form was filled from the video, otherwise "none".
    public var analysis: String
    /// The ingoing report this outgoing inspection was started from.
    public var comparedWith: UUID?
    /// Bubbles on the walk-through video. Optional so reports saved before this existed still load.
    public var pins: [ReportPin]?
    /// Which room the camera was in from each moment of the video, in time order.
    public var roomSpans: [RoomSpan]?
    /// Who confirmed they may film inside this property, and when. Asked once per inspection.
    public var consent: FilmingConsent?
    /// Boxes drawn on the video with a label, such as "Damaged". Optional so older reports still load.
    public var areaNotes: [AreaNote]?
    /// What the agent said aloud while filming, by room.
    public var spokenNotes: [SpokenNote]?
    /// Ids of rows the analysis filled in but wasn't sure about.
    public var uncertainItems: [String]?
    /// When the agent asked to be reminded about the next inspection.
    public var reminderOn: Date?
    /// Set when the report is finalised. From then on it is read-only.
    public var finalisedAt: Date?
    /// SHA-256 of the report's contents when it was finalised, in hex.
    public var finalHash: String?
    /// Smoke alarms and meter readings. Optional so reports saved before this existed still load.
    public var checks: ReportChecks?
    /// The tenant's answers and name from "Hand to tenant to sign".
    public var tenantSign: TenantSignOffRecord?
    /// Why the video hasn't been read yet (no connection, or the service refused), while it is still
    /// waiting to be. Nil once it has been read or when nothing is waiting.
    public var analysisPending: String?
    /// True for a commercial condition or make-good report. Optional so older reports still load.
    public var commercial: Bool?
    /// Everything the form does not have a box for: rooms that don't apply, inventory, keys, more than
    /// one tenant, rows the video filled in, and so on. Optional so older reports still load.
    public var edge: ReportEdgeData?
    /// The routine report's areas and tenancy details, and the landlord's email for sending.
    /// Optional so older reports still load. See RoutineReport.swift.
    public var routine: RoutineData?
    /// The layout the areas came from and how each area was filmed. See CaptureGuidance.swift.
    public var capture: CaptureRecord?
    /// The appliance register: each appliance supplied, with its data plate, service tag and safety
    /// check sticker as read, and photos. Optional so older reports still load. See Appliances.swift.
    public var appliances: [ApplianceRecord]?
    /// Outgoing and periodic reports: the ingoing register this one is compared with, as it was.
    public var applianceBaseline: ApplianceBaseline?

    public var phase: ReportPhase { kind.phase }

    // Rooms marked "not applicable to this property" are left out of what is still to do.
    public var attentionCount: Int { applicableRooms.reduce(0) { $0 + $1.attentionCount(phase) } }
    public var itemCount: Int { applicableRooms.reduce(0) { $0 + $1.items.count } }
    public var checkedCount: Int { applicableRooms.reduce(0) { $0 + $1.items.filter { $0.state(phase).isChecked }.count } }
    public var photoCount: Int { rooms.reduce(0) { $0 + $1.loosePhotos.count + $1.items.reduce(0) { $0 + $1.photos.count } } }

    public var summary: String {
        let n = attentionCount
        return n == 0 ? "Nothing marked" : "\(n) item\(n == 1 ? "" : "s") to check"
    }

    public static let workDateKeys = [
        "Installation, repair or maintenance of smoke alarms",
        "Painting of premises (external)",
        "Painting of premises (internal)",
        "Flooring laid/replaced/cleaned",
    ]

    /// A blank Schedule 2 form.
    public init(kind: InspectionKind, address: String, id: UUID = UUID(), now: Date = Date()) {
        self.id = id
        self.kind = kind
        self.address = address
        self.createdAt = now
        self.updatedAt = now
        self.rooms = ConditionReport.rooms(for: kind).map { room in
            ReportRoom(name: room.0, items: room.1.map { ReportItem(name: $0) })
        }
        self.questions = ConditionReport.questions(for: kind)
        self.tenantReceivedCopyOn = ""
        self.workDates = [:]
        self.landlordPromise = ""
        self.landlordPromiseBy = ""
        self.waterLastChecked = ""
        self.meterStart = ""
        self.meterStartDate = ""
        self.meterEnd = ""
        self.meterEndDate = ""
        self.furniture = ""
        self.additionalComments = ""
        self.startAgent = ReportSignature()
        self.startTenant = ReportSignature()
        self.endAgent = ReportSignature()
        self.endTenant = ReportSignature()
        self.promiseSignature = ReportSignature()
        self.hasVideo = false
        self.videoSeconds = 0
        self.analysis = "none"
        self.comparedWith = nil
    }

    /// An outgoing report that keeps everything recorded at the start and leaves the END columns to fill.
    public static func outgoing(from ingoing: ConditionReport, id: UUID = UUID(), now: Date = Date()) -> ConditionReport {
        var r = ingoing
        r.id = id
        r.kind = .outgoing
        r.createdAt = now
        r.updatedAt = now
        r.comparedWith = ingoing.id
        r.hasVideo = false
        r.videoSeconds = 0
        r.analysis = "none"
        r.pins = nil
        r.roomSpans = nil
        r.areaNotes = nil
        r.spokenNotes = nil
        r.uncertainItems = nil
        r.reminderOn = nil
        r.finalisedAt = nil
        r.finalHash = nil
        r.tenantSign = nil
        r.checks = nil
        r.endAgent = ReportSignature()
        r.endTenant = ReportSignature()
        r.edge = ingoing.edgeCarriedToOutgoing
        r.capture = ingoing.captureCarriedOver
        // The register is what is seen at this inspection; the ingoing one is kept beside it to compare.
        r.appliances = nil
        r.applianceBaseline = ApplianceBaseline(of: ingoing, now: now)
        for i in r.rooms.indices {
            r.rooms[i].loosePhotos = r.rooms[i].loosePhotos.filter { $0.phase == .start }
            for j in r.rooms[i].items.indices {
                r.rooms[i].items[j].end = ItemState()
                r.rooms[i].items[j].photos = r.rooms[i].items[j].photos.filter { $0.phase == .start }
            }
        }
        return r
    }

    public func roomIndex(named name: String) -> Int? {
        let key = ConditionReport.normalise(name)
        return rooms.firstIndex { ConditionReport.normalise($0.name) == key }
            ?? rooms.firstIndex { ConditionReport.prefixMatch(ConditionReport.normalise($0.name), key) }
            // "Living room" is the report's "Lounge room", "Bed 2" its "Bedroom 2".
            ?? (key.isEmpty ? nil : matchRoom(named: name))
    }

    public func itemIndex(named name: String, inRoom r: Int) -> Int? {
        guard rooms.indices.contains(r) else { return nil }
        let key = ConditionReport.normalise(name)
        let items = rooms[r].items
        let found = items.firstIndex { ConditionReport.normalise($0.name) == key }
            ?? items.firstIndex { ConditionReport.normalise($0.name).contains(key) || key.contains(ConditionReport.normalise($0.name)) }
        if found == nil, isShortPeriodic {
            // A short periodic form has one row per room: anything seen in the room goes on it.
            return items.firstIndex { $0.name == ConditionReport.periodicRow }
        }
        return found
    }

    static func normalise(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    // MARK: The form

    static let standard = ["walls/picture hooks", "doors/doorway frames", "windows/screens/window safety devices",
                           "ceiling/light fittings", "blinds/curtains", "lights/power points", "skirting boards",
                           "floor coverings", "other"]

    static let wet = ["walls/tiles", "floor tiles/floor coverings", "doors/doorway frames",
                      "windows/screens/window safety devices", "ceiling/light fittings", "blinds/curtains",
                      "lights/power points"]

    public static let templateRooms: [(String, [String])] = [
        ("Entrance / hall", ["front door/screen door/security door", "walls/picture hooks", "doorway frames",
                             "windows/screens/window safety devices", "ceiling/light fittings", "blinds/curtains",
                             "lights/power points/door bell", "skirting boards", "floor coverings", "other"]),
        ("Lounge room", standard),
        ("Dining room", standard),
        ("Kitchen", ["walls/picture hooks", "doors/doorway frames", "windows/screens/window safety devices",
                     "ceiling/light fittings", "blinds/curtains", "lights/power points", "skirting boards", "floor coverings",
                     "cupboards/drawers", "bench tops/tiling", "sink/taps/disposal unit", "stove top/hot plates",
                     "oven/griller", "exhaust fan/range hood", "dishwasher", "other"]),
        ("Bedroom 1", ["walls/picture hooks", "built-in wardrobe/shelves"] + Array(standard.dropFirst())),
        ("Ensuite", wet + ["bath/taps", "shower/screen/taps", "wash basin/taps", "mirror/cabinet/vanity", "towel rails",
                           "toilet/cistern/seat", "toilet roll holder", "heating/exhaust fan/vent", "other"]),
        ("Bedroom 2", ["walls/picture hooks", "built-in wardrobe/shelves"] + Array(standard.dropFirst())),
        ("Bedroom 3", ["walls/picture hooks", "built-in wardrobe/shelves"] + Array(standard.dropFirst())),
        ("Bathroom", wet + ["bath/taps", "shower/screen/taps", "wash basin/taps", "mirror/cabinet/vanity", "towel rails",
                            "toilet/cistern/seat", "toilet roll holder", "heating/exhaust fan/vent", "other"]),
        ("Laundry", wet + ["washing machine/taps", "exhaust fan/vent", "washing tub", "dryer", "other"]),
        ("Security / safety", ["external door locks", "window locks", "keys/other security devices", "security/alarm system",
                               "smoke alarms", "electrical safety switch", "other"]),
        ("General", ["heating/air conditioning", "staircase/handrails", "external television antenna/tv points",
                     "balcony/porch/deck", "swimming pool", "swimming pool fence/gate", "gates/fences", "grounds/garden",
                     "garden hose/fittings", "watering system", "lawns/edges", "letter box/street number",
                     "water tanks/septic tanks", "garbage bins", "paving/driveways", "clothesline",
                     "garage/carport/storeroom", "garden shed", "hot water system", "gutters/downpipe", "other"]),
    ]

    public static let templateQuestions: [ReportQuestion] = {
        let ms = "Minimum standards", hi = "Health issues", sa = "Smoke alarms", os = "Other safety issues"
        let cf = "Communication facilities", wu = "Water usage charging and efficiency devices"
        return [
            ReportQuestion(id: "ms1", section: ms, text: "Are the premises structurally sound?"),
            ReportQuestion(id: "ms2a", section: ms, text: "Adequate natural or artificial lighting in each room (excluding storage rooms or garages)?"),
            ReportQuestion(id: "ms2b", section: ms, text: "Adequate ventilation?"),
            ReportQuestion(id: "ms2c", section: ms, text: "Adequate electricity or gas outlet sockets for lighting, heating and appliances?"),
            ReportQuestion(id: "ms2d", section: ms, text: "Adequate plumbing and drainage?"),
            ReportQuestion(id: "ms3a", section: ms, text: "Supplied with electricity?"),
            ReportQuestion(id: "ms3b", section: ms, text: "Supplied with gas?"),
            ReportQuestion(id: "ms3c", section: ms, text: "Connected to a water supply that can supply hot and cold water for drinking, ablution and cleaning?"),
            ReportQuestion(id: "ms4", section: ms, text: "Bathroom facilities, including toilet and washing facilities, that allow privacy for the user?"),
            ReportQuestion(id: "ms5", section: ms, text: "Does the tenant agree with all of the above?", forTenant: true, noteLabel: "If no, specify which items"),

            ReportQuestion(id: "hi-a", section: hi, text: "Are there any signs of mould and dampness?"),
            ReportQuestion(id: "hi-b", section: hi, text: "Are there any pests and vermin?"),
            ReportQuestion(id: "hi-c", section: hi, text: "Has any rubbish been left on the premises?"),
            ReportQuestion(id: "hi-d", section: hi, text: "Are the premises listed on the Loose-Fill Asbestos Insulation Register?"),

            ReportQuestion(id: "sa1", section: sa, text: "Have smoke alarms been installed in accordance with the Environmental Planning and Assessment Act 1979?"),
            ReportQuestion(id: "sa2", section: sa, text: "Have all the smoke alarms been checked and found to be in working order?", dateLabel: "Date last checked"),
            ReportQuestion(id: "sa3", section: sa, text: "Have the removable batteries in all the smoke alarms been replaced within the last 12 months, except for removable lithium batteries?", allowsNA: true, dateLabel: "Date batteries were last changed"),
            ReportQuestion(id: "sa4", section: sa, text: "Have the batteries in all the smoke alarms that have a removable lithium battery been replaced in the period specified by the manufacturer?", allowsNA: true, dateLabel: "Date batteries were last changed"),

            ReportQuestion(id: "os1", section: os, text: "Are there any visible signs of damaged appliances (if appliances are included as part of the tenancy)?"),
            ReportQuestion(id: "os2", section: os, text: "Are there any visible hazards relating to electricity (e.g. a loose or damaged outlet socket, loose wiring or sparking power points)?"),
            ReportQuestion(id: "os3", section: os, text: "Are there any visible hazards relating to gas (e.g. a loose or damaged gas outlet socket or an open-ended gas pipe or valve)?"),
            ReportQuestion(id: "os4", section: os, text: "Does the tenant agree with all of the above?", forTenant: true, noteLabel: "If no, specify which items"),

            ReportQuestion(id: "cf-a", section: cf, text: "A telephone line is connected to the residential premises"),
            ReportQuestion(id: "cf-b", section: cf, text: "An internet line is connected to the residential premises"),

            ReportQuestion(id: "wu1", section: wu, text: "Are the residential premises separately metered?"),
            ReportQuestion(id: "wu2a", section: wu, text: "All showerheads have a maximum flow rate of 9 litres per minute"),
            ReportQuestion(id: "wu2b", section: wu, text: "All toilets are dual flush toilets with a minimum 3 star WELS rating", allowsNA: true),
            ReportQuestion(id: "wu2c", section: wu, text: "All internal cold water taps and single mixer taps in kitchen sinks or bathroom hand basins have a maximum flow rate of 9 litres per minute"),
            ReportQuestion(id: "wu2d", section: wu, text: "The premises have been checked and any leaking taps or toilets have been fixed"),
        ]
    }()

    public static var questionSections: [String] { questionSections(for: .ingoing) }

    public static func questionSections(for kind: InspectionKind) -> [String] {
        var seen: [String] = []
        for q in questions(for: kind) where !seen.contains(q.section) { seen.append(q.section) }
        return seen
    }

    // MARK: Periodic (routine) inspections

    /// A routine visit checks that the home is being looked after and what needs fixing, not the
    /// condition of every item: one row per room (clean, undamaged, working, a note and photos),
    /// plus the outside. Ingoing and outgoing keep the full Schedule 2 form.
    public static let periodicRow = "room overall"

    public static let periodicRooms: [(String, [String])] = [
        ("Entrance / hall", [periodicRow]),
        ("Lounge room", [periodicRow]),
        ("Dining room", [periodicRow]),
        ("Kitchen", [periodicRow]),
        ("Bedroom 1", [periodicRow]),
        ("Ensuite", [periodicRow]),
        ("Bedroom 2", [periodicRow]),
        ("Bedroom 3", [periodicRow]),
        ("Bathroom", [periodicRow]),
        ("Laundry", [periodicRow]),
        ("Outside", ["grounds/garden/lawns", "swimming pool/pool fence/gate"]),
    ]

    public static let periodicQuestions: [ReportQuestion] = {
        let ri = "Routine inspection"
        return [
            ReportQuestion(id: "pr-leaks", section: ri, text: "Any water leaks, or signs of mould or damp?", noteLabel: "Where"),
            ReportQuestion(id: "pr-pests", section: ri, text: "Any signs of pests or vermin?", noteLabel: "Where"),
            ReportQuestion(id: "pr-damage", section: ri, text: "Any damage beyond fair wear and tear?", noteLabel: "What and where"),
            ReportQuestion(id: "pr-repairs", section: ri, text: "Any repairs or maintenance needed?", noteLabel: "What needs doing"),
            ReportQuestion(id: "pr-hazards", section: ri, text: "Any visible electrical, gas or other safety hazards?", noteLabel: "What and where"),
            ReportQuestion(id: "pr-grounds", section: ri, text: "Are the gardens, lawns and outside areas being kept up?", allowsNA: true),
            ReportQuestion(id: "pr-pool", section: ri, text: "Is the pool safety barrier secure, with the gate self-closing and self-latching?", allowsNA: true),
            ReportQuestion(id: "pr-terms", section: ri, text: "Any alterations, pets or occupants that weren't agreed to?", noteLabel: "What"),
            ReportQuestion(id: "pr-tenant", section: ri, text: "Has the tenant raised any problems or repair requests?", noteLabel: "What they raised"),
        ]
    }()

    public static func rooms(for kind: InspectionKind) -> [(String, [String])] {
        kind == .periodic ? periodicRooms : templateRooms
    }

    public static func questions(for kind: InspectionKind) -> [ReportQuestion] {
        kind == .periodic ? periodicQuestions : templateQuestions
    }

    /// True for a periodic report made with the short form (older periodic reports have the full one).
    public var isShortPeriodic: Bool {
        kind == .periodic && questions.contains { $0.id.hasPrefix("pr-") }
    }
}

// MARK: - What the analysis returns

/// One thing the analysis saw in the video. This is also the JSON the analysis server sends back.
public struct InspectionFinding: Codable, Equatable, Sendable {
    public var room: String
    public var item: String
    public var clean: Bool?
    public var undamaged: Bool?
    public var working: Bool?
    public var comment: String?
    /// Index of the key frame that shows it.
    public var frameIndex: Int?
    /// Where in that frame, as x, y, width, height from 0 to 1.
    public var box: [Double]?
    /// True when the item was visible but its condition wasn't clear.
    public var uncertain: Bool?
    /// The kinds of defect the AI named for the item (scratch, stain, ...), empty for "none visible".
    public var defects: [String]?
    /// Every still that shows the item, as key-frame indexes, best first.
    public var frames: [Int]?
    /// The AI said it was not confident: the row is flagged "check" for the inspector.
    public var lowConfidence: Bool?
    /// Where the item itself is in each still that shows it, as the AI boxed it.
    public var itemBoxes: [FrameBox]?
    /// How sure the row's photo is of the row's item: a `LabelVerdict` raw value. Nil when not checked.
    public var photoCheck: String?

    public init(room: String, item: String, clean: Bool? = nil, undamaged: Bool? = nil, working: Bool? = nil,
                comment: String? = nil, frameIndex: Int? = nil, box: [Double]? = nil, uncertain: Bool? = nil) {
        self.uncertain = uncertain
        self.room = room
        self.item = item
        self.clean = clean
        self.undamaged = undamaged
        self.working = working
        self.comment = comment
        self.frameIndex = frameIndex
        self.box = box
    }
}

extension ConditionReport {
    /// Writes findings into the half of the form this inspection covers. `photo` supplies the saved
    /// picture for a finding's key frame. Returns how many findings matched a row.
    @discardableResult
    /// With `keepFilled`, a row someone has already answered or commented on is left exactly as it is:
    /// used when the video is read later, after the agent may have started by hand.
    /// With `addFindings` too (another video read for the same inspection), a filled row still takes a
    /// problem the new footage found: its tick goes to N and the comment is added, marked to check.
    public mutating func apply(_ findings: [InspectionFinding], keepFilled: Bool = false, addFindings: Bool = false,
                               photo: (Int) -> ReportPhoto? = { _ in nil }) -> Int {
        func tri(_ b: Bool?) -> Tri? { b.map { $0 ? .yes : .no } }
        var matched = 0
        for f in findings {
            guard let r = roomIndex(named: f.room), let i = itemIndex(named: f.item, inRoom: r) else { continue }
            var s = rooms[r].items[i].state(phase)
            // "Not seen in video" from an earlier reading is a blank waiting for footage, not an answer.
            let placeholder = isNotSeenPlaceholder(rooms[r].items[i])
            if keepFilled, !placeholder, s.isChecked || !s.comment.trimmingCharacters(in: .whitespaces).isEmpty {
                guard addFindings, let added = ConditionReport.adding(f, to: s) else { continue }
                rooms[r].items[i].setState(added, phase)
                setUncertain(true, item: rooms[r].items[i].id)
                if let index = f.frameIndex, var p = photo(index), !rooms[r].items[i].photos.contains(where: { $0.fileName == p.fileName }) {
                    p.labelCheck = f.photoCheck
                    rooms[r].items[i].photos.append(p)
                }
                matched += 1
                continue
            }
            if placeholder {
                s.comment = ""
                setNotInspected(false, item: rooms[r].items[i].id)
            }
            matched += 1
            if isShortPeriodic {
                // Many things land on the one room row: a "No" is never undone by a later "Yes",
                // and every comment is kept.
                func merge(_ old: Tri, _ new: Tri?) -> Tri {
                    guard let new else { return old }
                    return old == .no ? .no : (new == .no ? .no : (old == .unset ? new : old))
                }
                s.clean = merge(s.clean, tri(f.clean))
                s.undamaged = merge(s.undamaged, tri(f.undamaged))
                s.working = merge(s.working, tri(f.working))
                if let c = f.comment, !c.isEmpty, !s.comment.contains(c) {
                    s.comment = s.comment.isEmpty ? c : s.comment + "; " + c
                }
            } else {
                if let v = tri(f.clean) { s.clean = v }
                if let v = tri(f.undamaged) { s.undamaged = v }
                if let v = tri(f.working) { s.working = v }
                if let c = f.comment, !c.isEmpty { s.comment = c }
            }
            rooms[r].items[i].setState(s, phase)
            setUncertain(f.uncertain == true, item: rooms[r].items[i].id)
            if let index = f.frameIndex, var p = photo(index), !rooms[r].items[i].photos.contains(where: { $0.fileName == p.fileName }) {
                p.labelCheck = f.photoCheck
                rooms[r].items[i].photos.append(p)
            }
        }
        return matched
    }
}

extension ConditionReport {
    /// A filled row with a problem from another video added: each tick the finding puts to N goes to N,
    /// and its comment is added to the row's. Nil when the finding names no problem the row lacks.
    public static func adding(_ f: InspectionFinding, to s: ItemState) -> ItemState? {
        var out = s
        if f.clean == false, s.clean != .no { out.clean = .no }
        if f.undamaged == false, s.undamaged != .no { out.undamaged = .no }
        if f.working == false, s.working != .no { out.working = .no }
        guard out != s else { return nil }
        var said = f.comment?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if said.isEmpty {
            let kinds = (f.defects ?? []).filter { DefectType(word: $0) != nil }.joined(separator: ", ")
            let named: String = kinds.prefix(1).uppercased() + String(kinds.dropFirst())
            said = kinds.isEmpty ? "Problem seen in the added video." : named + " seen in the added video."
        }
        if !s.comment.contains(said) {
            out.comment = s.comment.trimmingCharacters(in: .whitespaces).isEmpty ? said : s.comment + " " + said
        }
        return out
    }

    /// True when `now` is `before` with a problem added by `adding(_:to:)`: a tick turned to N and the
    /// comment carried on.
    public static func addsProblem(_ now: ItemState, to before: ItemState) -> Bool {
        let turned = (now.clean == .no && before.clean != .no) || (now.undamaged == .no && before.undamaged != .no)
            || (now.working == .no && before.working != .no)
        return turned && now.comment.count > before.comment.count && now.comment.hasPrefix(before.comment)
    }
}

// MARK: - Cues while filming

public enum InspectionCue: String, Sendable, Equatable {
    case none, lights, lens, slow, steady, damage, cupboards, ceilingFloor, wardrobe, wetArea, laundry

    public var text: String {
        switch self {
        case .none: return ""
        case .lights: return "Turn on the lights"
        case .lens: return "Clean your lens"
        case .slow: return "Walk slowly"
        case .steady: return "Hold steady"
        case .damage: return "Potential damage detected. Zoom in"
        case .cupboards: return "Open the cupboards and the oven"
        case .ceilingFloor: return "Point at the ceiling and the floor"
        case .wardrobe: return "Open the wardrobe"
        case .wetArea: return "Film the shower, toilet and vanity up close"
        case .laundry: return "Film the tub and the taps"
        }
    }

    /// A reminder about what to film in a particular kind of room, rather than about how to film.
    public var isRoomCue: Bool {
        switch self {
        case .cupboards, .ceilingFloor, .wardrobe, .wetArea, .laundry: return true
        default: return false
        }
    }
}

/// Which filming reminders fit the room the user is standing in.
public enum RoomCues {
    /// The kind of room a report room's name means, or nil if the name doesn't say.
    public static func kind(forRoomNamed name: String) -> RoomKind? {
        let n = name.lowercased()
        if n.contains("kitchen") { return .kitchen }
        if n.contains("bath") || n.contains("ensuite") || n.contains("toilet") || n.contains("wc") || n.contains("powder") { return .bathroom }
        if n.contains("laundry") { return .laundry }
        if n.contains("bed") { return .bedroom }
        if n.contains("lounge") || n.contains("living") || n.contains("family") { return .living }
        if n.contains("dining") { return .dining }
        return nil
    }

    /// The kind of room the things the scanner has just seen imply (RoomPlan's object names), or nil.
    public static func kind(fromSeen seen: Set<String>) -> RoomKind? {
        if !seen.isDisjoint(with: ["stove", "oven", "refrigerator", "dishwasher"]) { return .kitchen }
        if !seen.isDisjoint(with: ["toilet", "bathtub"]) { return .bathroom }
        if seen.contains("washerDryer") { return .laundry }
        if seen.contains("bed") { return .bedroom }
        if !seen.isDisjoint(with: ["sofa", "television", "fireplace"]) { return .living }
        return nil
    }

    /// The room reminders that fit, most useful first. Oven and cupboard reminders only where there is
    /// a kitchen; shower, toilet and vanity only in a wet area; the wardrobe only in a bedroom. With
    /// no room known, and nothing seen that says what room it is, there are none: only the general
    /// cues about light, speed and the lens are shown, and those come from the camera, not from here.
    public static func cues(for roomKind: RoomKind?, seen: Set<String> = []) -> [InspectionCue] {
        let room = roomKind ?? RoomCues.kind(fromSeen: seen)
        // Offices, shops and warehouses have no oven or wardrobe to open: only the general reminder.
        if UserDefaults.standard.string(forKey: PropertyType.defaultsKey) == PropertyType.commercial.rawValue {
            return room == nil ? [] : [.ceilingFloor]
        }
        switch room {
        case .kitchen?: return [.cupboards, .ceilingFloor]
        case .bathroom?, .ensuite?, .wc?: return [.wetArea, .ceilingFloor]
        case .laundry?: return [.laundry, .ceilingFloor]
        case .bedroom?, .wir?: return [.wardrobe, .ceilingFloor]
        case .living?, .dining?, .family?, .study?, .hallway?, .entry?: return [.ceilingFloor]
        default: return []
        }
    }
}

/// What the camera measured in the last half second.
public struct FrameReading: Sendable {
    /// Average brightness, 0 to 1.
    public var brightness: Double
    /// Variance of the Laplacian of the picture: low means soft or smeared.
    public var sharpness: Double
    /// Standard deviation of brightness, 0 to 1: low means flat or hazy.
    public var contrast: Double
    /// How fast the phone is turning, radians per second.
    public var rotation: Double
    /// How much the picture changed since the last reading, 0 to 1.
    public var change: Double
    public var possibleDamage: Bool
    public var room: String
    /// Seconds spent in this room so far.
    public var secondsInRoom: Double

    public init(brightness: Double, sharpness: Double, contrast: Double, rotation: Double, change: Double,
                possibleDamage: Bool = false, room: String = "", secondsInRoom: Double = 0) {
        self.brightness = brightness
        self.sharpness = sharpness
        self.contrast = contrast
        self.rotation = rotation
        self.change = change
        self.possibleDamage = possibleDamage
        self.room = room
        self.secondsInRoom = secondsInRoom
    }
}

/// Picks one cue at a time and holds it for at least three seconds.
public struct CuePicker: Sendable {
    public private(set) var current: InspectionCue = .none
    private var since: Double = -100
    private var promptedRooms: Set<String> = []
    public var minimumHold: Double = 3
    public var maximumShow: Double = 4
    private var quiet: InspectionCue = .none
    private var quietUntil: Double = -100

    public init() {}

    public static func wanted(_ r: FrameReading, alreadyPrompted: Set<String>) -> InspectionCue {
        if r.possibleDamage { return .damage }
        if r.brightness < 0.16 { return .lights }
        if r.rotation > 1.6 || r.change > 0.32 { return .slow }
        let steady = r.rotation < 0.35 && r.change < 0.08
        if steady && r.brightness > 0.25 && r.sharpness < 0.0006 && r.contrast < 0.13 { return .lens }
        if r.rotation > 0.9 { return .steady }
        if r.secondsInRoom > 4, !alreadyPrompted.contains(r.room) {
            // Only a reminder that fits this room. With no room known, nothing room-specific is said.
            return RoomCues.cues(for: RoomCues.kind(forRoomNamed: r.room)).first ?? .none
        }
        return .none
    }

    /// `time` is seconds since filming started.
    public mutating func update(_ r: FrameReading, time: Double) -> InspectionCue {
        var next = CuePicker.wanted(r, alreadyPrompted: promptedRooms)
        // No cue stays up for more than about four seconds: it goes, and the same one keeps quiet for a while.
        if current != .none, current != .damage, time - since >= maximumShow {
            quiet = current
            quietUntil = time + 8
            current = .none
            since = time
        }
        if next == quiet, time < quietUntil { next = .none }
        // Damage interrupts anything. Otherwise let the current cue have its three seconds.
        if next != current, next != .damage, current != .none, time - since < minimumHold { return current }
        if next != current {
            current = next
            since = time
            if next.isRoomCue { promptedRooms.insert(r.room) }
        }
        return current
    }
}
