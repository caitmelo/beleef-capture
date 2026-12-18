import Foundation

// Reads RoomPlan's CapturedStructure JSON (Apple's Codable export) and builds editable floors.
// Works from JSON rather than RoomPlan types, so a saved scan can be rebuilt at any time
// and this code can be tested off the phone.

public struct ScanSurface: Sendable {
    public enum Kind: String, Sendable { case wall, door, window, opening }
    public var kind: Kind
    public var center: Point2
    /// Unit vector along the surface's width, in plan space.
    public var axis: Point2
    public var width: Double
    public var height: Double
    /// Height of the surface's centre above the floor origin.
    public var centerY: Double
    public var story: Int
    /// A wall of glass: marked by the user during the scan, or put back under a glass door or big window.
    public var glass = false
    /// Which part of the scan this came from: 0 for the main part, or a piece fitted in afterwards.
    /// A big room is never made from walls of different parts.
    public var piece = 0
    /// RoomPlan's confidence in this surface: 0 low, 1 medium, 2 high. Nil when the file doesn't say.
    public var confidence: Int? = nil
    /// RoomPlan's identifier for it, when the file gives one.
    public var identifier: UUID? = nil
    /// What the user said it is during the scan ("Sliding door", "Window"), if they corrected it.
    public var userLabel: String? = nil
    /// One of the short straight pieces a curved wall is drawn with: never snapped square.
    public var curved = false
    /// A wall from a small stretch scanned on its own: kept, never joined into the rooms, and asked about.
    public var unsure = false
    /// Which stretch of the walk (one room scanner capture, `beleef.rawStretches`) this wall was scanned in, found by its
    /// RoomPlan identifier. Nil when the file keeps no raw stretches. Pieces of one wall split between two stretches are
    /// joined back into one wall (`StretchSeams`).
    public var stretch: Int? = nil

    public var a: Point2 { center - axis * (width / 2) }
    public var b: Point2 { center + axis * (width / 2) }
}

public struct ScanObject: Sendable {
    public var category: String
    public var center: Point2
    public var rotation: Double
    public var width: Double
    public var depth: Double
    public var story: Int
    /// Height of the object's middle in the scan's axes, when the scan file gives it.
    public var centerY: Double? = nil
    /// "down" for the top of a flight drawn on the upper level.
    public var tag: String? = nil
    /// RoomPlan's confidence in this object: 0 low, 1 medium, 2 high. Nil when the file doesn't say.
    public var confidence: Int? = nil
    /// Height of the object in metres, when the scan file gives it (a robe is full height, a chest is not).
    public var height: Double? = nil
    /// RoomPlan's identifier for it, when the file gives one.
    public var identifier: UUID? = nil
    /// What the user said it is during the scan ("Walk-in robe", "Linen", typed words), if they corrected it.
    public var userLabel: String? = nil
    /// RoomPlan's finer type, when the file gives one: a chair's ChairType ("swivel", "dining"), a storage
    /// unit's StorageType ("cabinet", "shelf").
    public var subtype: String? = nil
}

public struct ScanSectionMark: Sendable {
    public var label: String
    public var center: Point2
    public var story: Int
    public var centerY: Double? = nil
    /// The room's name as the user gave it during the scan ("Walk-in robe", "Sunroom"). Wins over every guess.
    public var userName: String? = nil
}

public struct ScanData: Sendable {
    public var surfaces: [ScanSurface] = []
    public var objects: [ScanObject] = []
    public var sections: [ScanSectionMark] = []
    /// Compass heading the phone faced when the scan started (RoomPlan's −Z).
    public var startHeading: Double?
    /// Stretches of the walk that lost their place and have their own axes. Fitted back when the plan is built.
    public var pieces: [ScanData] = []
    /// The level a loose piece was started on.
    public var pieceLevel = 0
    /// The floor the phone was on while this part was scanned, when the scan tracked floors. A part
    /// with a tracked floor is one level, and two parts on different floors are never one level.
    public var trackedLevel: Int?
    /// True when every floor change in the scan was confirmed by the user ("Start First floor? Yes").
    /// Then each part stays on its floor: the builder only asks about anything that looks wrong.
    public var levelsConfirmed = false
    /// Which set of axes this part was scanned in. Parts with the same number line up as they are;
    /// a different number means the camera lost its place in between.
    public var axes: Int?
    /// Compass heading of this part's −Z, when it has axes of its own.
    public var heading: Double?
    /// Balconies, decks and courtyards walked or tapped out during the scan.
    public var outdoor: [ScanOutdoor] = []
    public var stairPaths: [ScanStairPath] = []
    public var capture = ScanCaptureNotes()
    /// Floor heights found from the walls, lowest first. Filled in when the plan is built.
    public var floorHeights: [Double] = []
    /// What the LiDAR mesh saw of floors, ceilings and glass, if the scan kept it.
    public var meshGrid: MeshGrid?
    /// When each thing RoomPlan reported was first and last seen, in seconds into the scan video
    /// (`beleef.seenAt`: { identifier: [first, last] }), so a plan element can play the video at that moment.
    public var seenAt: [UUID: [Double]] = [:]
    /// Walls kept from a small stretch of their own (taken out of `surfaces` when the plan is built): drawn where
    /// they were scanned, on their own, and asked about.
    public var unsureWalls: [ScanSurface] = []
    /// Apple walls only (`ScanParser.parse(_:appleOnly:)`): each room capture (stretch) exactly as RoomPlan returned
    /// it, in the walk's own world coordinates, and the user's corrections to apply to them.
    public var rawStretches: [ScanRawStretch] = []
    public var corrections: [ScanCorrection] = []

    /// When the thing with this RoomPlan identifier was seen: seconds into the scan video, first and last.
    public func seen(_ id: UUID?) -> (first: Double, last: Double)? {
        guard let id, let v = seenAt[id], v.count == 2 else { return nil }
        return (v[0], v[1])
    }

    public var stories: [Int] { Array(Set(surfaces.filter { $0.kind == .wall }.map(\.story))).sorted() }
}

/// One room capture of the walk as RoomPlan returned it (`beleef.rawStretches`): the part of the walk it was in (a
/// new part starts when the camera lost its place) and the floor it was scanned on.
public struct ScanRawStretch: Sendable {
    public var part: Int
    public var level: Int
    public var data: ScanData
}

public enum ScanParser {
    /// Accepts either a bare CapturedStructure / CapturedRoom, or `{"structure": …, "beleef": …}`.
    /// `appleOnly`: the structures exactly as Apple's StructureBuilder joined them on the phone (the "Apple walls"
    /// plan, `PlanMode.appleWalls`): no stretch is rebuilt from the raw room captures, no stretch the phone kept as
    /// outside is added back, and the AI's answers never add a wall, door or window (the user's answers still apply).
    public static func parse(_ data: Data, appleOnly: Bool = false) -> ScanData? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let body = (root["structure"] as? [String: Any]) ?? root
        var scan = ScanData()
        if let meta = root["beleef"] as? [String: Any] {
            scan.startHeading = number(meta["cameraFacingHeadingDeg"])
            scan.meshGrid = MeshGrid(json: meta["meshGrid"])
            for (key, value) in meta["seenAt"] as? [String: Any] ?? [:] {
                let times = numbers(value)
                if let id = UUID(uuidString: key), times.count == 2 { scan.seenAt[id] = times }
            }
            scan.capture.stretches = (meta["stretches"] as? NSNumber)?.intValue
            scan.capture.frameBreaks = (meta["frameBreaks"] as? NSNumber)?.intValue
            scan.capture.thermalPauses = (meta["thermalPauses"] as? NSNumber)?.intValue
            scan.capture.relocalised = (meta["relocalised"] as? NSNumber)?.intValue
            scan.capture.levelEvents = meta["levelEvents"] as? [String]
            scan.trackedLevel = (meta["trackedLevel"] as? NSNumber)?.intValue
            scan.levelsConfirmed = (meta["levelsConfirmed"] as? NSNumber)?.boolValue ?? false
            scan.axes = (meta["axes"] as? NSNumber)?.intValue
            readExtras(meta, into: &scan)
            for item in meta["stairPaths"] as? [[String: Any]] ?? [] {
                let pts = points(item["points"])
                guard pts.count >= 2 else { continue }
                scan.stairPaths.append(ScanStairPath(points: pts, lowerStory: (item["fromLevel"] as? NSNumber)?.intValue ?? 0))
            }
        }
        read(body, into: &scan)
        // Stretches that lost their place come as structures of their own.
        for item in root["pieces"] as? [[String: Any]] ?? [] {
            guard let structure = item["structure"] as? [String: Any] else { continue }
            var piece = ScanData()
            read(structure, into: &piece)
            piece.pieceLevel = (item["level"] as? NSNumber)?.intValue ?? 0
            piece.trackedLevel = (item["trackedLevel"] as? NSNumber)?.intValue
            piece.axes = (item["axes"] as? NSNumber)?.intValue
            piece.heading = number(item["heading"])
            // What was marked while this piece was walked comes along in the piece's own axes.
            readExtras(item, into: &piece)
            for i in piece.outdoor.indices {
                piece.outdoor[i].floorY = nil
                piece.outdoor[i].story = 0
            }
            if piece.surfaces.contains(where: { $0.kind == .wall }) { scan.pieces.append(piece) }
        }
        // A stretch the phone kept "outside" that carries on the house's own walls is part of the house (93 Clarke St).
        var rawItems = (root["beleef"] as? [String: Any])?["rawStretches"] as? [[String: Any]]
        var insideNotes: [String] = []
        if !appleOnly, let meta = root["beleef"] as? [String: Any], let yard = meta["outdoorStretches"] as? [[String: Any]], !yard.isEmpty {
            let mine = Set(scan.surfaces.compactMap(\.identifier))
            var house = scan.surfaces
            var home: [String: Any] = [:]
            for item in rawItems ?? [] {
                guard let s = RawStretches.read([item]).first, !s.ids.isDisjoint(with: mine) else { continue }
                house += s.data.surfaces
                if home.isEmpty { home = ["part": item["part"] ?? 0, "level": item["level"] ?? 0] }
            }
            let inside = RawStretches.insideAfterAll(yard, house: house)
            for k in inside {
                guard let room = yard[k]["room"] as? [String: Any] else { continue }
                var data = ScanData()
                read(room, into: &data)
                scan.surfaces += data.surfaces
                scan.objects += data.objects
                scan.sections += data.sections
                if rawItems != nil {
                    var item = home
                    item["room"] = room
                    rawItems?.append(item)
                }
            }
            if !inside.isEmpty {
                insideNotes.append(inside.count == 1
                    ? "1 stretch the phone took for outside carries on the house's walls: kept in the plan"
                    : "\(inside.count) stretches the phone took for outside carry on the house's walls: kept in the plan")
            }
        }
        // A joined structure that disagrees with the raw stretches it came from is made again from them (8 Short St).
        if appleOnly {
            // Apple's joined structures as they are, and each room capture as RoomPlan returned it (AppleWalls uses the
            // captures, in their shared world coordinates, where Apple's join disagrees with them).
            for item in rawItems ?? [] {
                guard let room = item["room"] as? [String: Any] else { continue }
                var data = ScanData()
                read(room, into: &data)
                scan.rawStretches.append(ScanRawStretch(part: (item["part"] as? NSNumber)?.intValue ?? 0,
                                                        level: (item["level"] as? NSNumber)?.intValue ?? 0, data: data))
            }
        } else if let raw = rawItems {
            let notes = insideNotes + RawStretches.rejoin(&scan, raw: raw)
            if !notes.isEmpty { scan.capture.rejoined = notes }
            // Each wall knows the stretch it was scanned in, so a wall split between two stretches is joined back.
            RawStretches.tagStretches(&scan, raw: raw)
        } else if !insideNotes.isEmpty {
            scan.capture.rejoined = insideNotes
        }
        // What the user corrected during the scan (tapped labels, answered questions): applied before anything is built.
        if let meta = root["beleef"] as? [String: Any] {
            var list = ScanCorrections.list(fromNotes: meta)
            if appleOnly { list.removeAll { $0.isAI && $0.target == .surface } }
            ScanCorrections.applyAll(list, to: &scan)
            if appleOnly { scan.corrections = list }
        }
        return scan.surfaces.contains(where: { $0.kind == .wall }) ? scan : nil
    }

    /// Outdoor areas and glass the user marked, from the scan's own notes or from one of its pieces.
    static func readExtras(_ meta: [String: Any], into scan: inout ScanData) {
        for item in meta["outdoorAreas"] as? [[String: Any]] ?? [] {
            let pts = points(item["points"])
            guard pts.count >= 3 else { continue }
            scan.outdoor.append(ScanOutdoor(points: pts, story: (item["level"] as? NSNumber)?.intValue ?? 0,
                                            floorY: number(item["floorY"]), kind: item["kind"] as? String ?? "balcony"))
        }
        // Glass the user marked with two taps: the scanner can't see it, so it comes as a wall of its own.
        for item in meta["glassWalls"] as? [[String: Any]] ?? [] {
            let pts = points(item["points"])
            guard pts.count == 2, pts[0].distance(to: pts[1]) >= 0.3 else { continue }
            let floorY = number(item["floorY"]) ?? 0
            var glass = ScanSurface(kind: .wall, center: (pts[0] + pts[1]) / 2, axis: (pts[1] - pts[0]).normalized,
                                    width: pts[0].distance(to: pts[1]), height: 2.4, centerY: floorY + 1.2,
                                    story: (item["level"] as? NSNumber)?.intValue ?? 0)
            glass.glass = true
            scan.surfaces.append(glass)
        }
    }

    /// A list of [x, z] pairs.
    static func points(_ value: Any?) -> [Point2] {
        (value as? [Any] ?? []).compactMap { item in
            let n = numbers(item)
            return n.count >= 2 ? Point2(n[0], n[1]) : nil
        }
    }

    /// Reads one CapturedStructure (or CapturedRoom) body.
    static func read(_ body: [String: Any], into scan: inout ScanData) {
        // A CapturedStructure lists merged surfaces at the top level. Fall back to the
        // per-room lists for a single CapturedRoom or an older export.
        var sources: [[String: Any]] = [body]
        let topWalls = (body["walls"] as? [Any])?.count ?? 0
        if topWalls == 0, let rooms = body["rooms"] as? [[String: Any]] { sources = rooms }

        for src in sources {
            for (key, kind) in [("walls", ScanSurface.Kind.wall), ("doors", .door), ("windows", .window), ("openings", .opening)] {
                for item in src[key] as? [[String: Any]] ?? [] {
                    guard let s = surface(item, kind: kind) else { continue }
                    // A curved wall becomes a run of short straight ones; it is never dropped.
                    if kind == .wall, let t = transform(item["transform"]),
                       let pieces = ScanCurve.pieces(of: s, item: item, transform: t) {
                        scan.surfaces.append(contentsOf: pieces)
                    } else {
                        scan.surfaces.append(s)
                    }
                }
            }
            for item in src["objects"] as? [[String: Any]] ?? [] {
                guard let t = transform(item["transform"]) else { continue }
                let dims = numbers(item["dimensions"])
                scan.objects.append(ScanObject(
                    category: category(item["category"]),
                    center: Point2(t[12], t[14]),
                    rotation: atan2(t[2], t[0]),
                    width: dims.count > 0 ? dims[0] : 0.6,
                    depth: dims.count > 2 ? dims[2] : 0.6,
                    story: Int(number(item["story"]) ?? 0),
                    centerY: t[13],
                    confidence: ScanDoubles.confidence(item["confidence"]),
                    height: dims.count > 1 ? dims[1] : nil,
                    identifier: (item["identifier"] as? String).flatMap(UUID.init(uuidString:)),
                    subtype: Self.subtype(item["attributes"])
                ))
            }
            for item in src["sections"] as? [[String: Any]] ?? [] {
                let c = numbers(item["center"])
                guard c.count >= 3, let label = item["label"] as? String else { continue }
                scan.sections.append(ScanSectionMark(label: label, center: Point2(c[0], c[2]), story: Int(number(item["story"]) ?? 0), centerY: c[1]))
            }
        }
    }

    /// A chair's or storage unit's type from RoomPlan's attributes, if the file has one.
    static func subtype(_ value: Any?) -> String? {
        guard let a = value as? [String: Any] else { return nil }
        for key in ["ChairType", "StorageType", "TableType", "SofaType"] {
            if let t = a[key] as? String, !t.isEmpty, t != "unidentified" { return t }
        }
        return nil
    }

    static func surface(_ item: [String: Any], kind: ScanSurface.Kind) -> ScanSurface? {
        guard let t = transform(item["transform"]) else { return nil }
        let dims = numbers(item["dimensions"])
        guard dims.count >= 2, dims[0] > 0.01 else { return nil }
        let axis = Point2(t[0], t[2])
        guard axis.length > 1e-6 else { return nil }
        var s = ScanSurface(
            kind: kind,
            center: Point2(t[12], t[14]),
            axis: axis.normalized,
            width: dims[0],
            height: dims[1],
            centerY: t[13],
            story: Int(number(item["story"]) ?? 0)
        )
        s.confidence = ScanDoubles.confidence(item["confidence"])
        s.identifier = (item["identifier"] as? String).flatMap(UUID.init(uuidString:))
        return s
    }

    /// 4×4 transform, column-major, as RoomPlan encodes simd_float4x4.
    static func transform(_ value: Any?) -> [Double]? {
        let n = numbers(value)
        if n.count >= 16 { return n }
        // Some encoders write four columns of four.
        if let cols = value as? [[Any]], cols.count == 4 {
            let flat = cols.flatMap { $0.compactMap { ($0 as? NSNumber)?.doubleValue } }
            return flat.count == 16 ? flat : nil
        }
        return nil
    }

    static func numbers(_ value: Any?) -> [Double] {
        (value as? [Any])?.compactMap { ($0 as? NSNumber)?.doubleValue } ?? []
    }

    static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

    /// RoomPlan writes categories either as "sofa" or as {"door": {"isOpen": false}}.
    static func category(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let d = value as? [String: Any], let k = d.keys.first { return k }
        return "object"
    }
}

public enum PlanBuilder {
    public struct Options: Sendable {
        /// Wall ends closer than this are treated as the same corner.
        public var cornerTolerance = 0.25
        /// A wall end this close to another wall's side joins it (a T junction).
        public var junctionTolerance = 0.2
        /// Turn the plan so the main walls run square to the page. Lengths are unchanged.
        public var squareToPage = true
        /// Wall ends that stop this short of meeting another wall are joined to it.
        public var gapReach = 1.2
        /// Gaps in a straight run of wall up to this wide become open doorways, so the room closes.
        public var doorwayBridge = 1.8
        /// Put fixtures (toilet, bath, sink, stove…) on the plan.
        public var includeFixtures = true
        /// Put furniture (beds, sofas, tables, desks…) on the plan. Shown or hidden later with a toggle.
        public var includeFurniture = true
        public init() {}
    }

    public struct Result: Sendable {
        public var floors: [Floor]
        /// Compass bearing of "up the page" after squaring, if the scan had a heading.
        public var planUpBearing: Double?
        /// How a point in the scan's coordinates lands on these floors.
        public var transform = PlanTransform()
        /// Parts of the scan that could not be fitted to the rest, each as a floor of its own with
        /// the level it belongs on. The user lines these up by hand; they are never laid over the plan.
        public var loosePieces: [LoosePiece] = []
        public var diagnostic = ScanDiagnostic()
        /// The mesh grid from the scan and each floor's height in the scan's axes, for the inside/outside pass.
        public var meshGrid: MeshGrid?
        public var floorYs: [Int: Double] = [:]
        /// Rooms the user named during the scan, on the built plan. Put back after the automatic passes.
        public var userRooms: [UserRoomName] = []
        /// Walls kept from a small stretch of their own, on the plan: asked about once the plan is finished.
        public var unsureWalls: [UnsureWall] = []
        /// Apple walls only (`AppleWalls`): how a point in the scan's coordinates lands on each level, by level number,
        /// for a level drawn from a part of the scan in axes of its own. Levels not listed use `transform`.
        public var levelTransforms: [Int: PlanTransform] = [:]

        /// Runs the inside/outside pass on a finished floor of this scan (after the plan is completed).
        /// Does nothing without a mesh grid or when the floor has had its pass.
        @discardableResult
        public func applyMesh(to floor: inout Floor) -> MeshGridPass.Outcome {
            guard let grid = meshGrid, let y = floorYs[floor.level], let level = grid.level(nearFloorY: y) else { return MeshGridPass.Outcome() }
            let lowest = floorYs.values.min() ?? y
            return MeshGridPass.apply(to: &floor, grid: grid, level: level, transform: transform, upper: y > lowest + 1.5)
        }
    }

    public static func build(_ input: ScanData, options: Options = Options()) -> Result {
        var scan = input
        var diag = ScanDiagnostic()
        diag.stretches = scan.capture.stretches
        diag.frameBreaks = scan.capture.frameBreaks
        diag.thermalPauses = scan.capture.thermalPauses
        diag.wallsIn = scan.surfaces.filter { $0.kind == .wall }.count
            + scan.pieces.reduce(0) { $0 + $1.surfaces.filter { $0.kind == .wall }.count }

        // Walls go on the level whose floor they stand on, so a stair void can't mix the levels up.
        // A part scanned on one tracked floor is that floor, whatever its heights say: after the
        // camera loses its place the heights start again and can't be compared.
        diag.levelMoves = settleLevels(&scan)

        // A stretch that lost its place is fitted back by the walls it shares with the rest. If it
        // shares too little to be sure, it is kept apart for the user to line up, never laid on top.
        var loose: [ScanData] = []
        var fitted = 0
        var notes: [String] = []
        // Rooms of one part lying over each other at different heights are two floors, never one.
        let stacked = LevelHeights.splitStacked(&scan)
        if stacked > 0 { notes.append("\(stacked) level\(stacked == 1 ? "" : "s") split off: rooms lay over each other at different heights") }
        let tracked = scan.trackedLevel != nil
        let pieces = scan.pieces
        scan.pieces = []
        // Parts scanned in the same axes move together: what places one places them all.
        var fits: [Int: StretchAligner.Fit] = [:]
        func merge(_ piece: ScanData) {
            scan.surfaces += piece.surfaces
            scan.objects += piece.objects
            scan.sections += piece.sections
            // Balconies and decks walked during this piece land with it.
            scan.outdoor += piece.outdoor
            scan.stairPaths += piece.stairPaths
        }
        let confirmed = scan.levelsConfirmed
        for (number, original) in pieces.enumerated() {
            var piece = original
            // Set when the piece shares the plan's axes but came out turned against it.
            var sameAxesTurned: Double?
            piece.levelsConfirmed = confirmed
            if piece.trackedLevel != nil {
                settleLevels(&piece)
            } else {
                regroupStories(&piece)
                let lift = (scan.stories.first ?? 0) + piece.pieceLevel - (piece.stories.first ?? 0)
                for i in piece.surfaces.indices { piece.surfaces[i].story += lift }
                for i in piece.objects.indices { piece.objects[i].story += lift }
                for i in piece.sections.indices { piece.sections[i].story += lift }
            }
            for i in piece.outdoor.indices { piece.outdoor[i].story = piece.stories.first ?? 0 }
            if LevelHeights.splitStacked(&piece) > 0 { notes.append("Part split by height: rooms lay over each other") }
            // Same axes as the main part: it is already in place. Heights in one set of axes can be
            // compared, so a part the tracker put on the wrong floor goes to the floor its walls stand on.
            if let mine = piece.axes, let main = scan.axes, mine == main {
                // Floors the user confirmed are kept; otherwise walls go to the floor they stand on.
                if !confirmed, let note = LevelHeights.relevel(&piece, against: scan) { notes.append(note) }
                // Same axes on paper, but turned against the walls already there: the camera drifted.
                // It is fitted like any other piece, never laid over the plan at an angle.
                let turned = turnedAgainst(piece, scan)
                if turned <= 5 {
                    // Same axes and square, but slid when the camera found its place again (after a tracking
                    // loss or at the top of the stairs): its walls cut through the walls already there. It is
                    // fitted by the walls it shares, when that crosses fewer walls than where it was scanned.
                    if let refit = refitShifted(piece, onto: scan) {
                        merge(refit.piece)
                        notes.append(refit.note)
                        continue
                    }
                    merge(piece)
                    continue
                }
                notes.append(String(format: "Part in the same axes turned %.0f° against the plan: fitted, not merged", turned))
                sameAxesTurned = turned
            }
            if let mine = piece.axes, let known = fits[mine] {
                StretchAligner.apply(known, to: &piece)
                merge(piece)
                continue
            }
            // Each piece is squared to its own walls before it is fitted, so it fits as a whole.
            let ownWalls = piece.surfaces.filter { $0.kind == .wall }
            if ownWalls.count >= 2 {
                piece.surfaces = snapToAxes(piece.surfaces, dominant: dominantAngle(ownWalls)).surfaces
            }
            for i in piece.surfaces.indices { piece.surfaces[i].piece = number + 1 }
            let levels = Set(piece.stories)
            var base = scan.surfaces.filter { levels.contains($0.story) }
            let sameFloorSeen = base.filter({ $0.kind == .wall }).count >= 2
            if !sameFloorSeen {
                if tracked {
                    // A floor of its own, scanned after the camera lost its place: there are no shared
                    // walls to fit by, so it is squared and set over the floor below.
                    let placed = LevelSeparation.place(piece, over: scan, baseHeading: scan.startHeading, pieceHeading: piece.heading)
                    StretchAligner.apply(placed.fit, to: &piece)
                    if let mine = piece.axes { fits[mine] = placed.fit }
                    merge(piece)
                    let floorName = levels.sorted().map(String.init).joined(separator: ", ")
                    notes.append("Level \(floorName) placed over the plan by \(placed.by)")
                    if placed.by == "centre" { diag.levelsUnsure = (diag.levelsUnsure ?? 0) + 1 }
                    continue
                }
                base = scan.surfaces
            }
            if let fit = StretchAligner.fit(piece: piece.surfaces, onto: base) {
                StretchAligner.apply(fit, to: &piece)
                if let mine = piece.axes { fits[mine] = fit }
                merge(piece)
                fitted += 1
                notes.append(String(format: "Piece fitted: turned %.0f°, %.1f m of wall matched", fit.angle * 180 / Double.pi, fit.matched))
            } else if let turned = sameAxesTurned, turned <= PlanQuality.pieceSnapDegrees {
                // In the plan's own axes it is nearly in place: squared where it stands, never left at an angle.
                squareInPlace(&piece, onto: base)
                merge(piece)
                notes.append(String(format: "Part turned %.0f° squared where it was scanned", turned))
            } else {
                loose.append(piece)
                notes.append("Piece left loose: too little shared wall to place it")
            }
        }
        // The safety net, whatever the scan said about itself: two sets of walls on one level, turned
        // against each other and lying over each other, are two floors.
        // With confirmed floors nothing is moved: a floor with hardly any wall is only asked about.
        let thinAsk = confirmed ? ThinLevels.thinStories(scan) : [:]
        let thin = confirmed ? 0 : ThinLevels.absorb(&scan)
        if thin > 0 { notes.append("\(thin) level\(thin == 1 ? "" : "s") with almost no wall joined to the nearest floor") }
        let split = confirmed ? 0 : LevelSeparation.splitTurnedLevels(&scan)
        if split > 0 {
            notes.append("\(split) level\(split == 1 ? "" : "s") separated: walls at two angles lay over each other")
            diag.levelsSplit = split
        }
        // Every level square to the same directions, each turned about its own middle.
        let squaredLevels = LevelSeparation.squareLevelsTogether(&scan)
        if squaredLevels > 0 { notes.append("\(squaredLevels) level\(squaredLevels == 1 ? "" : "s") turned square with the rest") }
        diag.piecesAligned = fitted
        diag.piecesLoose = loose.count

        // Walls kept from a small stretch scanned on its own stay where they were scanned, out of the rooms.
        scan.unsureWalls += scan.surfaces.filter(\.unsure)
        scan.surfaces.removeAll(where: \.unsure)

        // The same room walked twice (out to the yard and back in, or a second pass) gives the same
        // table, door and wall twice: each is kept once. Low-confidence walls standing alone go.
        notes += ScanDoubles.clean(&scan)

        // Walls within a few degrees of the house's two directions are put exactly on them.
        let allWalls = scan.surfaces.filter { $0.kind == .wall }
        let dominant = dominantAngle(allWalls)
        let squared = snapToAxes(scan.surfaces, dominant: dominant)
        scan.surfaces = squared.surfaces
        diag.snapped = squared.snapped
        addStairs(to: &scan)

        var result = assemble(scan, options: options)
        for (thinStory, target) in thinAsk {
            guard let i = result.floors.firstIndex(where: { $0.level == thinStory }),
                  let other = result.floors.first(where: { $0.level == target }) else { continue }
            var list = result.floors[i].checks ?? []
            list.append(PlanCheck(kind: "level", text: "Very little was scanned on this floor. Combine it with \(other.name)?", roomID: other.id))
            result.floors[i].checks = list
        }
        for piece in loose {
            var alone = piece
            alone.pieces = []
            let built = build(alone, options: options)
            for floor in built.floors where !floor.walls.isEmpty {
                result.loosePieces.append(LoosePiece(floor: floor, level: floor.level))
            }
        }
        diag.wallsOut = result.floors.reduce(0) { $0 + $1.walls.count }
        diag.levels = result.floors.count
        diag.rooms = result.floors.reduce(0) { $0 + $1.rooms.count }
        diag.outdoorAreas = scan.outdoor.count
        notes += scan.capture.rejoined ?? []
        if let events = scan.capture.levelEvents, !events.isEmpty {
            notes.append("Floor tracker: " + events.suffix(40).joined(separator: "; "))
        } else if scan.capture.stretches != nil {
            notes.append("Floor tracker: no record (scan made before this build)")
        }
        // Each built-in, with where it came from or why it was left off, so a false one can be traced.
        notes += result.diagnostic.notes ?? []
        diag.notes = notes.isEmpty ? nil : notes
        result.diagnostic = diag
        return result
    }

    /// Decides the levels inside one part of a scan. With a tracked floor the part is that floor,
    /// unless its own heights plainly show more than one (a floor change the tracker missed). Without
    /// one, heights decide as before. Returns how many walls changed level.
    @discardableResult
    static func settleLevels(_ scan: inout ScanData) -> Int {
        guard let floor = scan.trackedLevel else { return regroupStories(&scan) }
        let before = scan.surfaces.map(\.story)
        if scan.levelsConfirmed {
            // The user said which floor this part is: it is that floor, a sunken room and all.
            let outdoor = scan.outdoor
            LevelSeparation.force(&scan, onto: floor)
            scan.outdoor = outdoor
            var changed = 0
            for i in scan.surfaces.indices where scan.surfaces[i].kind == .wall && scan.surfaces[i].story != before[i] { changed += 1 }
            return changed
        }
        regroupStories(&scan)
        if scan.floorHeights.count >= 2 {
            // Heights in one set of axes can be trusted: keep them, counted up from the tracked floor.
            let first = scan.stories.first ?? 0
            let lift = floor - first
            for i in scan.surfaces.indices { scan.surfaces[i].story += lift }
            for i in scan.objects.indices { scan.objects[i].story += lift }
            for i in scan.sections.indices { scan.sections[i].story += lift }
        } else {
            let outdoor = scan.outdoor
            LevelSeparation.force(&scan, onto: floor)
            scan.outdoor = outdoor
        }
        var moved = 0
        for i in scan.surfaces.indices where scan.surfaces[i].kind == .wall && scan.surfaces[i].story != before[i] { moved += 1 }
        return moved
    }

    /// Stairs are drawn on both levels they join: going up on the lower one, coming down on the upper
    /// one. A flight the user walked with "Going upstairs" is added when the scanner did not report it.
    /// Rooms a flight of stairs is never drawn inside.
    static let noStairsKinds: Set<RoomKind> = [.bedroom, .wir, .ensuite, .bathroom, .wc, .laundry]

    /// The small room (under 4 m², or a cupboard, robe or laundry) that "stairs" with a shelf's footprint stand
    /// in, or across the doorway of (a door or opening in its walls within 0.6 m of the box). Nil when they are stairs.
    static func shelvesRoom(for o: ScanObject, in floor: Floor) -> Room? {
        guard StairShelves.shelfFootprint(width: o.width, depth: o.depth) else { return nil }
        func small(_ r: Room) -> Bool {
            let a = floor.area(of: r)
            guard a > 0, !r.isSection, !r.isVoid, [.other, .storage, .wir, .laundry, .stairs].contains(r.kind) else { return false }
            return StairShelves.isShelving(width: o.width, depth: o.depth, roomArea: a, smallKind: [.storage, .wir, .laundry].contains(r.kind))
        }
        if let r = floor.room(containing: o.center), small(r) { return r }
        return doorwayRoom(for: o, in: floor, small: small)
    }

    /// The small room whose door or opening the box stands across: within 0.6 m of the box's footprint.
    private static func doorwayRoom(for o: ScanObject, in floor: Floor, small: (Room) -> Bool) -> Room? {
        let ax = Point2(cos(o.rotation), sin(o.rotation)), ay = Point2(-sin(o.rotation), cos(o.rotation))
        func gap(_ p: Point2) -> Double {
            let d = p - o.center
            return hypot(max(abs(d.dot(ax)) - o.width / 2, 0), max(abs(d.dot(ay)) - o.depth / 2, 0))
        }
        var best: (room: Room, gap: Double)?
        for r in floor.rooms where small(r) {
            let mine = Set(floor.walls(of: r).map(\.id))
            for op in floor.openings where op.kind != .window && mine.contains(op.wallID) {
                guard let at = FaithfulGuard.position(of: op, in: floor) else { continue }
                let g = gap(at)
                if g < 0.6, g < (best?.gap ?? .infinity) { best = (r, g) }
            }
        }
        return best?.room
    }

    /// Whether the walk went up or down stairs at this box: the traced walk up the stairs passes within 1.5 m of
    /// it, or a one-level scan whose floor tracker saw a real change of level (where is not known, so anywhere).
    /// A scan made before the floor tracker kept a record might have, so it counts as climbed.
    static func climbedThere(_ o: ScanObject, scan: ScanData) -> Bool {
        guard let events = scan.capture.levelEvents else { return true }
        let reach = 1.5 + max(o.width, o.depth) / 2
        for path in scan.stairPaths {
            let pts = path.points
            if pts.count == 1, pts[0].distance(to: o.center) <= reach { return true }
            for k in pts.indices.dropFirst() where Geometry.distance(from: o.center, toSegment: pts[k - 1], pts[k]) <= reach {
                return true
            }
        }
        if scan.stories.count <= 1 { return StairShelves.changedLevel(events) }
        return false
    }

    /// "Stairs" that are shelving, in any room (1178 Forest Rd's butler's pantry, a garage, a linen press):
    /// shallow and tall (StairShelves.isTallShelving), where the walk never went up or down. They get the
    /// shelves category before flights are joined or copied to the level above, so neither level draws them as
    /// stairs and no room is named Stairs for them. What the user said a box is always wins. A home of two or
    /// more levels has a flight somewhere: when none would be left and the walk up was not traced, the tallest
    /// box stays stairs. Returns how many were marked.
    @discardableResult
    static func markTallShelves(_ scan: inout ScanData) -> Int {
        let candidates = scan.objects.indices.filter { i in
            let o = scan.objects[i]
            return o.category == "stairs" && o.tag == nil && o.userLabel == nil
                && StairShelves.isTallShelving(width: o.width, depth: o.depth, height: o.height)
                && !climbedThere(o, scan: scan)
        }
        guard !candidates.isEmpty else { return 0 }
        var marked = candidates
        let othersLeft = scan.objects.indices.contains { i in scan.objects[i].category == "stairs" && !candidates.contains(i) }
        if scan.stories.count > 1, scan.stairPaths.isEmpty, !othersLeft,
           let keep = candidates.max(by: { (scan.objects[$0].height ?? 0) < (scan.objects[$1].height ?? 0) }) {
            marked.removeAll { $0 == keep }
        }
        for i in marked { scan.objects[i].category = StairShelves.shelvesCategory }
        return marked.count
    }

    /// What shelving read as stairs is drawn as, from the room it stands in: a pantry in a kitchen, a butler's
    /// pantry or an unnamed room (linen on an upper level); otherwise the room's own built-in (a store in a
    /// garage, a robe in a bedroom).
    static func shelvesSymbol(inRoomOf kind: RoomKind?, upstairs: Bool) -> String {
        switch kind {
        case .kitchen?, .dining?: return "pantry.builtin"
        case nil, .other?, .stairs?, .storage?, .hallway?: return upstairs ? "linen.builtin" : (kind == .hallway ? "cabinet.fill" : "pantry.builtin")
        default: return FixtureSymbols.builtIn(inRoomOf: kind)
        }
    }

    static func addStairs(to scan: inout ScanData) {
        // Shelves RoomPlan read as stairs are taken out of the stairs first.
        markTallShelves(&scan)
        let stories = scan.stories
        // One flight RoomPlan reported as two boxes end to end is one flight, with one arrow.
        StairPieces.join(&scan.objects)
        // A flight whose top is at its level's floor runs down from that level: drawn "DN" there, and drawn
        // going up on the level below when nothing is there yet.
        for i in scan.objects.indices where scan.objects[i].category == "stairs" && scan.objects[i].tag == nil {
            let story = scan.objects[i].story
            let bottoms = scan.surfaces.filter { $0.kind == .wall && $0.story == story }.map { $0.centerY - $0.height / 2 }.sorted()
            guard !bottoms.isEmpty else { continue }
            let floorY = bottoms[bottoms.count / 2]
            guard StairPieces.goesDown(scan.objects[i], floorY: floorY) else { continue }
            scan.objects[i].tag = StairPieces.seenDown
            let o = scan.objects[i]
            let below = scan.objects.contains { $0.category == "stairs" && $0.story == story - 1 && $0.center.distance(to: o.center) < 1.5 }
            if stories.contains(story - 1), !below {
                var foot = o
                foot.story = story - 1
                foot.tag = "up"
                foot.centerY = nil
                scan.objects.append(foot)
            }
        }
        // A flight with a shorter box at one end (the winders where it turns): one turning flight, its arrow
        // climbing round the turn. A single flight the walk went up gets its arrow from the walk.
        StairPieces.turning(&scan.objects, paths: scan.stairPaths)
        for path in scan.stairPaths {
            guard let first = path.points.first, let last = path.points.last else { continue }
            let run = last - first
            guard run.length >= 0.8 else { continue }
            let mid = (first + last) / 2
            let lower = stories.contains(path.lowerStory) ? path.lowerStory : (stories.first ?? 0)
            let seen = scan.objects.contains { $0.category == "stairs" && $0.story == lower && $0.center.distance(to: mid) < 2.0 }
            if seen { continue }
            // The walk up the stairs says what shape they are: straight, an L, a U or a spiral.
            let shape = StairShape.classify(path.points)
            if shape.kind == .spiral, let box = StairShape.footprint(path.points) {
                var spiral = ScanObject(category: "stairs", center: box.center, rotation: 0,
                                        width: min(3, max(1.4, box.side + 0.6)), depth: min(3, max(1.4, box.side + 0.6)), story: lower)
                spiral.tag = "spiral"
                scan.objects.append(spiral)
                if stories.contains(lower + 1) {
                    var top = spiral
                    top.story = lower + 1
                    scan.objects.append(top)
                }
                continue
            }
            if shape.legs.count >= 2 {
                for (n, leg) in shape.legs.enumerated() {
                    // Each run of treads is its own flight; only the first is repeated on the level above.
                    var flight = ScanObject(category: "stairs", center: leg.center, rotation: atan2(leg.direction.x, -leg.direction.y),
                                            width: 1.0, depth: max(1.0, leg.length), story: lower)
                    if n > 0 { flight.tag = "run" }
                    scan.objects.append(flight)
                    // The landing where the stairs turn (C2), at the top of every run but the last.
                    if n + 1 < shape.legs.count {
                        let top = leg.center + leg.direction * (max(1.0, leg.length) / 2 + 0.5)
                        scan.objects.append(ScanObject(category: "landing", center: top, rotation: atan2(leg.direction.x, -leg.direction.y),
                                                       width: 1.0, depth: 1.0, story: lower))
                    }
                }
                continue
            }
            let d = run.normalized
            // The flight's long side runs along the walk; its width is across it.
            scan.objects.append(ScanObject(category: "stairs", center: mid, rotation: atan2(d.x, -d.y),
                                           width: 1.0, depth: max(1.5, run.length), story: lower))
        }
        let flights = scan.objects.filter { $0.category == "stairs" && $0.tag == nil }
        for flight in flights where stories.contains(flight.story + 1) {
            let above = scan.objects.contains {
                $0.category == "stairs" && $0.story == flight.story + 1 && $0.center.distance(to: flight.center) < 1.5
            }
            if above { continue }
            var top = flight
            top.story = flight.story + 1
            top.tag = "down"
            top.centerY = nil
            scan.objects.append(top)
        }
        // The turn at the top of a flight reaches the level above too.
        for turn in scan.objects where turn.category == "stairs" && turn.tag == StairPieces.turnTag && stories.contains(turn.story + 1) {
            var top = turn
            top.story = turn.story + 1
            top.tag = StairPieces.turnTopTag
            top.centerY = nil
            scan.objects.append(top)
        }
    }

    /// How many walls of `piece` cut through walls of `base` on the same level.
    static func crossings(_ piece: [ScanSurface], _ base: [ScanSurface]) -> Int {
        var n = 0
        for p in piece where p.kind == .wall {
            for b in base where b.kind == .wall && b.story == p.story && StretchAligner.crosses(p, b) { n += 1 }
        }
        return n
    }

    /// A part in the plan's axes whose walls cut through two or more of the walls already there, moved to where
    /// its shared walls fit, when that cuts through fewer. Nil when it is fine where it is or can't be placed surely.
    static func refitShifted(_ piece: ScanData, onto scan: ScanData) -> (piece: ScanData, note: String)? {
        let levels = Set(piece.stories)
        let base = scan.surfaces.filter { levels.contains($0.story) }
        let before = crossings(piece.surfaces, base)
        guard before >= 2, let fit = StretchAligner.fit(piece: piece.surfaces, onto: base) else { return nil }
        var moved = piece
        StretchAligner.apply(fit, to: &moved)
        let after = crossings(moved.surfaces, base)
        guard after < before else { return nil }
        let note = String(format: "Part that slid when the camera found its place again fitted back: moved %.1f m, turned %.0f°, %d crossing walls fewer",
                          fit.shift.length, fit.angle * 180 / Double.pi, before - after)
        return (moved, note)
    }

    /// Turns a piece about the middle of its walls so its walls run square with `base`'s.
    static func squareInPlace(_ piece: inout ScanData, onto base: [ScanSurface]) {
        let mine = piece.surfaces.filter { $0.kind == .wall }
        let theirs = base.filter { $0.kind == .wall }
        guard !mine.isEmpty, !theirs.isEmpty else { return }
        let quarter = Double.pi / 2
        var d = (dominantAngle(theirs) - dominantAngle(mine)).truncatingRemainder(dividingBy: quarter)
        if d > quarter / 2 { d -= quarter }
        if d < -quarter / 2 { d += quarter }
        let c = mine.map(\.center).reduce(.zero, +) / Double(mine.count)
        let fit = StretchAligner.Fit(angle: d, shift: c - StretchAligner.turn(c, d), matched: 0)
        StretchAligner.apply(fit, to: &piece)
    }

    /// Degrees (0–45) by which a piece's walls are turned against the plan's walls on the same levels,
    /// or 0 when either has too little wall to tell.
    static func turnedAgainst(_ piece: ScanData, _ scan: ScanData) -> Double {
        let levels = Set(piece.surfaces.map(\.story))
        let mine = piece.surfaces.filter { $0.kind == .wall && $0.width >= 0.5 }
        let theirs = scan.surfaces.filter { $0.kind == .wall && $0.width >= 0.5 && levels.contains($0.story) }
        guard mine.count >= 3, theirs.count >= 3 else { return 0 }
        let quarter = Double.pi / 2
        var d = (dominantAngle(mine) - dominantAngle(theirs)).truncatingRemainder(dividingBy: quarter)
        if d < 0 { d += quarter }
        return min(d, quarter - d) * 180 / Double.pi
    }

    static func assemble(_ scan: ScanData, options: Options) -> Result {
        let stories = scan.stories.isEmpty ? [0] : scan.stories

        // One rotation for the whole home, so floors stay aligned with each other.
        let walls = scan.surfaces.filter { $0.kind == .wall }
        let angle = options.squareToPage ? squaringAngle(walls) : 0
        let pivot = walls.isEmpty ? Point2.zero : walls.map(\.center).reduce(.zero, +) / Double(walls.count)

        var floors: [Floor] = []
        var floorYs: [Int: Double] = [:]
        var builtInLog: [String] = []
        for story in stories {
            var log: [String] = []
            var floor = buildFloor(scan: scan, story: story, options: options, log: &log)
            guard !floor.walls.isEmpty else { continue }
            let bottoms = walls.filter { $0.story == story }.map { $0.centerY - $0.height / 2 }.sorted()
            let floorY = bottoms.isEmpty ? nil : bottoms[bottoms.count / 2]
            // Walls but no closed rooms: the scan left bigger gaps. Try reaching further, and keep
            // whichever attempt closes the most rooms. A scan that already closes is left as it is.
            if floor.rooms.isEmpty {
                for reach in [2.0, 3.0] {
                    var wider = options
                    wider.gapReach = reach
                    wider.doorwayBridge = max(options.doorwayBridge, reach)
                    var widerLog: [String] = []
                    let attempt = buildFloor(scan: scan, story: story, options: wider, log: &widerLog)
                    if attempt.rooms.count > floor.rooms.count {
                        floor = attempt
                        log = widerLog
                    }
                }
            }
            builtInLog += log
            if angle != 0 { floor.rotate(by: angle, about: pivot) }
            if let floorY { floorYs[floor.level] = floorY }
            floors.append(floor)
        }
        // Start the drawing near the origin, keeping floors registered to each other.
        var lo: Point2?
        for f in floors {
            guard let m = f.bounds?.min else { continue }
            lo = lo.map { Point2(min($0.x, m.x), min($0.y, m.y)) } ?? m
        }
        if let lo {
            for i in floors.indices { floors[i].translate(by: -lo) }
        }

        var bearing: Double?
        if let h = scan.startHeading {
            // Page up was the scan's −Z (heading h). Turning the drawing clockwise by `angle`
            // makes page up point that much further anticlockwise on the compass.
            bearing = normalizeDegrees(h - angle * 180 / .pi)
        }
        var result = Result(floors: floors, planUpBearing: bearing,
                            transform: PlanTransform(angle: angle, pivot: pivot, shift: lo ?? .zero))
        result.meshGrid = scan.meshGrid
        result.floorYs = floorYs
        result.userRooms = ScanCorrections.userRooms(in: scan, transform: result.transform)
        for s in scan.unsureWalls {
            result.unsureWalls.append(UnsureWall(level: s.story, a: result.transform.apply(s.a), b: result.transform.apply(s.b), height: s.height))
        }
        result.diagnostic.notes = builtInLog.isEmpty ? nil : builtInLog
        return result
    }

    static func normalizeDegrees(_ d: Double) -> Double {
        let r = d.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }

    /// The rotation (radians, clockwise) that brings the longest walls square to the page.
    static func squaringAngle(_ walls: [ScanSurface]) -> Double {
        // Length-weighted average of wall directions folded into a quarter turn (angle × 4 trick).
        var sx = 0.0, sy = 0.0
        for w in walls {
            let a = atan2(w.axis.y, w.axis.x)
            sx += cos(4 * a) * w.width
            sy += sin(4 * a) * w.width
        }
        guard sx != 0 || sy != 0 else { return 0 }
        let dominant = atan2(sy, sx) / 4
        return -dominant
    }

    static func buildFloor(scan: ScanData, story: Int, options: Options) -> Floor {
        var log: [String] = []
        return buildFloor(scan: scan, story: story, options: options, log: &log)
    }

    /// Builds one level. `log` gets a line for each built-in: where it came from, or why it was left off.
    static func buildFloor(scan: ScanData, story: Int, options: Options, log: inout [String]) -> Floor {
        var floor = Floor(name: Floor.defaultName(level: story), level: story)
        var walls = scan.surfaces.filter { $0.kind == .wall && $0.story == story && $0.width >= 0.15 }
        let height = walls.map(\.height).max() ?? 2.7
        let sortedHeights = walls.map(\.height).sorted()
        let usualHeight = sortedHeights.isEmpty ? 2.7 : sortedHeights[sortedHeights.count / 2]

        // 0. A door or window always sits in a wall. Glass sliding doors and full-height windows often
        // come back from the scanner with no wall under them, which lets the room spill out through
        // them onto the balcony. Put the missing piece of wall back, so the room stops at the glass.
        for s in scan.surfaces where s.kind != .wall && s.story == story && s.width >= 0.4 {
            let held = walls.contains { w in
                guard abs(w.axis.cross(s.axis)) < 0.26 else { return false }
                let d = s.center - w.center
                return abs(d.cross(w.axis)) < 0.4 && abs(d.dot(w.axis)) <= w.width / 2 + 0.2
            }
            if held { continue }
            var put = ScanSurface(kind: .wall, center: s.center, axis: s.axis, width: s.width + 0.1,
                                  height: usualHeight, centerY: (s.centerY - s.height / 2) + usualHeight / 2, story: story)
            // A window this big with no wall round it is a wall of glass.
            put.glass = s.kind == .window && s.width >= 1.5 && s.height >= 1.8
            put.piece = s.piece
            walls.append(put)
        }

        // Tall cupboards scanned as a wall (F5, C1): the fronts go (or move back to the wall behind them), and
        // the cupboards are drawn as built-ins.
        let storyObjects = scan.objects.filter { $0.story == story }
        let cupboardFronts = StorageWalls.find(walls: walls, objects: storyObjects, usualHeight: usualHeight)
        if !cupboardFronts.isEmpty {
            for (i, centre) in cupboardFronts.moveBack {
                walls[i].center = centre
                walls[i].centerY = (walls[i].centerY - walls[i].height / 2) + usualHeight / 2
                walls[i].height = usualHeight
            }
            walls = walls.enumerated().filter { !cupboardFronts.drop.contains($0.offset) }.map(\.element)
            let n = cupboardFronts.drop.count + cupboardFronts.moveBack.count
            log.append("Cupboards, not walls (\(floor.name)): \(n) wall\(n == 1 ? "" : "s") along tall storage")
        }
        // Tall kitchen cupboards scanned as a wall with no storage object beside it: in front of the real wall,
        // or a step in the kitchen wall beside the fridge (8 Short St). Drawn as built-in joinery.
        let tallCupboards = TallCupboardWalls.find(walls: walls, openings: scan.surfaces.filter { $0.kind != .wall && $0.story == story },
                                                   objects: storyObjects, sections: scan.sections.filter { $0.story == story })
        if !tallCupboards.isEmpty {
            for (i, m) in tallCupboards.move {
                walls[i].center = m.center
                walls[i].width = m.width
            }
            walls = walls.enumerated().filter { !tallCupboards.drop.contains($0.offset) }.map(\.element)
            for c in tallCupboards.cupboards {
                log.append(String(format: "Cupboards, not walls (%@): a %.1f m wall %.2f m in front of the kitchen wall is tall cupboards",
                                  floor.name, c.width, c.depth))
            }
        }

        // A glass or part-height screen standing inside a bathroom is the shower's screen, not a wall: it is
        // drawn as a thin line, so the bathroom stays one room (never glass the user named: that is a wall).
        let screenIndices = ShowerScreens.find(walls: walls, objects: storyObjects,
                                               openings: scan.surfaces.filter { $0.kind != .wall && $0.story == story },
                                               usualHeight: usualHeight)
        let screens = screenIndices.sorted().map { walls[$0] }
        if !screens.isEmpty {
            walls = walls.enumerated().filter { !screenIndices.contains($0.offset) }.map(\.element)
            for sc in screens {
                log.append(String(format: "Shower screen, not a wall (%@): %.1f m beside the toilet or bath", floor.name, sc.width))
            }
        }

        // Both faces of a wall, as scanned, for its thickness below.
        let scannedFaces = walls.filter { !$0.glass }.map { (a: $0.a, b: $0.b) }
        // The same stretch of wall scanned twice (a second pass, or both faces of a thin wall) is one wall.
        walls = ScanDoubles.mergeWalls(walls)
        // One wall the room scanner saw in two stretches (the capture was saved and started again partway along it)
        // is one wall again: never a step, a second line beside it or a new wall from the point the capture restarted.
        let seams = StretchSeams.join(walls)
        if seams.joined > 0 {
            walls = seams.walls
            log.append("Joined \(seams.joined) wall piece\(seams.joined == 1 ? "" : "s") split between stretches of the walk (\(floor.name))")
        }

        // 1. Join wall ends that meet at a corner. Each corner is the average of its ends.
        var ends: [Point2] = []
        for w in walls { ends.append(w.a); ends.append(w.b) }
        let cluster = clusterPoints(ends, tol: options.cornerTolerance)
        var corners: [Vertex] = cluster.centers.map { Vertex(position: $0) }
        var segs: [(Int, Int)] = []
        for i in walls.indices {
            let a = cluster.index[2 * i], b = cluster.index[2 * i + 1]
            if a != b { segs.append((a, b)) }
        }

        // 2. Split walls where another wall ends against their side.
        var changed = true
        var passes = 0
        while changed && passes < 8 {
            changed = false
            passes += 1
            var out: [(Int, Int)] = []
            for (a, b) in segs {
                let pa = corners[a].position, pb = corners[b].position
                let len = pa.distance(to: pb)
                var best: (Int, Double)?
                for (k, c) in corners.enumerated() where k != a && k != b {
                    let t = Geometry.projectedOffset(of: c.position, onto: pa, pb)
                    guard t > options.junctionTolerance, t < len - options.junctionTolerance else { continue }
                    let onLine = pa + (pb - pa).normalized * t
                    guard c.position.distance(to: onLine) <= options.junctionTolerance else { continue }
                    if best == nil || t < best!.1 { best = (k, t) }
                }
                if case let (k, t)? = best {
                    // Seat the junction exactly on the wall it meets.
                    corners[k].position = pa + (pb - pa).normalized * t
                    out.append((a, k))
                    out.append((k, b))
                    changed = true
                } else {
                    out.append((a, b))
                }
            }
            segs = out
        }

        // 3. Join walls that stop short of each other, so rooms close.
        var bridges: [(Int, Int)] = []
        closeGaps(&corners, &segs, &bridges, reach: options.gapReach, bridge: options.doorwayBridge)

        // 4. Drop duplicates.
        var seen = Set<String>()
        var bridgeWalls: [UUID] = []
        let bridgeKeys = Set(bridges.map { $0.0 < $0.1 ? "\($0.0)-\($0.1)" : "\($0.1)-\($0.0)" })
        for (a, b) in segs {
            let key = a < b ? "\(a)-\(b)" : "\(b)-\(a)"
            if seen.contains(key) { continue }
            seen.insert(key)
            let wall = Wall(start: corners[a].id, end: corners[b].id, height: height)
            floor.walls.append(wall)
            if bridgeKeys.contains(key) { bridgeWalls.append(wall.id) }
        }
        floor.vertices = corners
        floor.pruneVertices()
        // Each wall keeps the height the scanner measured, so a balustrade (a low wall) can be told
        // from a full wall later. Walls only a low-confidence surface stands behind are noted.
        var lowWalls = Set<UUID>()
        for i in floor.walls.indices {
            guard case let (a, b)? = floor.ends(of: floor.walls[i]) else { continue }
            let mid = (a + b) / 2, dir = (b - a).normalized
            var best: (Double, Double, Bool)?
            var bestBase: Double?
            var bestConfidence: Int?
            var bestCurved = false
            for s in walls where abs(s.axis.cross(dir)) < 0.26 {
                let d = Geometry.distance(from: mid, toSegment: s.a, s.b)
                if d < 0.3, best == nil || d < best!.0 {
                    best = (d, s.height, s.glass)
                    bestBase = s.centerY - s.height / 2
                    bestConfidence = s.confidence
                    bestCurved = s.curved
                }
            }
            if bestConfidence == 0 { lowWalls.insert(floor.walls[i].id) }
            floor.walls[i].scanConfidence = bestConfidence
            // A piece of a curved wall stays round: no squaring step turns it.
            if bestCurved, a.distance(to: b) < 1.0 { floor.walls[i].curved = true }
            if let best {
                floor.walls[i].height = best.1
                if best.2 { floor.walls[i].isGlass = true }
                floor.walls[i].baseHeight = bestBase
            }
        }
        // Where the scan saw both faces of a wall, keep the gap between them: rooms either side are
        // then measured to their own face, not to the middle of the wall.
        for i in floor.walls.indices {
            guard case let (a, b)? = floor.ends(of: floor.walls[i]) else { continue }
            floor.walls[i].scanThickness = InsideFace.thickness(lineFrom: a, to: b, faces: scannedFaces)
        }
        // A bridged gap is an open doorway: a wall that is all opening.
        for id in bridgeWalls {
            guard let w = floor.wall(id) else { continue }
            let len = floor.length(of: w)
            floor.openings.append(Opening(wallID: id, kind: .opening, offset: len / 2, width: len))
        }

        // 5. Doors, windows and openings onto their walls.
        var openingConfidence: [UUID: Int] = [:]
        /// Openings the user named during the scan: no rule below changes them.
        var userOpenings = Set<UUID>()
        /// Windows that start at the floor and reach door height: glass from floor to ceiling.
        var floorToCeiling = Set<UUID>()
        for s in scan.surfaces where s.kind != .wall && s.story == story {
            var kind: OpeningKind
            switch s.kind {
            case .door: kind = Opening.sensibleKind(.door, width: s.width)
            case .window: kind = .window
            default: kind = .opening
            }
            var glass = false
            var pocket = false
            var bifold = false
            if let said = s.userLabel {
                switch MarkCatalog.tidy(said) {
                case "cavity slider", "pocket door":
                    kind = .door
                    pocket = true
                case "sliding door": kind = .slidingDoor
                case "glass door":
                    kind = s.width > 1.2 ? .slidingDoor : .door
                    glass = true
                case "sliding glass door":
                    kind = .slidingDoor
                    glass = true
                case "double door": kind = .doubleDoor
                case "door": kind = .door
                case "glass swing door":
                    kind = .door
                    glass = true
                case _ where TapName.isFolding(said):
                    kind = .door
                    bifold = true
                default: break
                }
            }
            guard let w = bestWall(for: s, in: floor), case let (a, b)? = floor.ends(of: w) else { continue }
            // A door-sized pane of glass standing on the floor is a glass door, not a window (F4).
            if s.userLabel == nil, kind == .window, s.width >= 0.7, s.width <= 1.25, s.height >= 1.9, s.height <= 2.5,
               (s.centerY - s.height / 2) - (w.baseHeight ?? 0) <= 0.1 {
                kind = .door
                glass = true
            }
            // A door in a wall of glass is a glass door.
            if kind != .window, kind != .opening, w.isGlass { glass = true }
            // A fixed window that fills a glass wall is the wall itself, not a window in it.
            if kind == .window, w.isGlass { continue }
            let len = a.distance(to: b)
            let width = min(s.width, len)
            let t = min(max(Geometry.projectedOffset(of: s.center, onto: a, b), width / 2), len - width / 2)
            let sill = kind == .window ? max(0, s.centerY - s.height / 2) : 0
            var opening = Opening(wallID: w.id, kind: kind, offset: t, width: width, height: s.height, sill: sill)
            if glass { opening.isGlassDoor = true }
            if pocket, kind == .door { opening.leaf = "pocket" }
            if bifold, kind == .door { opening.leaf = "bifold" }
            if kind == .window, s.height >= 1.8, (s.centerY - s.height / 2) - (w.baseHeight ?? 0) <= 0.3 { floorToCeiling.insert(opening.id) }
            if let c = s.confidence { openingConfidence[opening.id] = c }
            if s.userLabel != nil { userOpenings.insert(opening.id) }
            floor.openings.append(opening)
        }

        // A post or column scanned from all sides is a tiny closed loop: a column, not a room.
        floor.replaceTinyLoopsWithColumns()

        // 6. Rooms from the enclosed areas, named from RoomPlan's room types and what's inside.
        let objects = scan.objects.filter { $0.story == story } + tallCupboards.cupboards
        let firstTallCupboard = objects.count - tallCupboards.cupboards.count
        let sections = scan.sections.filter { $0.story == story }
        let faces = PlanTopology.faces(vertices: floor.vertices, walls: floor.walls)
        let ringPolys = faces.map { $0.compactMap { floor.point($0) } }
        let storyOpenings = scan.surfaces.filter { $0.story == story && $0.kind != .wall }
        for ring in faces {
            let poly = ring.compactMap { floor.point($0) }
            let inside = objects.filter { Geometry.contains(poly, $0.center) }.map(\.category)
            let section = sections.first { $0.userName == nil && Geometry.contains(poly, $0.center) }?.label
            var kind = roomKind(section: section, objects: inside, area: Geometry.area(poly))
            // A big space with more than one of a kitchen, a lounge and a dining setting: "Kitchen / Living / Dining".
            var openPlanName = ""
            if [.living, .dining, .kitchen, .family, .other].contains(kind),
               let open = ScanRoomNames.openPlanName(objects: inside, area: Geometry.area(poly)) {
                kind = .living
                openPlanName = open
            }
            let wet = ScanRoomNames.isWet(inside, area: Geometry.area(poly))
            // A small space with a flight of stairs in or against it, or with walls far taller than
            // the rest (it runs up through two levels), is the stairs, never a cupboard. A flight is in the
            // room its middle stands in: the pocket beside it is not a second STAIRS.
            if kind == .other || kind == .wir, Geometry.area(poly) < 9, !wet {
                let flight = objects.contains { o in
                    guard o.category == "stairs" else { return false }
                    if Geometry.contains(poly, o.center) { return true }
                    return touches(o, poly) && !ringPolys.contains { Geometry.contains($0, o.center) }
                }
                let typical = walls.map(\.height).sorted()
                let usual = typical.isEmpty ? 2.7 : typical[typical.count / 2]
                let tall = walls.contains { w in
                    w.height >= max(3.4, usual * 1.35) && Geometry.distance(from: w.center, toPolygon: poly) < 0.3
                }
                if flight || tall { kind = .stairs }
            }
            // Mostly bounded by low walls (a balustrade): it is a balcony, outside, whatever the scanner called it.
            if floor.lowWallShare(ofRing: ring) >= 0.35, kind == .other || kind == .living || kind == .wir || kind == .bedroom {
                if !inside.contains("bed") && !inside.contains("toilet") && !inside.contains("bathtub") { kind = .balcony }
            }
            // A shallow pocket off a room is a cupboard, not an unexplained gap in the plan.
            if kind == .other, !wet, let e = Geometry.orientedExtents(poly), e.width < 1.0, e.length <= 2.6, Geometry.area(poly) < 2.6 {
                kind = .storage
            }
            // A narrow, path-like space is a hall or corridor, whatever chair or table stands in it (shape wins
            // over loose furniture; a wet room, kitchen, bedroom or stairs keeps its kind).
            let furnitureKinds: Set<RoomKind> = [.other, .dining, .living, .family, .study]
            // A toilet, bath or a basin in a small room makes it a wet room, never a hall.
            if furnitureKinds.contains(kind), openPlanName.isEmpty, !wet, let e = Geometry.orientedExtents(poly), e.width < 1.6, e.length > 2.5 * e.width {
                kind = .hallway
            }
            // A big room is never made from walls of different parts of the scan: that is how two
            // parts laid over each other turn into one huge room.
            if abs(Geometry.area(poly)) > 60 {
                let parts = Set(walls.filter { Geometry.distance(from: $0.center, toPolygon: poly) < 0.35 }.map(\.piece))
                if parts.count > 1 {
                    var list = floor.checks ?? []
                    list.append(PlanCheck(kind: "room", text: "A large space here is bounded by walls from two parts of the scan, so it isn't made a room. Check the walls, then draw it in."))
                    floor.checks = list
                    continue
                }
            }
            // The walk-in robe rule: a small room lined with robe, off a bedroom, is a walk-in robe, never a balcony.
            var facts = robeFacts(poly: poly, objects: objects, surfaces: storyOpenings, rings: ringPolys, sections: sections)
            facts.lowWalls = floor.lowWallShare(ofRing: ring) >= 0.35
            kind = RobeRules.kind(for: facts, proposed: kind)
            var name = kind == .living ? openPlanName : ""
            // What the user named this room during the scan wins over every guess.
            if let said = sections.last(where: { $0.userName != nil && Geometry.contains(poly, $0.center) })?.userName {
                let pick = LiveLabels.roomPick(said)
                kind = pick.kind
                name = pick.name
            }
            var room = Room(name: name, kind: kind, vertexIDs: ring)
            room.showSize = Floor.showsSize(kind: kind, area: Geometry.area(poly))
            floor.rooms.append(room)
        }
        // Full-height glass on a wall between a bedroom and its robe is mirrored sliding robe doors.
        let userGlass = scan.surfaces.filter { $0.story == story && $0.glass && $0.userLabel != nil }.map(\.center)
        floor.mirroredRobeDoors(except: userOpenings, keepGlassNear: userGlass)
        // Glass between two rooms (an office's meeting room): a glass wall, with its door kept a swing door.
        let partitions = floor.glassPartitions(floorToCeiling: floorToCeiling, except: userOpenings)
        if partitions > 0 { log.append("Glass partition, not an opening (\(floor.name)): \(partitions) wall\(partitions == 1 ? "" : "s") between two rooms made glass") }
        // Walls and doors the scanner was unsure of and that make no sense where they are: a wall cutting
        // a sliver off a room or standing loose inside one, a door between nothing, a door twice.
        floor.dropPhantoms(lowWalls: lowWalls, openingConfidence: openingConfidence)
        // Balconies, decks and courtyards the user walked or tapped out: outdoor areas, squared to the house.
        let axis = dominantAngle(scan.surfaces.filter { $0.kind == .wall })
        for area in scan.outdoor where PlanBuilder.story(forFloorY: area.floorY, in: scan, fallback: area.story) == story {
            floor.addOutdoorArea(OutlineSquaring.square(area.points, axis: axis), kind: RoomKind(rawValue: area.kind) ?? .balcony)
        }
        // A small room straight off the kitchen with joinery, a sink or a fridge: the butler's pantry.
        floor.namePantries(objects: objects)
        floor.renumberRooms()

        // Doors open into rooms, not into the passage, and rest against the nearer side wall.
        floor.guessDoorSwings()

        // 7. Fixtures and furniture. The scanner sometimes reports one cupboard twice: where two storage
        // objects overlap by more than half of the smaller one, only the bigger is kept.
        var dropped = Set<Int>()
        for i in objects.indices where objects[i].category == "storage" {
            for j in objects.indices where j > i && objects[j].category == "storage" && !dropped.contains(i) && !dropped.contains(j) {
                let a = objects[i], b = objects[j]
                let share = PlanBuilder.overlapShare(a, b)
                if share > 0.5 { dropped.insert(a.width * a.depth >= b.width * b.depth ? j : i) }
            }
        }
        // Stairs can only be shelves when the walk stayed on one floor.
        // The floor tracker must have kept a record (scans made before it never count).
        let shelvesPossible = scan.stories.count <= 1 && scan.stairPaths.isEmpty && scan.pieces.allSatisfy { $0.pieceLevel == 0 }
            && scan.capture.levelEvents.map { !StairShelves.changedLevel($0) } == true
        for (index, o) in objects.enumerated() {
            if dropped.contains(index) { continue }
            // What the user said it is: drawn as that, without second-guessing.
            // A window, door or glass named on a thing (a chair seen against the glass): drawn as the scanner saw it.
            if let said = o.userLabel, !MarkCatalog.namesBuildingShell(said) {
                guard let symbol = LiveLabels.symbol(forLabel: said) else {
                    floor.addMark(label: said, at: o.center)
                    continue
                }
                let base = FixtureSymbols.item(symbol)
                var icon = PlacedIcon(symbol: symbol, position: o.center, rotation: o.rotation,
                                      width: max(0.3, o.width > 0.05 ? o.width : (base?.width ?? 0.6)),
                                      depth: max(0.3, o.depth > 0.05 ? o.depth : (base?.depth ?? 0.6)))
                icon.source = "user"
                icon.confidence = 2
                floor.icons.append(icon)
                log.append("Drawn as the user said (\(floor.name)): \(said)")
                // "Stairs" the user said are shelves: the small room they stand in is the pantry, not Stairs.
                if o.category == "stairs", symbol == "pantry.builtin", let home = floor.room(containing: o.center),
                   home.kind == .stairs || home.kind == .other, floor.area(of: home) < StairShelves.smallRoom * 2,
                   let k = floor.rooms.firstIndex(where: { $0.id == home.id }) {
                    floor.rooms[k].kind = .storage
                    floor.rooms[k].name = "Pantry"
                }
                continue
            }
            guard var symbol = FixtureSymbols.symbol(forScanCategory: o.category) else { continue }
            // Shelves RoomPlan read as stairs (8 Asimus Cct's pantry): a one-level walk, a shallow or short box,
            // in or at the door of a small room. Drawn as shelves and the room named Pantry, before anything is
            // checked against the scan, so the stairs rule never brings them back.
            if symbol == "stairs", o.tag == nil, shelvesPossible, let home = PlanBuilder.shelvesRoom(for: o, in: floor) {
                symbol = "pantry.builtin"
                if let k = floor.rooms.firstIndex(where: { $0.id == home.id }), [.stairs, .other, .storage].contains(floor.rooms[k].kind) {
                    floor.rooms[k].kind = .storage
                    floor.rooms[k].name = "Pantry"
                }
                log.append(String(format: "Shelves, not stairs (%@): %.1f × %.1f m in a %.1f m² room, and the walk never changed floor",
                                  floor.name, max(o.width, o.depth), min(o.width, o.depth), floor.area(of: home)))
            }
            // Shallow, tall "stairs" where the walk never changed level (markTallShelves): shelves in any room. In or
            // at the door of a small room they are its pantry, as above.
            if o.category == StairShelves.shelvesCategory {
                let home = floor.room(containing: o.center)
                let upstairs = story > (scan.stories.first ?? story)
                symbol = PlanBuilder.shelvesSymbol(inRoomOf: home?.kind, upstairs: upstairs)
                var area = home.map { floor.area(of: $0) } ?? 0
                if !upstairs, let small = PlanBuilder.shelvesRoom(for: o, in: floor),
                   let k = floor.rooms.firstIndex(where: { $0.id == small.id }), [.stairs, .other, .storage].contains(floor.rooms[k].kind) {
                    symbol = "pantry.builtin"
                    floor.rooms[k].kind = .storage
                    floor.rooms[k].name = "Pantry"
                    area = floor.area(of: small)
                }
                log.append(String(format: "Shelves, not stairs (%@): %.1f × %.1f m, %.1f m tall, in a %.1f m² room, and the walk never changed level there",
                                  floor.name, max(o.width, o.depth), min(o.width, o.depth), o.height ?? 0, area))
            }
            // Stairs RoomPlan reported in a bedroom, robe, wet room, laundry or pantry, where the walk never went up or
            // down: shelves or a cupboard. In a home of two or more levels only a box no whole flight could be.
            if symbol == "stairs", o.tag == nil, let home = floor.room(containing: o.center),
               PlanBuilder.noStairsKinds.contains(home.kind) || home.name.lowercased().contains("pantry"),
               scan.stories.count <= 1 || StairShelves.shelfFootprint(width: o.width, depth: o.depth),
               !PlanBuilder.climbedThere(o, scan: scan) {
                symbol = home.name.lowercased().contains("pantry") ? "pantry.builtin" : FixtureSymbols.builtIn(inRoomOf: home.kind)
                log.append(String(format: "Shelves, not stairs (%@): %.1f × %.1f m in the %@, and the walk never changed level there",
                                  floor.name, max(o.width, o.depth), min(o.width, o.depth), home.name.isEmpty ? home.kind.title : home.name))
            }
            if symbol == "stairs", o.tag == "down" || o.tag == StairPieces.seenDown { symbol = "stairs.down" }
            if symbol == "stairs", o.tag == "spiral" { symbol = "stairs.spiral" }
            if symbol == "stairs", o.tag == StairPieces.turnTag || o.tag == StairPieces.turnTopTag { symbol = "stairs.turn" }
            // Stairs never stand in a bedroom, robe or wet room: a guess of ours that lands in one (the top of a
            // flight copied up from the level below) is dropped. Stairs RoomPlan itself reported always stay.
            if symbol.hasPrefix("stairs"), o.tag != nil, o.tag != StairPieces.seenDown, o.tag != StairPieces.turnTag, let k = floor.room(containing: o.center)?.kind, PlanBuilder.noStairsKinds.contains(k) { continue }
            // Storage the scanner saw is built-in joinery (a robe in a bedroom, a cupboard elsewhere), but
            // only on evidence: against a wall, the right size, full height for a robe, and a scanner that
            // was sure enough. A bedside table or chest of drawers is never drawn as a robe.
            // Shelves read as stairs are drawn as decided above, never judged again as storage.
            let fromStairs = o.category == "stairs" || o.category == StairShelves.shelvesCategory
            if symbol == "cabinet.fill", !fromStairs, cupboardFronts.cupboards.contains(index) || index >= firstTallCupboard {
                // Tall cupboards that were scanned as a wall: built-in joinery, named by the room they stand in.
                let home = floor.room(containing: o.center) ?? floor.rooms.min { a, b in
                    Geometry.distance(from: o.center, toPolygon: floor.polygon(of: a)) < Geometry.distance(from: o.center, toPolygon: floor.polygon(of: b))
                }
                symbol = FixtureSymbols.builtIn(inRoomOf: home?.kind)
                log.append("Built-in drawn (\(floor.name)): \(FixtureSymbols.builtInLabel(symbol) ?? "JOINERY") \(BuiltInEvidence.size(o)) — scanned as a wall, drawn as cupboards")
            } else if symbol == "cabinet.fill", !fromStairs, let why = BuiltInEvidence.notOfficeJoinery(
                o, home: floor.room(containing: o.center).map { floor.polygon(of: $0) }, objects: objects, walls: floor.wallSegments) {
                // An office: a run along most of the room, a low-confidence one, or one under a desk is not joinery.
                log.append("Built-in left off (\(floor.name), office): storage \(BuiltInEvidence.size(o)) — \(why)")
                continue
            } else if symbol == "cabinet.fill", !fromStairs {
                let home = floor.room(containing: o.center)
                let verdict = BuiltInEvidence.judge(o, roomKind: home?.kind, walls: floor.wallSegments)
                let place = home.map { $0.name.isEmpty ? $0.kind.title : $0.name } ?? "no room"
                switch verdict {
                case .skip(let why):
                    log.append("Built-in left off (\(floor.name), \(place)): storage \(BuiltInEvidence.size(o)) — \(why)")
                    continue
                case .draw(let why):
                    symbol = FixtureSymbols.builtIn(inRoomOf: home?.kind)
                    let word = FixtureSymbols.builtInLabel(symbol) ?? "JOINERY"
                    log.append("Built-in drawn (\(floor.name), \(place)): \(word) \(BuiltInEvidence.size(o)) — from the scan, \(why)")
                }
            }
            // A sink in a kitchen is the double-bowl kitchen sink; a wide one in a bathroom is a twin vanity.
            if symbol == "sink.fill" {
                let sinkRoom = floor.room(containing: o.center)?.kind
                if sinkRoom == .kitchen {
                    symbol = "sink.kitchen"
                } else if (sinkRoom == .bathroom || sinkRoom == .ensuite), max(o.width, o.depth) >= 1.2 {
                    symbol = "vanity.double"
                }
            }
            // A flight RoomPlan saw as a near-square box turns on its way up (C2): it is drawn as a straight
            // flight, with a note that it turns at a landing.
            if symbol == "stairs", o.tag == nil, min(o.width, o.depth) >= 1.6, max(o.width, o.depth) < min(o.width, o.depth) * 1.6 {
                let up = Point2(sin(o.rotation), -cos(o.rotation))
                floor.labels.append(TextLabel(text: "Turns at landing", position: o.center + up * (max(o.width, o.depth) / 2 + 0.25), size: 0.16))
            }
            let furniture = FixtureSymbols.isFurniture(symbol)
            if furniture ? options.includeFurniture : options.includeFixtures {
                var icon = PlacedIcon(symbol: symbol, position: o.center, rotation: o.rotation,
                                      width: max(0.3, o.width), depth: max(0.3, o.depth))
                icon.source = "scan"
                icon.confidence = o.confidence
                if symbol == "stairs.turn", o.subtype == StairPieces.mirrored { icon.mirrored = true }
                floor.icons.append(icon)
            }
        }
        // Shower screens: a thin line where the glass stands (part of the building, like the stairs).
        for sc in screens { floor.icons.append(ShowerScreens.icon(for: sc)) }
        // The cars are drawn in the garage, as on a listing plan.
        if options.includeFixtures || options.includeFurniture { floor.parkCarsInGarages() }
        // A sunken lounge or raised platform is part of this level: note which rooms sit lower or
        // higher, and draw the steps where the floor height changes.
        floor.applyFloorOffsets()
        if options.includeFixtures { floor.addLevelSteps() }
        return floor
    }

    /// Joins dangling wall ends so rooms close. Mirrors check/mirror.py `closegaps` and `tidy`.
    ///
    /// Repeatedly makes the single shortest join available: two ends meeting at a corner, an end
    /// snapping to a corner just ahead of it, or an end running on to meet a wall. Then straight
    /// runs with a gap become open doorways, loose stubs are dropped, and the graph is tidied.
    static func closeGaps(_ corners: inout [Vertex], _ segs: inout [(Int, Int)], _ bridges: inout [(Int, Int)],
                          reach: Double, bridge: Double) {
        func uniq(_ ss: [(Int, Int)]) -> [(Int, Int)] {
            var seen = Set<Int>()
            var out: [(Int, Int)] = []
            for (a, b) in ss where a != b {
                let key = min(a, b) * 1_000_003 + max(a, b)
                if seen.insert(key).inserted { out.append((a, b)) }
            }
            return out
        }
        func degree() -> [Int: Int] {
            var d: [Int: Int] = [:]
            for (a, b) in segs { d[a, default: 0] += 1; d[b, default: 0] += 1 }
            return d
        }
        func dangling() -> [(v: Int, dir: Point2)] {
            let d = degree()
            var out: [(Int, Point2)] = []
            for (a, b) in segs {
                if d[a] == 1 { out.append((a, (corners[a].position - corners[b].position).normalized)) }
                if d[b] == 1 { out.append((b, (corners[b].position - corners[a].position).normalized)) }
            }
            return out
        }
        func merge(_ from: Int, into to: Int) {
            segs = uniq(segs.map { ($0.0 == from ? to : $0.0, $0.1 == from ? to : $0.1) })
        }
        let overshoot = 0.3
        segs = uniq(segs)

        enum Join { case corner(Int, Int, Point2), vertex(Int, Int), wall(Int, Int, Point2) }
        for _ in 0..<400 {
            let ends = dangling()
            var verts = Set<Int>()
            for (a, b) in segs { verts.insert(a); verts.insert(b) }
            var best: (cost: Double, join: Join)?
            func offer(_ cost: Double, _ join: Join) {
                if best == nil || cost < best!.cost { best = (cost, join) }
            }
            for i in ends.indices {
                let (u, du) = ends[i]
                let pu = corners[u].position
                for j in (i + 1)..<max(i + 1, ends.count) {
                    let (v, dv) = ends[j]
                    guard u != v, abs(du.cross(dv)) > 0.3 else { continue }
                    let pv = corners[v].position
                    let den = du.cross(dv)
                    let t = (pv - pu).cross(dv) / den
                    let s = (pv - pu).cross(du) / den
                    if t >= -overshoot, t <= reach, s >= -overshoot, s <= reach {
                        offer(abs(t) + abs(s), .corner(u, v, pu + du * t))
                    }
                }
                for k in verts where k != u {
                    let g = corners[k].position - pu
                    let t = g.dot(du), perp = abs(g.cross(du))
                    if t >= -overshoot, t <= reach, perp <= 0.35 { offer(abs(t) + perp, .vertex(u, k)) }
                }
                for (n, seg) in segs.enumerated() where seg.0 != u && seg.1 != u {
                    let a = corners[seg.0].position
                    let e = corners[seg.1].position - a
                    let den = du.cross(e)
                    guard abs(den) > 1e-6 else { continue }
                    let len = e.length
                    let t = (a - pu).cross(e) / den
                    let s = (a - pu).cross(du) / den
                    if t >= -overshoot, t <= reach, s >= 0.15 / len, s <= 1 - 0.15 / len {
                        offer(abs(t), .wall(u, n, pu + du * t))
                    }
                }
            }
            guard let pick = best else { break }
            switch pick.join {
            case .corner(let u, let v, let x):
                corners[u].position = x
                merge(v, into: u)
            case .vertex(let u, let k):
                merge(u, into: k)
            case .wall(let u, let n, let x):
                let seg = segs[n]
                corners[u].position = x
                segs[n] = (seg.0, u)
                segs.append((u, seg.1))
                segs = uniq(segs)
            }
        }

        // A gap in a straight run of wall becomes an open doorway.
        let ends = dangling()
        var bridged = Set<Int>()
        for i in ends.indices {
            for j in (i + 1)..<max(i + 1, ends.count) {
                let (u, du) = ends[i], (v, dv) = ends[j]
                guard !bridged.contains(u), !bridged.contains(v), du.dot(dv) < -0.95 else { continue }
                let gap = corners[v].position - corners[u].position
                let along = gap.dot(du), across = abs(gap.cross(du))
                guard along > 0.05, along <= bridge, across < 0.15 else { continue }
                bridged.insert(u); bridged.insert(v)
                segs.append((u, v))
                bridges.append((u, v))
            }
        }

        // Short loose stubs are scan noise.
        var changed = true
        while changed {
            changed = false
            let d = degree()
            segs.removeAll { seg in
                let short = corners[seg.0].position.distance(to: corners[seg.1].position) < 0.25
                if short && (d[seg.0] == 1 || d[seg.1] == 1) { changed = true; return true }
                return false
            }
        }

        tidy(&corners, &segs, &bridges)
    }

    /// Merges near-duplicate corners, splits walls at T junctions and crossings, and drops duplicates.
    static func tidy(_ corners: inout [Vertex], _ segs: inout [(Int, Int)], _ bridges: inout [(Int, Int)],
                     merge tol: Double = 0.12, junction jt: Double = 0.2) {
        // Merge corners closer than `tol`.
        var parent = Array(corners.indices)
        func find(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        var used = Set<Int>()
        for (a, b) in segs { used.insert(a); used.insert(b) }
        let list = used.sorted()
        for x in list.indices {
            for y in (x + 1)..<max(x + 1, list.count) where corners[list[x]].position.distance(to: corners[list[y]].position) <= tol {
                let a = find(list[x]), b = find(list[y])
                if a != b { parent[b] = a }
            }
        }
        segs = segs.map { (find($0.0), find($0.1)) }.filter { $0.0 != $0.1 }
        bridges = bridges.map { (find($0.0), find($0.1)) }.filter { $0.0 != $0.1 }

        for _ in 0..<10 {
            // T junctions.
            var changed = false
            var verts = Set<Int>()
            for (a, b) in segs { verts.insert(a); verts.insert(b) }
            var out: [(Int, Int)] = []
            for (a, b) in segs {
                let pa = corners[a].position, pb = corners[b].position
                let len = pa.distance(to: pb)
                var best: (Int, Double)?
                for k in verts where k != a && k != b {
                    let t = Geometry.projectedOffset(of: corners[k].position, onto: pa, pb)
                    guard t > jt, t < len - jt else { continue }
                    let on = pa + (pb - pa).normalized * t
                    guard corners[k].position.distance(to: on) <= jt else { continue }
                    if best == nil || t < best!.1 { best = (k, t) }
                }
                if case let (k, t)? = best {
                    corners[k].position = pa + (pb - pa).normalized * t
                    out.append((a, k))
                    out.append((k, b))
                    changed = true
                } else {
                    out.append((a, b))
                }
            }
            segs = out
            if changed { continue }

            // Proper crossings.
            var found: (Int, Int, Point2)?
            search: for i in segs.indices {
                for j in (i + 1)..<max(i + 1, segs.count) {
                    let (a, b) = segs[i], (c, d) = segs[j]
                    guard Set([a, b, c, d]).count == 4 else { continue }
                    let r = corners[b].position - corners[a].position
                    let q = corners[d].position - corners[c].position
                    let den = r.cross(q)
                    guard abs(den) > 1e-9 else { continue }
                    let w = corners[c].position - corners[a].position
                    let t = w.cross(q) / den, u = w.cross(r) / den
                    if t > 0.02, t < 0.98, u > 0.02, u < 0.98 {
                        found = (i, j, corners[a].position + r * t)
                        break search
                    }
                }
            }
            guard case let (i, j, x)? = found else { break }
            corners.append(Vertex(position: x))
            let k = corners.count - 1
            let (a, b) = segs[i], (c, d) = segs[j]
            segs = segs.enumerated().filter { $0.offset != i && $0.offset != j }.map(\.element)
                + [(a, k), (k, b), (c, k), (k, d)]
        }

        var seen = Set<Int>()
        segs = segs.filter { seen.insert(min($0.0, $0.1) * 1_000_003 + max($0.0, $0.1)).inserted }
    }

    /// How much of the smaller of two objects' footprints the other covers (0 to 1), by sampling.
    static func overlapShare(_ a: ScanObject, _ b: ScanObject) -> Double {
        let small = a.width * a.depth <= b.width * b.depth ? a : b
        let big = a.width * a.depth <= b.width * b.depth ? b : a
        let sx = Point2(cos(small.rotation), sin(small.rotation)), sy = Point2(-sin(small.rotation), cos(small.rotation))
        let bx = Point2(cos(big.rotation), sin(big.rotation)), by = Point2(-sin(big.rotation), cos(big.rotation))
        var inside = 0
        let n = 6
        for i in 0..<n {
            for j in 0..<n {
                let u = (Double(i) + 0.5) / Double(n) - 0.5, v = (Double(j) + 0.5) / Double(n) - 0.5
                let p = small.center + sx * (u * small.width) + sy * (v * small.depth) - big.center
                if abs(p.dot(bx)) <= big.width / 2, abs(p.dot(by)) <= big.depth / 2 { inside += 1 }
            }
        }
        return Double(inside) / Double(n * n)
    }

    /// What the walk-in robe rule needs to know about one room of the plan being built: its size, the robe
    /// along its walls (storage, and full-height glass that is mirrored doors), and whether it opens off a bedroom.
    static func robeFacts(poly: [Point2], objects: [ScanObject], surfaces: [ScanSurface], rings: [[Point2]],
                          sections: [ScanSectionMark]) -> LiveRoomFacts {
        let area = Geometry.area(poly)
        var perimeter = 0.0
        for k in poly.indices { perimeter += poly[k].distance(to: poly[(k + 1) % poly.count]) }
        let mine = objects.filter { touches($0, poly) }
        let storage = mine.filter { $0.category == "storage" && Geometry.contains(poly, $0.center) }
            .reduce(0.0) { $0 + max($1.width, $1.depth) }
        let floorY = surfaces.map { $0.centerY - $0.height / 2 }.min() ?? 0
        let mirrors = surfaces.filter { s in
            s.kind == .window && s.height >= 1.8 && s.centerY - s.height / 2 - floorY <= 0.3
                && Geometry.distance(from: s.center, toPolygon: poly) < 0.3
        }.reduce(0.0) { $0 + $1.width }
        // A bedroom beside it: another room with a bed, or one RoomPlan or the user called a bedroom,
        // within a wall's thickness of it.
        let centre = Geometry.centroid(poly)
        let offBedroom = rings.contains { other in
            guard other.count >= 3, Geometry.centroid(other).distance(to: centre) > 0.05 else { return false }
            let bed = objects.contains { $0.category == "bed" && Geometry.contains(other, $0.center) }
                || sections.contains { ($0.label == "bedroom" || $0.userName.map { LiveLabels.roomPick($0).kind == .bedroom } == true)
                    && Geometry.contains(other, $0.center) }
            guard bed else { return false }
            return poly.contains { Geometry.distance(from: $0, toPolygon: other) < 0.35 }
        }
        return LiveRoomFacts(area: area, perimeter: perimeter, categories: mine.filter { Geometry.contains(poly, $0.center) }.map(\.category),
                             storageRun: storage, mirrorRun: mirrors, offBedroom: offBedroom,
                             shortSide: Geometry.orientedExtents(poly)?.width ?? 0)
    }

    /// Whether an object sits in or against a room: its middle or any corner inside, or the room's middle on it.
    static func touches(_ o: ScanObject, _ poly: [Point2]) -> Bool {
        if Geometry.contains(poly, o.center) { return true }
        let ux = Point2(cos(o.rotation), sin(o.rotation)), uy = Point2(-sin(o.rotation), cos(o.rotation))
        let hw = max(0.3, o.width) / 2 + 0.15, hd = max(0.3, o.depth) / 2 + 0.15
        for (sx, sy) in [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)] {
            if Geometry.contains(poly, o.center + ux * (hw * sx) + uy * (hd * sy)) { return true }
        }
        let c = Geometry.centroid(poly) - o.center
        return abs(c.dot(ux)) <= hw && abs(c.dot(uy)) <= hd
    }

    static func bestWall(for s: ScanSurface, in floor: Floor) -> Wall? {
        var best: (Wall, Double)?
        for w in floor.walls {
            guard case let (a, b)? = floor.ends(of: w) else { continue }
            let dir = (b - a).normalized
            guard abs(dir.dot(s.axis)) > 0.85 else { continue }
            let d = Geometry.distance(from: s.center, toSegment: a, b)
            guard d < 0.4 else { continue }
            if best == nil || d < best!.1 { best = (w, d) }
        }
        return best?.0
    }

    /// A room's kind from RoomPlan's word for it and what stands in it. What stands in it wins when the two
    /// disagree: a toilet or bath makes a wet room, and a bed makes a bedroom only where no kitchen or dining
    /// setting shares the space (Dylan's townhouse: the open kitchen, living and dining was "BED 1").
    static func roomKind(section: String?, objects: [String], area: Double) -> RoomKind {
        let has = Set(objects)
        // A toilet with no bath in a room too small for a shower beside it (a powder room is up to about 3 m²) is a WC.
        if has.contains("toilet") && !has.contains("bathtub") && area < 3.2 { return .wc }
        // A toilet or bath: a bathroom, whatever the scanner called the space. A toilet at the end of a big
        // room is left to the powder-room split.
        if (has.contains("toilet") || has.contains("bathtub")) && area < 15 {
            return section == "laundryRoom" ? .laundry : .bathroom
        }
        let kitchen = ScanRoomNames.hasKitchen(objects, area: area)
        let dining = ScanRoomNames.hasDining(objects)
        let living = ScanRoomNames.hasLiving(objects)
        if has.contains("bed") && !kitchen && !dining { return .bedroom }
        switch section {
        case "bedroom":
            // RoomPlan's word stands for an empty or plainly furnished bedroom, never for a space with a
            // kitchen, a dining setting, or a big lounge in it.
            if !kitchen && !dining && !(living && area >= 20) { return .bedroom }
        case "bathroom": return .bathroom
        case "kitchen": return .kitchen
        case "diningRoom": return .dining
        case "livingRoom": return .living
        case "laundryRoom": return .laundry
        case "storage": return .wir
        default: break
        }
        if !has.isDisjoint(with: ["stove", "oven", "refrigerator", "dishwasher"]) { return .kitchen }
        if has.contains("washerDryer") { return .laundry }
        if living { return .living }
        if has.contains("table") { return .dining }
        if kitchen { return .kitchen }
        if has.contains("stairs") { return .stairs }
        return .other
    }

    /// Groups points closer than `tol`, returning each group's average and each point's group.
    static func clusterPoints(_ pts: [Point2], tol: Double) -> (centers: [Point2], index: [Int]) {
        var parent = Array(pts.indices)
        func find(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        for i in pts.indices {
            for j in (i + 1)..<max(i + 1, pts.count) where pts[i].distance(to: pts[j]) <= tol {
                let a = find(i), b = find(j)
                if a != b { parent[b] = a }
            }
        }
        var groupOf: [Int: Int] = [:]
        var sums: [Point2] = []
        var counts: [Int] = []
        var index = [Int](repeating: 0, count: pts.count)
        for i in pts.indices {
            let r = find(i)
            if groupOf[r] == nil {
                groupOf[r] = sums.count
                sums.append(.zero)
                counts.append(0)
            }
            let g = groupOf[r]!
            sums[g] = sums[g] + pts[i]
            counts[g] += 1
            index[i] = g
        }
        let centers = sums.indices.map { sums[$0] / Double(counts[$0]) }
        return (centers, index)
    }
}

/// Plan symbols. Names are SF Symbols, drawn by the renderer.
public enum FixtureSymbols {
    public struct Item: Sendable, Hashable, Identifiable {
        public var id: String { symbol }
        public var symbol: String
        public var title: String
        public var width: Double
        public var depth: Double
    }

    public static let library: [Item] = [
        Item(symbol: "toilet.fill", title: "Toilet", width: 0.4, depth: 0.7),
        Item(symbol: "bathtub.fill", title: "Bath", width: 1.7, depth: 0.75),
        Item(symbol: "shower.fill", title: "Shower", width: 0.9, depth: 0.9),
        Item(symbol: "screen.glass", title: "Shower screen", width: 1.0, depth: 0.06),
        Item(symbol: "sink.fill", title: "Basin", width: 0.6, depth: 0.45),
        Item(symbol: "stove.fill", title: "Cooktop", width: 0.6, depth: 0.6),
        Item(symbol: "oven.fill", title: "Oven", width: 0.6, depth: 0.6),
        Item(symbol: "refrigerator.fill", title: "Fridge", width: 0.9, depth: 0.7),
        Item(symbol: "dishwasher.fill", title: "Dishwasher", width: 0.6, depth: 0.6),
        Item(symbol: "washer.fill", title: "Washer", width: 0.6, depth: 0.6),
        Item(symbol: "dryer.fill", title: "Dryer", width: 0.6, depth: 0.6),
        Item(symbol: "fireplace.fill", title: "Fireplace", width: 1.2, depth: 0.5),
        Item(symbol: "steps.level", title: "Steps", width: 1.2, depth: 0.84),
        Item(symbol: "garden.zen", title: "Zen garden", width: 2.0, depth: 1.2),
        Item(symbol: "garden.indoor", title: "Indoor garden", width: 2.0, depth: 1.2),
        Item(symbol: "wine.wall", title: "Wine wall", width: 2.0, depth: 0.4),
        Item(symbol: "water.feature", title: "Water feature", width: 1.5, depth: 0.8),
        Item(symbol: "bench.builtin", title: "Built-in bench", width: 1.8, depth: 0.5),
        Item(symbol: "bench.island", title: "Island bench", width: 2.4, depth: 1.0),
        Item(symbol: "sink.kitchen", title: "Kitchen sink", width: 0.9, depth: 0.5),
        Item(symbol: "vanity.double", title: "Double vanity", width: 1.5, depth: 0.5),
        Item(symbol: "bar.builtin", title: "Bar", width: 2.0, depth: 0.6),
        Item(symbol: "skylight", title: "Skylight", width: 0.8, depth: 1.2),
        Item(symbol: "shape.rect", title: "Rectangle", width: 1.5, depth: 1.0),
        Item(symbol: "shape.ellipse", title: "Circle", width: 1.0, depth: 1.0),
        Item(symbol: "shape.line", title: "Line", width: 2.0, depth: 0.3),
        Item(symbol: "stairs", title: "Stairs", width: 1.0, depth: 3.0),
        Item(symbol: "stairs.down", title: "Stairs down", width: 1.0, depth: 3.0),
        Item(symbol: "stairs.spiral", title: "Spiral stairs", width: 1.6, depth: 1.6),
        Item(symbol: "lift", title: "Lift", width: 1.4, depth: 1.6),
        Item(symbol: "bed.double.fill", title: "Bed", width: 1.53, depth: 2.03),
        Item(symbol: "sofa.fill", title: "Sofa", width: 2.1, depth: 0.9),
        Item(symbol: "table.furniture.fill", title: "Table", width: 1.8, depth: 0.9),
        Item(symbol: "chair.fill", title: "Chair", width: 0.5, depth: 0.5),
        Item(symbol: "tv.fill", title: "TV", width: 1.4, depth: 0.3),
        Item(symbol: "cabinet.fill", title: "Cupboard", width: 1.2, depth: 0.6),
        Item(symbol: "robe.builtin", title: "Robe", width: 1.8, depth: 0.6),
        Item(symbol: "pantry.builtin", title: "Pantry", width: 0.9, depth: 0.6),
        Item(symbol: "linen.builtin", title: "Linen", width: 0.9, depth: 0.5),
        Item(symbol: "store.builtin", title: "Store", width: 1.2, depth: 0.6),
        Item(symbol: "joinery.builtin", title: "Joinery", width: 1.2, depth: 0.6),
        Item(symbol: "car.fill", title: "Car", width: 1.9, depth: 4.6),
        Item(symbol: "tree.fill", title: "Tree", width: 2.5, depth: 2.5),
        Item(symbol: "fan.ceiling.fill", title: "Ceiling fan", width: 1.2, depth: 1.2),
        Item(symbol: "air.conditioner.horizontal.fill", title: "Air con", width: 0.9, depth: 0.3),
        Item(symbol: "location.north.fill", title: "North arrow", width: 0.8, depth: 0.8),
    ] + CommercialFixtures.items

    public static func item(_ symbol: String) -> Item? { library.first { $0.symbol == symbol } }

    /// Built-in fittings. Everything else in the library is furniture.
    public static let fixtures: Set<String> = [
        "toilet.fill", "bathtub.fill", "shower.fill", "sink.fill", "stove.fill", "oven.fill", "refrigerator.fill",
        "dishwasher.fill", "washer.fill", "dryer.fill", "fireplace.fill", "stairs", "stairs.down", "steps.level", "garden.zen", "garden.indoor", "wine.wall", "water.feature", "bench.builtin", "bench.island", "sink.kitchen", "vanity.double", "bar.builtin", "skylight", "shape.rect", "shape.ellipse", "shape.line", "air.conditioner.horizontal.fill",
        "fan.ceiling.fill", "cabinet.fill", "robe.builtin", "pantry.builtin", "linen.builtin", "store.builtin", "joinery.builtin",
        "landing.stair", "screen.glass", "stairs.turn",
    ]

    /// Built-in joinery: drawn as a light grey box with its name, not as loose furniture.
    public static let builtIns: [String] = ["robe.builtin", "cabinet.fill", "pantry.builtin", "linen.builtin", "store.builtin", "joinery.builtin"]
    public static func isBuiltIn(_ symbol: String) -> Bool { builtIns.contains(symbol) }

    /// The word printed on a built-in, when it fits. Kitchen joinery prints none.
    public static func builtInLabel(_ symbol: String) -> String? {
        switch symbol {
        case "robe.builtin": return "ROBE"
        case "cabinet.fill": return "CUPBOARDS"
        case "pantry.builtin": return "PANTRY"
        case "linen.builtin": return "LINEN"
        case "store.builtin": return "STORE"
        default: return nil
        }
    }

    /// What a storage unit the scanner saw most likely is, from the room it stands in.
    public static func builtIn(inRoomOf kind: RoomKind?) -> String {
        switch kind {
        case .bedroom, .wir: return "robe.builtin"
        case .kitchen, .dining: return "joinery.builtin"
        case .laundry, .bathroom, .ensuite, .living, .family, .study: return "cabinet.fill"
        case .garage, .storage: return "store.builtin"
        default: return "cabinet.fill"
        }
    }

    /// Part of the building, drawn whatever the two switches say: stairs, steps, a lift, a tree in the
    /// garden and the north arrow. Neither switch lists them, so neither hides them.
    /// Kitchen benches and every cupboard are part of the building too (F13): "Fixed items" off never hides them.
    public static let alwaysShown: Set<String> = ["stairs", "stairs.down", "stairs.spiral", "stairs.turn", "landing.stair", "steps.level", "lift",
                                                  "tree.fill", "location.north.fill",
                                                  "bench.builtin", "bench.island", "sink.kitchen", "bar.builtin",
                                                  "cabinet.fill", "robe.builtin", "pantry.builtin", "linen.builtin", "store.builtin",
                                                  "joinery.builtin", "screen.glass"]

    /// Things the agent may want to hide: beds, sofas, tables, desks, cars.
    public static func isFurniture(_ symbol: String) -> Bool {
        !fixtures.contains(symbol) && !CommercialFixtures.fixed.contains(symbol) && symbol != "location.north.fill"
    }

    /// RoomPlan's object categories as plan symbols.
    public static func symbol(forScanCategory c: String) -> String? {
        switch c {
        case "bed": return "bed.double.fill"
        case "sofa": return "sofa.fill"
        case "table": return "table.furniture.fill"
        case "chair": return "chair.fill"
        case "television": return "tv.fill"
        case "storage": return "cabinet.fill"
        case "toilet": return "toilet.fill"
        case "bathtub": return "bathtub.fill"
        case "sink": return "sink.fill"
        case "stove": return "stove.fill"
        case "oven": return "oven.fill"
        case "refrigerator": return "refrigerator.fill"
        case "dishwasher": return "dishwasher.fill"
        case "washerDryer": return "washer.fill"
        case "fireplace": return "fireplace.fill"
        case "stairs": return "stairs"
        case StairShelves.shelvesCategory: return "pantry.builtin"
        case "landing": return "landing.stair"
        default: return nil
        }
    }
}

// MARK: - Raw stretches

/// Each stretch of the walk as RoomPlan gave it (`beleef.rawStretches`: {room, level, part}), in the camera's own
/// world coordinates. Apple's StructureBuilder joins the stretches of a part into one structure, and on 8 Short St
/// it turned one stretch of the first floor 35° and moved it up to 7.7 m while the walk itself never drifted
/// (relocalised 0, every raw stretch square to the others). So a joined structure is checked against the raw
/// stretches it came from, wall by wall (same RoomPlan identifiers), and where it disagrees it is made again
/// from the raw stretches, which never turn. Scraps (a stretch of a wall or two at the top of the stairs) are left out.
public enum RawStretches {
    public struct Stretch {
        public var data: ScanData
        public var level: Int?
        public var part: Int?
        public var ids: Set<UUID>
        public var wallLength: Double
        /// How far this stretch was turned (degrees) to put it back where the LiDAR mesh saw it, when RoomPlan
        /// gave it in other axes (`fitToMesh`). Nil when it was left as it came.
        public var fittedTurn: Double? = nil
        /// Share of its walls on the LiDAR mesh's walls (after `fitToMesh`). Nil when there is no mesh to check.
        public var meshFit: Double? = nil
        /// How far it was moved to join it on a door it shares with a placed stretch (`anchorOnDoors`), if it was.
        public var doorAnchor: (degrees: Double, metres: Double)? = nil
        /// How far it was turned (degrees) and moved (metres) because it was scanned after the phone lost its heading
        /// (`refitDrifted`). Nil when it was left as it came.
        public var reframed: (degrees: Double, metres: Double)? = nil

        public init(data: ScanData, level: Int?, part: Int?, ids: Set<UUID>, wallLength: Double) {
            self.data = data
            self.level = level
            self.part = part
            self.ids = ids
            self.wallLength = wallLength
        }
    }

    /// A stretch too small to join: under 2 m of wall, or two walls or fewer under 3 m.
    public static func isScrap(_ s: Stretch) -> Bool {
        let walls = s.data.surfaces.filter { $0.kind == .wall }
        return s.wallLength < 2 || (walls.count <= 2 && s.wallLength < 3)
    }

    public static func read(_ raw: [[String: Any]]) -> [Stretch] {
        raw.compactMap { item -> Stretch? in
            guard let room = item["room"] as? [String: Any] else { return nil }
            var data = ScanData()
            ScanParser.read(room, into: &data)
            let walls = data.surfaces.filter { $0.kind == .wall }
            return Stretch(data: data, level: (item["level"] as? NSNumber)?.intValue, part: (item["part"] as? NSNumber)?.intValue,
                           ids: Set(walls.compactMap(\.identifier)), wallLength: walls.reduce(0.0) { $0 + $1.width })
        }
    }

    /// How far `built` sits from `raw` on the walls they share (same identifier): the middle turn in degrees
    /// (walls are lines, so 0–90) and the middle shift in metres. Nil when they share no wall.
    public static func disagreement(_ built: [ScanSurface], _ raw: [ScanSurface]) -> (degrees: Double, metres: Double, shared: Int)? {
        var byID: [UUID: ScanSurface] = [:]
        for s in raw where s.kind == .wall { if let id = s.identifier { byID[id] = s } }
        var turns: [Double] = [], shifts: [Double] = []
        for b in built where b.kind == .wall {
            guard let id = b.identifier, let r = byID[id] else { continue }
            var d = abs(atan2(b.axis.cross(r.axis), b.axis.dot(r.axis))) * 180 / Double.pi
            if d > 90 { d = 180 - d }
            turns.append(d)
            shifts.append(b.center.distance(to: r.center))
        }
        guard !turns.isEmpty else { return nil }
        turns.sort()
        shifts.sort()
        return (turns[turns.count / 2], shifts[shifts.count / 2], turns.count)
    }

    /// Makes `target` again from the raw stretches it came from when it disagrees with any of them by more than
    /// 5° or half a metre. Walls of glass the user marked and rooms the user named stay. Returns a note, or nil.
    static func rejoin(_ target: inout ScanData, stretches: [Stretch], claimed: inout Set<Int>, name: String,
                       build: [Stretch]? = nil) -> String? {
        let mine = Set(target.surfaces.compactMap(\.identifier))
        let matched = stretches.indices.filter { !claimed.contains($0) && !stretches[$0].ids.isDisjoint(with: mine) }
        guard !matched.isEmpty else { return nil }
        var worst = 0.0
        for i in matched {
            // A stretch put back on the mesh is always used as put back.
            if let turn = stretches[i].fittedTurn { worst = max(worst, abs(turn), 5.01) }
            // So is one moved back after the phone lost its heading.
            if let moved = stretches[i].reframed { worst = max(worst, moved.degrees, 5.01) }
            guard let d = disagreement(target.surfaces, stretches[i].data.surfaces) else { continue }
            if d.degrees > 5 || d.metres > 0.5 { worst = max(worst, d.degrees) }
            if d.metres > 0.5 { worst = max(worst, 5.01) }
        }
        for i in matched { claimed.insert(i) }
        guard worst > 0 else { return nil }
        // The same part's other stretches (not joined by Apple at all) come too, unless they are scraps.
        let parts = Set(matched.compactMap { stretches[$0].part })
        var use = matched
        for i in stretches.indices where !claimed.contains(i) && !use.contains(i) {
            if let p = stretches[i].part, parts.contains(p) { use.append(i) }
        }
        let kept = use.filter { !isScrap(stretches[$0]) }
        guard !kept.isEmpty else { return nil }
        for i in use { claimed.insert(i) }
        var surfaces = target.surfaces.filter { $0.glass && $0.identifier == nil }
        var objects: [ScanObject] = []
        var sections = target.sections.filter { $0.userName != nil }
        // Built from the stretches as joined on their shared doors, when that was done; decided on as they came.
        let source = build ?? stretches
        for i in kept {
            surfaces += source[i].data.surfaces
            objects += source[i].data.objects
            sections += source[i].data.sections
        }
        // A scrap's walls that no kept wall covers stay where they were scanned, flagged for checking: walls the
        // scanner saw are never silently thrown away (93 Clarke St).
        var unsure = 0
        for i in use where isScrap(stretches[i]) {
            let walls = uncovered(source[i].data, kept: surfaces)
            guard !walls.isEmpty else { continue }
            surfaces += walls.map { w -> ScanSurface in
                var s = w
                s.unsure = true
                return s
            }
            unsure += 1
        }
        target.surfaces = surfaces
        target.objects = objects
        target.sections = sections
        let dropped = use.count - kept.count - unsure
        let count = "\(kept.count) raw stretch" + (kept.count == 1 ? "" : "es")
        let scraps = dropped > 0 ? ", \(dropped) scrap stretch" + (dropped == 1 ? "" : "es") + " left out" : ""
        let checked = unsure > 0 ? ", \(unsure) small stretch" + (unsure == 1 ? "" : "es") + " kept as scanned for checking" : ""
        return "\(name) made again from \(count) (the joined one was turned \(Int(worst.rounded()))°)" + scraps + checked
    }

    /// Notes on each wall (main structure and pieces) which raw stretch it was scanned in, by its RoomPlan identifier.
    /// A wall no stretch lists (glass the user marked, a wall put back under a door) keeps nil.
    public static func tagStretches(_ scan: inout ScanData, raw: [[String: Any]]) {
        var owner: [UUID: Int] = [:]
        for (k, s) in read(raw).enumerated() {
            for id in s.ids where owner[id] == nil { owner[id] = k }
        }
        guard !owner.isEmpty else { return }
        func tag(_ list: inout [ScanSurface]) {
            for i in list.indices where list[i].kind == .wall {
                if let id = list[i].identifier, let k = owner[id] { list[i].stretch = k }
            }
        }
        tag(&scan.surfaces)
        for k in scan.pieces.indices { tag(&scan.pieces[k].surfaces) }
    }

    /// Checks the main structure and every piece against the raw stretches. Returns a note for each one made again.
    @discardableResult
    public static func rejoin(_ scan: inout ScanData, raw: [[String: Any]]) -> [String] {
        var stretches = read(raw)
        guard !stretches.isEmpty else { return [] }
        var claimed = Set<Int>()
        var notes: [String] = []
        if let grid = scan.meshGrid { notes += fitToMesh(&stretches, grid: grid) }
        // Stretches scanned after the phone lost its heading go back onto what was scanned before them.
        notes += refitDrifted(&stretches)
        // The LiDAR mesh was kept in the same turned axes, so on a level with a stretch moved back it no longer
        // lines up with the plan: that level's mesh is left out rather than read in the wrong place.
        if let grid = scan.meshGrid {
            let gone = Set(stretches.filter { $0.reframed != nil }.compactMap { level($0.data, in: grid)?.floorY })
            if !gone.isEmpty {
                let kept = grid.levels.filter { !gone.contains($0.floorY) }
                scan.meshGrid = kept.isEmpty ? nil : MeshGrid(cell: grid.cell, levels: kept)
                notes.append("LiDAR mesh left out on the level of the stretches moved back: it was kept in the turned axes")
            }
        }
        // Then, only to refine: stretches the mesh does not place are joined on a door they share with one it does.
        var anchored = stretches
        notes += anchorOnDoors(&anchored)
        if let note = rejoin(&scan, stretches: stretches, claimed: &claimed, name: "Main part", build: anchored) { notes.append(note) }
        var emptied = Set<Int>()
        for k in scan.pieces.indices {
            var piece = scan.pieces[k]
            // Apple's copy of a stretch that was moved back, and is already used, is not laid down a second time.
            let moved = stretches.indices.filter { claimed.contains($0) && stretches[$0].reframed != nil }.map { anchored[$0] }
            if dropMovedCopies(&piece, moved: moved) {
                scan.pieces[k] = piece
                if !piece.surfaces.contains(where: { $0.kind == .wall }) { emptied.insert(k) }
                notes.append("Part \(k + 1): its copy of the stretches moved back left out")
            }
            if let note = rejoin(&piece, stretches: stretches, claimed: &claimed, name: "Part \(k + 1)", build: anchored) {
                scan.pieces[k] = piece
                notes.append(note)
            }
        }
        if !emptied.isEmpty { scan.pieces = scan.pieces.enumerated().filter { !emptied.contains($0.offset) }.map(\.element) }
        return notes
    }
}

// MARK: - Stretches put back on the mesh

/// 8 Asimus Cct (9 Dec): after the phone went into the background and found its place again, RoomPlan gave the
/// last and biggest stretch in axes of its own: turned 24° and about 10 m off the first stretches, while the
/// LiDAR mesh (kept in the camera's own world all walk long) and the user's taps stayed where they were. Joining
/// the stretches as they came made two sets of walls 25° apart, crossing walls and rooms with no name.
/// So each raw stretch is checked against the mesh's walls; one that fits it badly is turned and moved to where
/// it fits, as long as the stretches that already fit agree on the axes and the fit is clear.
extension RawStretches {
    /// The mesh's upright surfaces (1.2 m or taller above the floor) on one level, as a lookup grid.
    struct WallMap {
        var minX = 0, minZ = 0, cols = 0, rows = 0
        var cell = 0.1
        var hits: [Bool] = []

        init(level: MeshGrid.Level, cell: Double, reach: Int) {
            self.cell = cell
            minX = level.minX
            minZ = level.minZ
            cols = level.cols
            rows = level.rows
            var tall = [Bool](repeating: false, count: cols * rows)
            for i in 0..<min(tall.count, level.tops.count) where level.tops[i] >= 12 { tall[i] = true }
            hits = tall
            guard reach > 0 else { return }
            for r in 0..<rows {
                for c in 0..<cols where tall[r * cols + c] {
                    for dr in -reach...reach {
                        for dc in -reach...reach {
                            let rr = r + dr, cc = c + dc
                            if rr >= 0, cc >= 0, rr < rows, cc < cols { hits[rr * cols + cc] = true }
                        }
                    }
                }
            }
        }

        func hit(_ x: Double, _ z: Double) -> Bool {
            let c = Int((x / cell).rounded(.down)) - minX, r = Int((z / cell).rounded(.down)) - minZ
            guard c >= 0, r >= 0, c < cols, r < rows else { return false }
            return hits[r * cols + c]
        }

        var lowX: Double { Double(minX) * cell }
        var lowZ: Double { Double(minZ) * cell }
        var highX: Double { Double(minX + cols) * cell }
        var highZ: Double { Double(minZ + rows) * cell }
    }

    /// Points along the walls, `step` apart.
    static func samples(_ data: ScanData, step: Double) -> [Point2] {
        var out: [Point2] = []
        for w in data.surfaces where w.kind == .wall {
            let n = max(1, Int((w.width / step).rounded(.up)))
            for k in 0...n { out.append(w.a + (w.b - w.a) * (Double(k) / Double(n))) }
        }
        return out
    }

    /// Share of the points on the mesh's walls once turned by `angle` about `pivot` and moved by `shift`.
    static func score(_ pts: [Point2], _ map: WallMap, angle: Double, pivot: Point2, shift: Point2) -> Double {
        guard !pts.isEmpty else { return 0 }
        let c = cos(angle), s = sin(angle)
        var n = 0
        for p in pts {
            let dx = p.x - pivot.x, dz = p.y - pivot.y
            if map.hit(c * dx - s * dz + shift.x, s * dx + c * dz + shift.y) { n += 1 }
        }
        return Double(n) / Double(pts.count)
    }

    /// The walls' main direction in radians, 0..<π/2, weighted by length.
    static func axis(_ data: ScanData) -> Double? {
        var sx = 0.0, sy = 0.0
        for w in data.surfaces where w.kind == .wall {
            let a = atan2(w.axis.y, w.axis.x) * 4
            sx += cos(a) * w.width
            sy += sin(a) * w.width
        }
        guard abs(sx) + abs(sy) > 1e-9 else { return nil }
        var a = atan2(sy, sx) / 4
        while a < 0 { a += Double.pi / 2 }
        return a.truncatingRemainder(dividingBy: Double.pi / 2)
    }

    /// The stretch turned by `angle` about `pivot`, then moved so the pivot lands on `to`.
    static func moved(_ data: ScanData, angle: Double, pivot: Point2, to: Point2) -> ScanData {
        let c = cos(angle), s = sin(angle)
        func place(_ p: Point2) -> Point2 {
            let dx = p.x - pivot.x, dz = p.y - pivot.y
            return Point2(c * dx - s * dz + to.x, s * dx + c * dz + to.y)
        }
        func turn(_ v: Point2) -> Point2 { Point2(c * v.x - s * v.y, s * v.x + c * v.y) }
        var out = data
        for i in out.surfaces.indices {
            out.surfaces[i].center = place(out.surfaces[i].center)
            out.surfaces[i].axis = turn(out.surfaces[i].axis)
        }
        for i in out.objects.indices {
            out.objects[i].center = place(out.objects[i].center)
            out.objects[i].rotation += angle
        }
        for i in out.sections.indices { out.sections[i].center = place(out.sections[i].center) }
        return out
    }

    static func level(_ data: ScanData, in grid: MeshGrid) -> MeshGrid.Level? {
        let feet = data.surfaces.filter { $0.kind == .wall }.map { $0.centerY - $0.height / 2 }.sorted()
        if !feet.isEmpty, let l = grid.level(nearFloorY: feet[feet.count / 2]) { return l }
        return grid.levels.count == 1 ? grid.levels.first : nil
    }

    /// Puts back on the LiDAR mesh each stretch that RoomPlan gave in axes of its own. A stretch that fits the
    /// mesh as it is (60% of its walls on the mesh's walls) is left alone and gives the axes; one that fits badly
    /// (under 40%) is tried turned to those axes (each quarter turn, ±4°) and moved anywhere over the mesh, and is
    /// put where 75% or more of it fits. Returns a note for each stretch put back.
    static func fitToMesh(_ stretches: inout [Stretch], grid: MeshGrid) -> [String] {
        var notes: [String] = []
        var maps: [Double: (fine: WallMap, coarse: WallMap)] = [:]
        func mapsFor(_ l: MeshGrid.Level) -> (fine: WallMap, coarse: WallMap) {
            if let m = maps[l.floorY] { return m }
            let m = (fine: WallMap(level: l, cell: grid.cell, reach: 1), coarse: WallMap(level: l, cell: grid.cell, reach: 2))
            maps[l.floorY] = m
            return m
        }
        var fits: [Int: Double] = [:]
        var refAxes: [Double] = []
        for i in stretches.indices where !isScrap(stretches[i]) {
            guard let l = level(stretches[i].data, in: grid) else { continue }
            let pts = samples(stretches[i].data, step: 0.1)
            let s = score(pts, mapsFor(l).fine, angle: 0, pivot: .zero, shift: .zero)
            fits[i] = s
            stretches[i].meshFit = s
            if s >= 0.6, let a = axis(stretches[i].data) { refAxes.append(a) }
        }
        guard !refAxes.isEmpty else { return [] }
        let quarter = Double.pi / 2, degree = Double.pi / 180
        for i in stretches.indices {
            guard let before = fits[i], before < 0.4, stretches[i].wallLength >= 6,
                  let own = axis(stretches[i].data), let l = level(stretches[i].data, in: grid) else { continue }
            let m = mapsFor(l)
            let fine = samples(stretches[i].data, step: 0.1)
            let coarse = samples(stretches[i].data, step: 0.3)
            let pivot = fine.reduce(Point2.zero) { $0 + $1 } / Double(fine.count)
            // Turns to try: onto each fitting stretch's axes, every quarter turn, a few degrees either way.
            var bases: [Double] = []
            for r in refAxes {
                for k in 0..<4 {
                    let b = r - own + Double(k) * quarter
                    if !bases.contains(where: { abs(remainder($0 - b, 2 * Double.pi)) < 3 * degree }) { bases.append(b) }
                }
            }
            var best = (score: 0.0, angle: 0.0, to: Point2.zero)
            for b in bases {
                for off in stride(from: -4.0, through: 4.0, by: 2.0) {
                    let angle = b + off * degree
                    var x = m.coarse.lowX
                    while x <= m.coarse.highX {
                        var z = m.coarse.lowZ
                        while z <= m.coarse.highZ {
                            let s = score(coarse, m.coarse, angle: angle, pivot: pivot, shift: Point2(x, z))
                            if s > best.score { best = (s, angle, Point2(x, z)) }
                            z += 0.3
                        }
                        x += 0.3
                    }
                }
            }
            guard best.score > 0 else { continue }
            var sharp = (score: score(fine, m.fine, angle: best.angle, pivot: pivot, shift: best.to), angle: best.angle, to: best.to)
            let start = sharp
            for da in stride(from: -1.5, through: 1.5, by: 0.25) {
                for dx in stride(from: -0.3, through: 0.3, by: 0.05) {
                    for dz in stride(from: -0.3, through: 0.3, by: 0.05) {
                        let angle = start.angle + da * degree, to = start.to + Point2(dx, dz)
                        let s = score(fine, m.fine, angle: angle, pivot: pivot, shift: to)
                        if s > sharp.score { sharp = (s, angle, to) }
                    }
                }
            }
            guard sharp.score >= 0.75, sharp.score - before >= 0.3 else { continue }
            stretches[i].data = moved(stretches[i].data, angle: sharp.angle, pivot: pivot, to: sharp.to)
            var turn = remainder(sharp.angle, 2 * Double.pi) / degree
            stretches[i].fittedTurn = turn
            stretches[i].meshFit = sharp.score
            turn = abs(turn)
            let shift = sharp.to.distance(to: pivot)
            notes.append(String(format: "Stretch %d put back where the LiDAR mesh saw it (RoomPlan gave it turned %.0f° and %.1f m off; %.0f%% of its walls on the mesh, was %.0f%%)",
                                i + 1, turn, shift, sharp.score * 100, before * 100))
        }
        return notes
    }
}

// MARK: - Stretches joined on a shared door

/// A door between two rooms is seen by the stretch of each room: the same width, in the same wall, from either
/// side. When a stretch the LiDAR mesh does not place (or there is no mesh) holds such a door with a stretch that is
/// placed, the door pair says how the two join: the door walls' directions give the turn, the door centres the
/// move, and the two faces of the wall stay one wall's thickness apart. Used only to refine: it runs after
/// `fitToMesh`, never moves a stretch the mesh placed, needs every door pair it finds to agree (within 5° and
/// 15 cm), and keeps the move only when the stretch's walls then sit better on the placed ones.
extension RawStretches {
    public static let doorWidthMatch = 0.10
    public static let doorReach = 0.6
    public static let doorTurnLimit = 15.0
    public static let wallThickness = 0.12

    /// A rigid move: turned by `angle` (radians) about `pivot`, then moved so the pivot lands on `to`.
    public struct Move: Equatable, Sendable {
        public var angle: Double
        public var pivot: Point2
        public var to: Point2

        public func apply(_ p: Point2) -> Point2 {
            let c = cos(angle), s = sin(angle), d = p - pivot
            return Point2(c * d.x - s * d.y + to.x, s * d.x + c * d.y + to.y)
        }
    }

    static func doors(_ data: ScanData) -> [ScanSurface] {
        data.surfaces.filter { $0.kind == .door || $0.kind == .opening }
    }

    /// The middle of the stretch's walls within 3 m of a door: which side of the door the stretch's room is on.
    static func roomSide(of data: ScanData, near door: ScanSurface) -> Point2? {
        let near = samples(data, step: 0.2).filter { $0.distance(to: door.center) < 3 && $0.distance(to: door.center) > 0.2 }
        guard !near.isEmpty else { return nil }
        return near.reduce(Point2.zero) { $0 + $1 } / Double(near.count)
    }

    /// The move that puts `moving`'s door onto `fixed`'s: the walls' directions give the turn (the smaller of the
    /// two ways a line can be turned onto another), the centres the move, one wall's thickness apart when the two
    /// stretches saw the door from opposite sides.
    static func doorMove(fixed: ScanSurface, fixedData: ScanData, moving: ScanSurface, movingData: ScanData) -> Move {
        var angle = atan2(fixed.axis.y, fixed.axis.x) - atan2(moving.axis.y, moving.axis.x)
        angle = remainder(angle, Double.pi)
        var move = Move(angle: angle, pivot: moving.center, to: fixed.center)
        let n = fixed.axis.perpendicular
        if let f = roomSide(of: fixedData, near: fixed), let m = roomSide(of: movingData, near: moving) {
            let fs = (f - fixed.center).dot(n), ms = (move.apply(m) - fixed.center).dot(n)
            if fs * ms < 0 { move.to = fixed.center + n * (ms > 0 ? wallThickness : -wallThickness) }
        }
        return move
    }

    /// Door pairs between a stretch and the placed ones: same kind, width within 10 cm, and, as joined now, centres
    /// within 0.6 m and walls within 15°, or the walk of the stretch went through the placed door.
    static func doorPairs(_ moving: Stretch, placed: [Stretch], walk: [Point2]?) -> [(fixed: ScanSurface, fixedData: ScanData, moving: ScanSurface)] {
        var out: [(fixed: ScanSurface, fixedData: ScanData, moving: ScanSurface)] = []
        let mine = doors(moving.data)
        for p in placed {
            for f in doors(p.data) {
                let same = mine.filter { $0.kind == f.kind && abs($0.width - f.width) <= doorWidthMatch }
                var hit: ScanSurface?
                let close = same.filter { m in
                    var d = abs(atan2(m.axis.cross(f.axis), m.axis.dot(f.axis))) * 180 / Double.pi
                    if d > 90 { d = 180 - d }
                    return m.center.distance(to: f.center) <= doorReach && d <= doorTurnLimit
                }
                if close.count == 1 {
                    hit = close[0]
                } else if close.isEmpty, same.count == 1, let path = walk, path.contains(where: { $0.distance(to: f.center) < 0.5 }) {
                    // Walked through the placed door, and this stretch has one door of its size: that one.
                    hit = same[0]
                }
                if let m = hit { out.append((f, p.data, m)) }
            }
        }
        return out
    }

    /// How badly a stretch's walls sit on the placed walls: for each wall (0.8 m or longer) beside a placed wall
    /// (within 10°, overlapping, under 0.5 m apart), the gap off either face of that wall plus a centimetre a
    /// quarter-degree of turn. The mean, and how many walls were beside one. Nil mean when none were.
    static func misfit(_ data: ScanData, against placed: [ScanSurface]) -> (mean: Double?, count: Int) {
        var errs: [Double] = []
        for w in data.surfaces where w.kind == .wall && w.width >= 0.8 {
            var best: Double?
            for p in placed where p.kind == .wall && p.width >= 0.5 {
                var turn = abs(atan2(w.axis.cross(p.axis), w.axis.dot(p.axis))) * 180 / Double.pi
                if turn > 90 { turn = 180 - turn }
                guard turn <= 10 else { continue }
                let n = p.axis.perpendicular
                let gap = abs((w.center - p.center).dot(n))
                guard gap < 0.5 else { continue }
                let along = (w.center - p.center).dot(p.axis)
                guard abs(along) < (p.width + w.width) / 2 - 0.1 else { continue }
                let e = min(gap, abs(gap - wallThickness)) + turn * 0.04
                best = min(best ?? e, e)
            }
            if let e = best { errs.append(e) }
        }
        return (errs.isEmpty ? nil : errs.reduce(0, +) / Double(errs.count), errs.count)
    }

    /// Joins stretches on shared doors (see above). `walks`: where the camera went during each stretch, in the
    /// placed stretches' axes, when known. Returns a note for each stretch moved.
    @discardableResult
    public static func anchorOnDoors(_ stretches: inout [Stretch], walks: [Int: [Point2]] = [:]) -> [String] {
        var notes: [String] = []
        let usable = stretches.indices.filter { !isScrap(stretches[$0]) }
        // Placed: what the mesh put or vouches for; with no mesh, the biggest stretch of each level and part.
        var placed = Set(usable.filter { stretches[$0].fittedTurn != nil || stretches[$0].reframed != nil || (stretches[$0].meshFit ?? 0) >= 0.6 })
        var groups: [String: [Int]] = [:]
        for i in usable { groups["\(stretches[i].level ?? -1)/\(stretches[i].part ?? -1)", default: []].append(i) }
        for (_, members) in groups where !members.contains(where: { placed.contains($0) }) {
            if let big = members.max(by: { stretches[$0].wallLength < stretches[$1].wallLength }) { placed.insert(big) }
        }
        var changed = true
        while changed {
            changed = false
            for i in usable where !placed.contains(i) {
                let s = stretches[i]
                let peers = usable.filter { placed.contains($0) && stretches[$0].level == s.level && stretches[$0].part == s.part }
                let pairs = doorPairs(s, placed: peers.map { stretches[$0] }, walk: walks[i])
                guard !pairs.isEmpty else { continue }
                let moves = pairs.map { doorMove(fixed: $0.fixed, fixedData: $0.fixedData, moving: $0.moving, movingData: s.data) }
                // Every pair must say the same: within 5° and 15 cm (where the stretch's middle lands).
                let pts = samples(s.data, step: 0.3)
                guard !pts.isEmpty else { continue }
                let middle = pts.reduce(Point2.zero) { $0 + $1 } / Double(pts.count)
                let lands = moves.map { $0.apply(middle) }
                var agree = true
                for a in moves.indices {
                    for b in moves.indices where b > a {
                        let turn = abs(remainder(moves[a].angle - moves[b].angle, 2 * Double.pi)) * 180 / Double.pi
                        if turn > 5 || lands[a].distance(to: lands[b]) > 0.15 { agree = false }
                    }
                }
                guard agree, let move = moves.first else { continue }
                let degrees = abs(move.angle) * 180 / Double.pi, metres = move.apply(middle).distance(to: middle)
                guard degrees >= 0.5 || metres >= 0.03 else { continue }
                let fixedWalls = peers.flatMap { stretches[$0].data.surfaces.filter { $0.kind == .wall } }
                let before = misfit(s.data, against: fixedWalls)
                let after = moved(s.data, angle: move.angle, pivot: move.pivot, to: move.to)
                let fit = misfit(after, against: fixedWalls)
                // Only when the walls then sit better: closer than before, or beside placed walls where none were.
                guard let now = fit.mean else { continue }
                if let was = before.mean, now >= was - 0.01 || fit.count < before.count { continue }
                stretches[i].data = after
                stretches[i].doorAnchor = (degrees, metres)
                placed.insert(i)
                changed = true
                notes.append(String(format: "Stretch %d joined on a door it shares with the next (turned %.0f° and moved %.2f m)",
                                    i + 1, degrees, metres))
            }
        }
        return notes
    }
}
