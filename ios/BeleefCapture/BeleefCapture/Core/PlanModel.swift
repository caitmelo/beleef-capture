import Foundation

// The editable floor plan. Everything is in metres, in plan space (see Point2).
// Walls share corner vertices, and rooms are rings of those same vertices,
// so changing one wall moves every wall and room that touches it.

public enum RoomKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case living, dining, kitchen, family, bedroom, bathroom, ensuite, wc, laundry
    case wir, study, hallway, entry, stairs, storage, garage
    case alfresco, patio, deck, balcony, other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .living: return "Living"
        case .dining: return "Dining"
        case .kitchen: return "Kitchen"
        case .family: return "Family"
        case .bedroom: return "Bedroom"
        case .bathroom: return "Bathroom"
        case .ensuite: return "Ensuite"
        case .wc: return "WC"
        case .laundry: return "Laundry"
        case .wir: return "Walk-in robe"
        case .study: return "Study"
        case .hallway: return "Hall"
        case .entry: return "Entry"
        case .stairs: return "Stairs"
        case .storage: return "Storage"
        case .garage: return "Garage"
        case .alfresco: return "Alfresco"
        case .patio: return "Patio"
        case .deck: return "Deck"
        case .balcony: return "Balcony"
        case .other: return "Room"
        }
    }

    /// Short label printed on the plan, Australian listing style.
    public var planLabel: String {
        switch self {
        case .bedroom: return "Bed"
        case .bathroom: return "Bath"
        case .ensuite: return "Ens"
        case .wir: return "WIR"
        case .hallway: return "Hall"
        case .storage: return "Cupboard"
        default: return title
        }
    }

    /// Counted as external area (garage, outdoor living) rather than internal.
    public var isExternal: Bool {
        switch self {
        case .garage, .alfresco, .patio, .deck, .balcony: return true
        default: return false
        }
    }

    /// Every room prints its size, except passages. Tiny rooms are decided by area when the plan is built.
    public var showsSizeByDefault: Bool {
        switch self {
        case .hallway, .stairs, .entry, .storage: return false
        default: return true
        }
    }
}

public struct Vertex: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var position: Point2

    public init(id: UUID = UUID(), position: Point2) {
        self.id = id
        self.position = position
    }
}

public struct Wall: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var start: UUID
    public var end: UUID
    /// Drawn thickness. A scan measures wall faces, not thickness, so this is a drawing choice.
    public var thickness: Double
    public var height: Double
    /// Where the user dragged this wall's length label, from the wall's midpoint, in metres.
    /// Zero means "place it automatically".
    public var labelOffset: Point2
    /// Filled in by the app to close a gap the scan left. A guess until the user confirms it.
    public var isAssumed: Bool
    /// An invisible line that splits an open-plan space into rooms for names and sizes. It is never
    /// drawn on a finished plan. Optional so homes saved before this existed still load.
    public var divider: Bool?

    public var isDivider: Bool {
        get { divider ?? false }
        set { divider = newValue ? true : nil }
    }

    /// "glass" for a glass wall or a fixed floor-to-ceiling window. Nil is an ordinary solid wall.
    /// Optional so homes saved before this existed still load.
    public var material: String?
    /// A wall of glass: a real edge of the room, drawn as a fine double line.
    public var isGlass: Bool {
        get { material == "glass" }
        set { material = newValue ? "glass" : nil }
    }

    public init(id: UUID = UUID(), start: UUID, end: UUID, thickness: Double = 0.11, height: Double = 2.7,
                labelOffset: Point2 = .zero, isAssumed: Bool = false) {
        self.id = id
        self.start = start
        self.end = end
        self.thickness = thickness
        self.height = height
        self.labelOffset = labelOffset
        self.isAssumed = isAssumed
    }

    /// The height the wall stands on in the scan's own axes, metres. Lets a sunken or raised room be
    /// told from the rest of its level. Optional so homes saved before this existed still load.
    public var baseHeight: Double?
    /// The wall's real thickness, when the scan saw both of its faces: the gap between them, in
    /// metres. The wall's line then runs down its middle, and rooms are measured to its faces.
    /// Nil when only one face was seen (the line is that face) or the wall was drawn by hand.
    public var scanThickness: Double?
    /// RoomPlan's confidence in the surface this wall was drawn from: 0 low, 1 medium, 2 high. Nil for a
    /// wall drawn by hand or a scan made before this was kept. Walls the scanner was sure of (medium or
    /// high) are never taken away or moved by an automatic step (see FaithfulGuard).
    public var scanConfidence: Int?
    /// One of the short walls a curved wall (RoomPlan's curved surface) is drawn with: kept round, never
    /// squared. Nil for a straight wall. Optional so homes saved before this existed still load.
    public var curved: Bool?

    enum CodingKeys: String, CodingKey { case id, start, end, thickness, height, labelOffset, isAssumed, divider, material, baseHeight, scanThickness, scanConfidence, curved }

    // Homes saved before label dragging have no labelOffset.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        start = try c.decode(UUID.self, forKey: .start)
        end = try c.decode(UUID.self, forKey: .end)
        thickness = try c.decodeIfPresent(Double.self, forKey: .thickness) ?? 0.11
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 2.7
        labelOffset = try c.decodeIfPresent(Point2.self, forKey: .labelOffset) ?? .zero
        isAssumed = try c.decodeIfPresent(Bool.self, forKey: .isAssumed) ?? false
        divider = try c.decodeIfPresent(Bool.self, forKey: .divider)
        material = try c.decodeIfPresent(String.self, forKey: .material)
        baseHeight = try c.decodeIfPresent(Double.self, forKey: .baseHeight)
        scanThickness = try c.decodeIfPresent(Double.self, forKey: .scanThickness)
        scanConfidence = try c.decodeIfPresent(Int.self, forKey: .scanConfidence)
        curved = try c.decodeIfPresent(Bool.self, forKey: .curved)
    }
}

public enum OpeningKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case door, doubleDoor, slidingDoor, window, opening

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .door: return "Door"
        case .doubleDoor: return "Double door"
        case .slidingDoor: return "Sliding door"
        case .window: return "Window"
        case .opening: return "Opening"
        }
    }

    public var defaultWidth: Double {
        switch self {
        case .door: return 0.82
        case .doubleDoor: return 1.64
        case .slidingDoor: return 2.1
        case .window: return 1.2
        case .opening: return 0.9
        }
    }

    public var defaultHeight: Double { self == .window ? 1.2 : 2.04 }
    public var defaultSill: Double { self == .window ? 0.9 : 0 }
}

public struct Opening: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var wallID: UUID
    public var kind: OpeningKind
    /// Distance from the wall's start vertex to the centre of the opening.
    public var offset: Double
    public var width: Double
    public var height: Double
    public var sill: Double
    /// Door swings to the other side of the wall.
    public var flipSide: Bool
    /// Hinge at the end nearer the wall's end vertex.
    public var hingeAtEnd: Bool
    /// A door that is neither hinged nor a plain slider: "bifold" (folding panels) or "pocket"
    /// (slides into the wall). Nil for every other door. Optional so older homes still load.
    public var leaf: String?

    /// A glass door (hinged or sliding): drawn with its swing or slide and a line of glass across it.
    public var isGlassDoor: Bool {
        get { leaf == "glass" }
        set { leaf = newValue ? "glass" : (leaf == "glass" ? nil : leaf) }
    }

    public init(id: UUID = UUID(), wallID: UUID, kind: OpeningKind, offset: Double, width: Double? = nil,
                height: Double? = nil, sill: Double? = nil, flipSide: Bool = false, hingeAtEnd: Bool = false) {
        self.id = id
        self.wallID = wallID
        self.kind = kind
        self.offset = offset
        self.width = width ?? kind.defaultWidth
        self.height = height ?? kind.defaultHeight
        self.sill = sill ?? kind.defaultSill
        self.flipSide = flipSide
        self.hingeAtEnd = hingeAtEnd
    }

    /// How the opening is drawn. A hinged door can't be wider than about 1.1 m: a wider one is a pair
    /// of doors, and wider again is a sliding door, so no arc sweeps half way across a room.
    public var drawnKind: OpeningKind { Opening.sensibleKind(kind, width: width) }

    public static func sensibleKind(_ kind: OpeningKind, width: Double) -> OpeningKind {
        switch kind {
        case .door: return width > 1.9 ? .slidingDoor : (width > 1.1 ? .doubleDoor : .door)
        case .doubleDoor: return width > 2.2 ? .slidingDoor : .doubleDoor
        default: return kind
        }
    }
}

public struct Room: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var kind: RoomKind
    /// Corner vertices in order around the room.
    public var vertexIDs: [UUID]
    public var showSize: Bool
    /// Label position relative to the room's centre.
    public var labelOffset: Point2
    /// Set when the app had to fill in one of this room's walls because the scanner couldn't
    /// complete it. Optional so homes saved before this existed still load.
    public var approximate: Bool?
    /// The size the user typed for this room (length, width), shown exactly as typed while the room
    /// still measures that. Optional so homes saved before this existed still load.
    public var typedSize: [Double]?
    /// An area drawn by hand that was not scanned or needs no size, such as a garage under the stairs.
    /// Optional so homes saved before this existed still load.
    public var section: Bool?
    /// What the room is in commercial premises (a `CommercialKind`), and whether it is left out of the
    /// net lettable area. Optional so homes saved before this existed still load.
    public var commercialKind: String?
    public var nlaExcluded: Bool?

    /// A section the user has switched off: a dashed outline in the editor, left off every export.
    /// Optional so homes saved before this existed still load.
    public var hidden: Bool?
    public var isHiddenOnPlan: Bool { isSection && hidden == true }
    /// A balcony, deck or courtyard walked or tapped out with the camera: an area with no walls of
    /// its own, drawn in the outdoor style with its size. Optional so older homes still load.
    public var outdoorArea: Bool?
    public var isOutdoorArea: Bool { isSection && outdoorArea == true }
    /// Open to the level below (a void over the stairs or a double-height room). Not counted as floor area.
    /// How far the printed name is turned, radians clockwise. Nil prints it level.
    public var nameTurn: Double?
    public var voidSpace: Bool?
    /// The user's own answer to "Count in Internal Size" for a hand-added room. Nil: go by its kind.
    public var countInInternal: Bool?
    /// How far this room's floor sits above (+) or below (−) the level's main floor, in metres: a
    /// sunken lounge is about −0.5. Nil when it is level. Optional so older homes still load.
    public var floorOffset: Double?
    /// A raked (sloped) ceiling's lowest and highest height in metres, set from the scan's wall heights.
    /// Nil for a flat ceiling. Optional so older homes still load.
    public var rakedCeiling: [Double]?
    /// A room nobody could get into, drawn hatched behind its door: the date it was marked (yyyy-MM-dd).
    /// Nil for every other room. Optional so older homes still load. See NotAccessed.
    public var notAccessed: String?
    public var isVoid: Bool { voidSpace == true || (isSection && kind == .other && name.trimmingCharacters(in: .whitespaces).lowercased() == "void") }

    public var isSection: Bool {
        get { section ?? false }
        set { section = newValue ? true : nil }
    }

    /// The room's size is an estimate: the scanner couldn't complete it.
    public var isApproximate: Bool {
        get { approximate ?? false }
        set { approximate = newValue ? true : nil }
    }

    public init(id: UUID = UUID(), name: String, kind: RoomKind, vertexIDs: [UUID],
                showSize: Bool? = nil, labelOffset: Point2 = .zero) {
        self.id = id
        self.name = name
        self.kind = kind
        self.vertexIDs = vertexIDs
        self.showSize = showSize ?? kind.showsSizeByDefault
        self.labelOffset = labelOffset
    }
}

/// A fixture or furniture symbol placed on the plan.
public struct PlacedIcon: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var symbol: String
    public var position: Point2
    /// Radians, clockwise on the page.
    public var rotation: Double
    /// Width and depth on the plan, in metres.
    public var width: Double
    public var depth: Double
    /// Added by hand while its kind was switched off, so it shows whatever the Fixtures and
    /// Furniture switches say. Optional so homes saved before this existed still load.
    public var pinned: Bool?
    /// A drawn shape's fill: "none", "white", "light" or "dark". Only shapes use it.
    public var fill: String?
    /// A drawn shape's outline: "thin", "thick" or "dashed".
    public var outline: String?
    /// Turn of a built-in's printed name, in radians on the page, when the user has set it. Nil: upright.
    public var nameTurn: Double?
    /// Put in by the app, not seen by the scanner (a shower RoomPlan can't see): worth a glance,
    /// never asked about. Optional so older homes still load.
    public var guessed: Bool?
    /// Where it came from: "scan", "video" or "user", so a false built-in can be traced. Nil on
    /// homes saved before this existed.
    public var source: String?
    /// RoomPlan's confidence when it came from the scan: 0 low, 1 medium, 2 high.
    public var confidence: Int?
    /// Drawn mirrored left to right: the turn of a flight of stairs ("stairs.turn") that turns left as it
    /// climbs. Nil (not mirrored) on everything else, and on homes saved before this existed.
    public var mirrored: Bool?

    /// A rectangle, ellipse or line drawn by hand, not a fixture.
    public var isShape: Bool { symbol.hasPrefix("shape.") }

    /// Placed by the user (by hand, or kept when its kind was switched off).
    public var isByUser: Bool { pinned == true || source == "user" }

    /// Whether this icon is drawn under the plan's two switches: "Fixed items" and "Movable furniture".
    /// Stairs, a lift and the north arrow are part of the building and always drawn.
    public func isShown(fixtures: Bool, furniture: Bool) -> Bool {
        if pinned == true || isShape || FixtureSymbols.alwaysShown.contains(symbol) { return true }
        return FixtureSymbols.isFurniture(symbol) ? furniture : fixtures
    }

    public init(id: UUID = UUID(), symbol: String, position: Point2, rotation: Double = 0, width: Double, depth: Double) {
        self.id = id
        self.symbol = symbol
        self.position = position
        self.rotation = rotation
        self.width = width
        self.depth = depth
    }
}

/// Free text on the plan.
public struct TextLabel: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var text: String
    public var position: Point2
    /// Cap height on the plan, in metres, so text scales with the drawing.
    public var size: Double
    public var rotation: Double

    public init(id: UUID = UUID(), text: String, position: Point2, size: Double = 0.28, rotation: Double = 0) {
        self.id = id
        self.text = text
        self.position = position
        self.size = size
        self.rotation = rotation
    }
}

/// A measurement line the user adds. Its length is always computed, never typed.
public struct DimensionLine: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var start: Point2
    public var end: Point2
    /// Distance the line is drawn off to the side, in metres.
    public var offset: Double

    public init(id: UUID = UUID(), start: Point2, end: Point2, offset: Double = 0.3) {
        self.id = id
        self.start = start
        self.end = end
        self.offset = offset
    }

    public var length: Double { start.distance(to: end) }
}

/// A part of a scan that lost its place and couldn't be fitted back by itself.
public struct LoosePiece: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var floor: Floor
    /// The level it belongs on.
    public var level: Int
    public init(id: UUID = UUID(), floor: Floor, level: Int) {
        self.id = id
        self.floor = floor
        self.level = level
    }
}

public struct Floor: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var level: Int
    public var vertices: [Vertex]
    public var walls: [Wall]
    public var openings: [Opening]
    public var rooms: [Room]
    public var icons: [PlacedIcon]
    public var labels: [TextLabel]
    public var dimensions: [DimensionLine]
    /// What the app worked out from the LiDAR mesh (a balcony, glass, a void) and is waiting for a
    /// keep-or-remove on. Nil until the mesh has been looked at. Optional so older homes still load.
    public var checks: [PlanCheck]? = nil
    /// Which building this level belongs to when the home has more than one ("Granny Flat").
    /// Nil is the main house.
    public var building: String?
    /// Words for under this level on the sheet, set on a copy just before drawing. Never saved with a value.
    public var captionOnSheet: String?
    /// Where the user dragged this level on the sheet, as a fraction of the plan area. Nil where the
    /// sheet put it. Optional so older homes still load.
    public var sheetOffset: Point2? = nil
    /// "Use it anyway": the user chose this level although it did not scan well. Optional so older homes still load.
    public var scanAccepted: Bool? = nil
    /// True when the level was drawn in the "Apple walls" mode (`PlanMode.appleWalls`): Apple's walls, doors and
    /// windows exactly as the scanner returned them, rooms only where real walls close. Nil for every other plan.
    /// Optional so older homes still load.
    public var appleWalls: Bool? = nil

    public init(id: UUID = UUID(), name: String, level: Int = 0, vertices: [Vertex] = [], walls: [Wall] = [],
                openings: [Opening] = [], rooms: [Room] = [], icons: [PlacedIcon] = [],
                labels: [TextLabel] = [], dimensions: [DimensionLine] = []) {
        self.id = id
        self.name = name
        self.level = level
        self.vertices = vertices
        self.walls = walls
        self.openings = openings
        self.rooms = rooms
        self.icons = icons
        self.labels = labels
        self.dimensions = dimensions
    }

    public static func defaultName(level: Int) -> String {
        switch level {
        case ..<0: return level == -1 ? "Lower Ground Floor" : "Basement \(-level)"
        case 0: return "Ground Floor"
        case 1: return "First Floor"
        case 2: return "Second Floor"
        default: return "Level \(level)"
        }
    }
}

public enum SiteSource: String, Codable, Sendable {
    /// `lot` is the boundary from the NSW land records: no photo, just the outline.
    /// `walk` is the yard as recorded on the walk outside during the scan: no outside image needed.
    case none, satellite, photo, lot, walk
}

/// The site photo sits under the plan. Its scale and position map pixels to metres.
/// One thing drawn on the site plan: a driveway, a pool, a garden bed, a tree.
public enum SiteFeatureKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case lawn, garden, tree, driveway, paving, pool, deck, shed, other
    // Added with the yard capture. Old homes never hold these, and an unknown kind reads as `other`.
    case pond, spa, pavers, concrete, gravel, path, fence, retainingWall, hedge, cabana, pergola, tank, clothesline, building

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .pond: return "Pond"
        case .spa: return "Spa"
        case .pavers: return "Pavers"
        case .concrete: return "Concrete"
        case .gravel: return "Gravel"
        case .path: return "Path"
        case .fence: return "Fence"
        case .retainingWall: return "Retaining wall"
        case .hedge: return "Hedge"
        case .cabana: return "Cabana"
        case .pergola: return "Pergola"
        case .tank: return "Water tank"
        case .clothesline: return "Clothesline"
        case .building: return "Building"
        case .lawn: return "Lawn"
        case .garden: return "Garden"
        case .tree: return "Tree"
        case .driveway: return "Driveway"
        case .paving: return "Paving"
        case .pool: return "Pool"
        case .deck: return "Deck"
        case .shed: return "Shed"
        case .other: return "Other"
        }
    }

    /// Printed on the drawing when it fits. Paving and planting carry no label.
    public var defaultLabel: String? {
        switch self {
        case .driveway: return "Driveway"
        case .pool: return "Pool"
        case .deck: return "Deck"
        case .shed: return "Shed"
        case .pond: return "Pond"
        case .spa: return "Spa"
        case .cabana: return "Cabana"
        case .pergola: return "Pergola"
        case .tank: return "Tank"
        default: return nil
        }
    }
}

public struct SiteFeature: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var kind: SiteFeatureKind
    /// Outline in plan metres. Empty for a tree.
    public var polygon: [Point2]
    /// A tree's centre and canopy radius, in plan metres.
    public var center: Point2?
    public var radius: Double?
    public var label: String?
    /// Added or changed by the user. Kept when the photo is read again.
    public var isManual: Bool
    /// How the outline is made: "rect", "ellipse", "circle", "polygon" or "line". Nil is a plain outline.
    public var shape: String?
    /// For rect, ellipse and circle: centre x, centre y, width, height, in plan metres.
    public var frame: [Double]?
    /// Radians, clockwise, for a shape with a frame.
    public var turn: Double?
    /// Width of an edge band (a pool's coping, a bed's edging), in metres. Nil or 0 is none.
    public var border: Double?
    /// False hides the name on the drawing.
    public var showLabel: Bool?
    /// Found by reading the walk and not yet looked at by the user.
    public var check: Bool?

    public init(id: UUID = UUID(), kind: SiteFeatureKind, polygon: [Point2] = [], center: Point2? = nil,
                radius: Double? = nil, label: String? = nil, isManual: Bool = false) {
        self.id = id
        self.kind = kind
        self.polygon = polygon
        self.center = center
        self.radius = radius
        self.label = label
        self.isManual = isManual
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = (try? c.decodeIfPresent(SiteFeatureKind.self, forKey: .kind)) ?? .other
        polygon = try c.decodeIfPresent([Point2].self, forKey: .polygon) ?? []
        center = try c.decodeIfPresent(Point2.self, forKey: .center)
        radius = try c.decodeIfPresent(Double.self, forKey: .radius)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        isManual = try c.decodeIfPresent(Bool.self, forKey: .isManual) ?? false
        shape = try? c.decodeIfPresent(String.self, forKey: .shape)
        frame = try? c.decodeIfPresent([Double].self, forKey: .frame)
        turn = try? c.decodeIfPresent(Double.self, forKey: .turn)
        border = try? c.decodeIfPresent(Double.self, forKey: .border)
        showLabel = try? c.decodeIfPresent(Bool.self, forKey: .showLabel)
        check = try? c.decodeIfPresent(Bool.self, forKey: .check)
    }

    public var isTree: Bool { kind == .tree && center != nil }

    /// Middle of the feature, for labels and hit testing.
    public var middle: Point2 {
        if let center { return center }
        return Geometry.centroid(polygon)
    }

    public func contains(_ p: Point2) -> Bool {
        if let center, let radius { return center.distance(to: p) <= radius }
        return Geometry.contains(polygon, p)
    }

    public mutating func translate(by d: Point2) {
        polygon = polygon.map { $0 + d }
        if let c = center { center = c + d }
        if var f = frame, f.count == 4 { f[0] += d.x; f[1] += d.y; frame = f }
    }

    public mutating func scale(by s: Double) {
        polygon = polygon.map { $0 * s }
        if let c = center { center = c * s }
        if let r = radius { radius = r * s }
        if let f = frame { frame = f.map { $0 * s } }
        if let b = border { border = b * s }
    }
}

/// The site photo is only the source. It gives the scale and what is on the block; the sheet shows a
/// drawing made from it, never the photo and never under the floor plan.
public struct SitePlan: Codable, Hashable, Sendable {
    public var source: SiteSource
    public var imageFileName: String?
    /// Metres covered by one image pixel. Known exactly for satellite, set by the user for a photo.
    public var metresPerPixel: Double
    /// Where the centre of the image sits in plan space.
    public var center: Point2
    /// Radians, clockwise.
    public var rotation: Double
    /// Lot boundary, in plan space.
    public var boundary: [Point2]
    public var latitude: Double?
    public var longitude: Double?
    /// Whether the site drawing goes on the sheet. (The name is from when the photo sat under the plan.)
    public var showOnPlan: Bool
    /// What is drawn on the block besides the house.
    public var features: [SiteFeature]
    /// The lot from the land records, in metres east and south of the home's coordinate. The boundary
    /// is this outline placed with `center` and `rotation`, so it can be dragged and turned.
    public var lotLocal: [Point2]? = nil
    /// The overhead picture made from the walk outside: file name in the home's folder, metres per
    /// pixel, and the plan position of its top-left corner. It is already in the plan's axes.
    public var walkImage: String? = nil
    public var walkScale: Double? = nil
    public var walkOrigin: Point2? = nil
    /// Layers switched off on the site screen ("lot", "photo", "walk", "shapes").
    public var hiddenLayers: [String]? = nil
    /// Why the yard has not been read yet ("offline" or a failure line). Nil when read or not wanted.
    public var yardPending: String? = nil

    public init(source: SiteSource = .none, imageFileName: String? = nil, metresPerPixel: Double = 0.05,
                center: Point2 = .zero, rotation: Double = 0, boundary: [Point2] = [],
                latitude: Double? = nil, longitude: Double? = nil, showOnPlan: Bool = true,
                features: [SiteFeature] = []) {
        self.source = source
        self.imageFileName = imageFileName
        self.metresPerPixel = metresPerPixel
        self.center = center
        self.rotation = rotation
        self.boundary = boundary
        self.latitude = latitude
        self.longitude = longitude
        self.showOnPlan = showOnPlan
        self.features = features
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try c.decodeIfPresent(SiteSource.self, forKey: .source) ?? .none
        imageFileName = try c.decodeIfPresent(String.self, forKey: .imageFileName)
        metresPerPixel = try c.decodeIfPresent(Double.self, forKey: .metresPerPixel) ?? 0.05
        center = try c.decodeIfPresent(Point2.self, forKey: .center) ?? .zero
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        boundary = try c.decodeIfPresent([Point2].self, forKey: .boundary) ?? []
        latitude = try c.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try c.decodeIfPresent(Double.self, forKey: .longitude)
        showOnPlan = try c.decodeIfPresent(Bool.self, forKey: .showOnPlan) ?? true
        features = try c.decodeIfPresent([SiteFeature].self, forKey: .features) ?? []
        lotLocal = try c.decodeIfPresent([Point2].self, forKey: .lotLocal)
        walkImage = try? c.decodeIfPresent(String.self, forKey: .walkImage)
        walkScale = try? c.decodeIfPresent(Double.self, forKey: .walkScale)
        walkOrigin = try? c.decodeIfPresent(Point2.self, forKey: .walkOrigin)
        hiddenLayers = try? c.decodeIfPresent([String].self, forKey: .hiddenLayers)
        yardPending = try? c.decodeIfPresent(String.self, forKey: .yardPending)
    }

    /// Puts the land-records lot where `center` and `rotation` say. Does nothing for a traced boundary.
    public mutating func placeLot() {
        guard source == .lot, let local = lotLocal, local.count >= 3 else { return }
        boundary = LotGeometry.plan(local: local, center: center, rotation: rotation)
    }

    /// The block as drawn: the traced boundary, or a rectangle around the house padded by 60% of its size.
    public func lot(houseBounds: (min: Point2, max: Point2)?) -> [Point2]? {
        if boundary.count >= 3 { return boundary }
        guard let b = houseBounds else { return nil }
        let pad = Point2((b.max.x - b.min.x) * 0.6, (b.max.y - b.min.y) * 0.6)
        var lo = b.min - pad, hi = b.max + pad
        // With no boundary, the block grows to hold whatever was found in the yard.
        for f in features {
            var pts = f.polygon
            if let c = f.center, let r = f.radius { pts += [Point2(c.x - r, c.y - r), Point2(c.x + r, c.y + r)] }
            for p in pts {
                lo = Point2(min(lo.x, p.x - 1), min(lo.y, p.y - 1))
                hi = Point2(max(hi.x, p.x + 1), max(hi.y, p.y + 1))
            }
        }
        return [lo, Point2(hi.x, lo.y), hi, Point2(lo.x, hi.y)]
    }

    public var hasTracedBoundary: Bool { boundary.count >= 3 }
}

public enum PlanTemplate: String, Codable, CaseIterable, Identifiable, Sendable {
    case colour, mono, iso3D

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .colour: return "2D colour"
        case .mono: return "2D black & white"
        case .iso3D: return "3D"
        }
    }
}

/// Where the agency logo sits on the sheet, as fractions of the page: centre x, centre y, and width.
public struct LogoPlacement: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double

    public init(x: Double, y: Double, width: Double) {
        self.x = x
        self.y = y
        self.width = width
    }

    public enum Corner: String, Codable, CaseIterable, Identifiable, Sendable {
        case topLeft, topRight, bottomLeft, bottomRight
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .topLeft: return "Top left"
            case .topRight: return "Top right"
            case .bottomLeft: return "Bottom left"
            case .bottomRight: return "Bottom right"
            }
        }
    }

    public static func corner(_ c: Corner, width: Double = 0.16) -> LogoPlacement {
        let x = (c == .topLeft || c == .bottomLeft) ? 0.04 + width / 2 : 0.96 - width / 2
        let y = (c == .topLeft || c == .topRight) ? 0.1 : 0.9
        return LogoPlacement(x: x, y: y, width: width)
    }
}

/// The exported sheet is A3, either way up.
public enum SheetOrientation: String, Codable, CaseIterable, Identifiable, Sendable {
    case landscape, portrait
    public var id: String { rawValue }
    public var title: String { self == .landscape ? "Landscape" : "Portrait" }
}

/// How north is drawn on the sheet.
public enum NorthStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case arrow, circle, line, none
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .arrow: return "Arrow"
        case .circle: return "Circle"
        case .line: return "Line"
        case .none: return "None"
        }
    }
}

/// Which bottom corner of the sheet the north symbol sits in.
public enum NorthSide: String, Codable, CaseIterable, Identifiable, Sendable {
    case left, right
    public var id: String { rawValue }
    public var title: String { self == .left ? "Bottom left" : "Bottom right" }
}

/// A record that the person filming said they had permission to film inside the property.
public struct FilmingConsent: Codable, Hashable, Sendable {
    /// The agency or device the confirmation was made on.
    public var by: String
    public var at: Date

    public init(by: String, at: Date = Date()) {
        self.by = by
        self.at = at
    }
}

/// How much of a plan came straight from the scanner. Words only: the app never invents a percentage.
public enum ScanAccuracy: String, Sendable {
    case scanned, partlyEstimated, calibrated

    public var title: String {
        switch self {
        case .scanned: return "Scanned"
        case .partlyEstimated: return "Partly estimated"
        case .calibrated: return "Calibrated"
        }
    }

    public var explanation: String {
        switch self {
        case .scanned: return "Every wall was read by the scanner."
        case .partlyEstimated: return "The scanner couldn't finish some rooms, so the app estimated their walls."
        case .calibrated: return "Every wall was read by the scanner, then scaled to a length you measured."
        }
    }
}

public struct Project: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var addressLine1: String
    public var addressLine2: String
    public var createdAt: Date
    public var updatedAt: Date
    public var floors: [Floor]
    public var site: SitePlan
    /// Compass bearing of "up the page", in degrees clockwise from true north.
    /// 0 means north is up. Taken from the phone's compass at the start of the scan.
    public var planUpBearing: Double?
    public var template: PlanTemplate
    public var agencyName: String
    public var accentHex: String
    public var disclaimer: String
    /// Total scale applied by calibration, kept so it can be shown and undone.
    public var calibrationScale: Double
    /// Toilets, baths, basins, cooktops and other fittings.
    public var showFixtures: Bool
    /// Beds, sofas, tables, desks, chairs and other furniture.
    public var showFurniture: Bool
    /// This plan's logo position. Nil uses the position saved in Settings.
    public var logo: LogoPlacement?
    /// "Internal Size : 112 m² (approx.)" in the bottom right of the plan and the sheet.
    public var showInternalSize: Bool
    /// A3 landscape or portrait.
    public var orientation: SheetOrientation
    public var northStyle: NorthStyle
    /// The north symbol only ever sits in a bottom corner of the sheet.
    public var northSide: NorthSide
    /// The disclaimer strip along the bottom of the sheet.
    public var showDisclaimer: Bool
    /// The example home that comes with the app. Optional so older homes still load.
    public var sample: Bool?
    /// Made in Practice: never saved, sent or linked to a property, and thrown away at the end.
    public var practice: Bool?
    /// Who confirmed they may film inside this property, and when.
    public var filmingConsent: FilmingConsent?
    /// "Land Size : 650 m² (approx.)" above the internal size. Optional so older homes still load.
    public var landSizeShown: Bool?
    /// Land size typed by the user, in square metres. Nil uses the lot boundary's area.
    public var landSize: Double?
    /// The small table of areas per level on the sheet.
    public var areaTableShown: Bool?
    /// The saved brand this plan was last dressed in.
    public var brandID: UUID?
    /// The brand's look for each plan style (keyed by the style's raw value), copied here so the plan
    /// draws the same wherever it is opened. Optional so homes saved before this existed still load.
    public var styleOverrides: [String: BrandTemplate]?
    /// True when the brand's template is switched off for this home.
    public var templateOff: Bool?
    /// True when the user (or a brand's plan style) picked landscape or portrait. Otherwise the sheet
    /// picks whichever draws the plan larger. Optional so homes saved before this existed still load.
    public var orientationFixed: Bool?
    /// How far the user dragged the plan and the site plan on the sheet, as fractions of the page.
    public var sheetPlanOffset: Point2?
    public var sheetSiteOffset: Point2?
    /// The site plan's size on the sheet, as a multiple of its usual size.
    public var sheetSiteScale: Double?
    /// A site plan source chosen with no connection ("satellite" or "lot"), still to be fetched.
    public var pendingSite: String?
    /// One line to show in the editor after a scan split an open-plan space by itself. Cleared when dismissed.
    public var openPlanNote: String?
    /// Parts of the scan that couldn't be matched to the rest, waiting to be lined up by hand.
    public var loosePieces: [LoosePiece]?
    /// How the scan became this plan, for "Report a problem".
    public var scanDiagnostic: ScanDiagnostic?
    /// Outside doors the user said have no balcony or deck beyond them, so the question isn't asked again.
    public var outdoorAsked: Bool?
    /// The app build the plan was last built with from its scan, so a newer version can offer to rebuild.
    public var madeWithBuild: String?
    /// "commercial" for offices, shops and warehouses. Nil is residential.
    public var propertyType: String?
    /// The AI plan check: waiting, done, or why it hasn't run. Nil for homes made before it existed.
    public var aiCheck: AICheck?
    /// Which area a commercial sheet prints: nil is NLA, else "gla" or "internal".
    public var areaBasis: String?
    /// "imperial" prints sizes in feet and inches and areas in ft². Nil is metres.
    public var units: String?
    /// "Dress empty rooms" on the 3D plan, kept with this home. Nil: follow the phone's last choice.
    public var dressEmptyRooms: Bool?
    /// Set only while one page of a many-page sheet is drawn, so every page prints the whole home's
    /// totals. Never saved.
    public var sheetSizeText: String? = nil
    public var sheetAreaRows: [AreaRow]? = nil
    public var sheetAreaNotes: [String]? = nil
    public var sheetPageNote: String? = nil

    public var showLandSize: Bool {
        get { landSizeShown ?? false }
        set { landSizeShown = newValue }
    }

    public var showAreaTable: Bool {
        get { areaTableShown ?? true }
        set { areaTableShown = newValue }
    }

    public var isSample: Bool { sample ?? false }
    public var isPractice: Bool { practice ?? false }

    public init(id: UUID = UUID(), addressLine1: String = "", addressLine2: String = "",
                floors: [Floor] = [], site: SitePlan = SitePlan(), planUpBearing: Double? = nil,
                template: PlanTemplate = .colour, agencyName: String = "", accentHex: String = "#14B3B8",
                disclaimer: String = Project.defaultDisclaimer, calibrationScale: Double = 1) {
        self.id = id
        self.addressLine1 = addressLine1
        self.addressLine2 = addressLine2
        self.createdAt = Date()
        self.updatedAt = Date()
        self.floors = floors
        self.site = site
        self.planUpBearing = planUpBearing
        self.template = template
        self.agencyName = agencyName
        self.accentHex = accentHex
        self.disclaimer = disclaimer
        self.calibrationScale = calibrationScale
        self.showFixtures = true
        self.showFurniture = true
        self.logo = nil
        self.showInternalSize = true
        self.orientation = .landscape
        self.northStyle = .arrow
        self.northSide = .left
        self.showDisclaimer = true
    }

    enum CodingKeys: String, CodingKey {
        case id, addressLine1, addressLine2, createdAt, updatedAt, floors, site, planUpBearing, template
        case agencyName, accentHex, disclaimer, calibrationScale, showFixtures, showFurniture, logo, showInternalSize
        case orientation, northStyle, northSide, showDisclaimer, sample, filmingConsent
        case landSizeShown, landSize, areaTableShown, brandID, styleOverrides, templateOff
        case orientationFixed, sheetPlanOffset, sheetSiteOffset, sheetSiteScale, pendingSite, openPlanNote
        case loosePieces, scanDiagnostic, outdoorAsked, madeWithBuild
        case propertyType, areaBasis, units, dressEmptyRooms, aiCheck, practice
    }

    /// Reads homes saved by earlier versions, which lack the newer settings.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        addressLine1 = try c.decodeIfPresent(String.self, forKey: .addressLine1) ?? ""
        addressLine2 = try c.decodeIfPresent(String.self, forKey: .addressLine2) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        floors = try c.decodeIfPresent([Floor].self, forKey: .floors) ?? []
        site = try c.decodeIfPresent(SitePlan.self, forKey: .site) ?? SitePlan()
        planUpBearing = try c.decodeIfPresent(Double.self, forKey: .planUpBearing)
        template = try c.decodeIfPresent(PlanTemplate.self, forKey: .template) ?? .colour
        agencyName = try c.decodeIfPresent(String.self, forKey: .agencyName) ?? ""
        accentHex = try c.decodeIfPresent(String.self, forKey: .accentHex) ?? "#14B3B8"
        disclaimer = try c.decodeIfPresent(String.self, forKey: .disclaimer) ?? Project.defaultDisclaimer
        calibrationScale = try c.decodeIfPresent(Double.self, forKey: .calibrationScale) ?? 1
        showFixtures = try c.decodeIfPresent(Bool.self, forKey: .showFixtures) ?? true
        showFurniture = try c.decodeIfPresent(Bool.self, forKey: .showFurniture) ?? true
        logo = try c.decodeIfPresent(LogoPlacement.self, forKey: .logo)
        showInternalSize = try c.decodeIfPresent(Bool.self, forKey: .showInternalSize) ?? true
        orientation = try c.decodeIfPresent(SheetOrientation.self, forKey: .orientation) ?? .landscape
        northStyle = try c.decodeIfPresent(NorthStyle.self, forKey: .northStyle) ?? .arrow
        northSide = try c.decodeIfPresent(NorthSide.self, forKey: .northSide) ?? .left
        showDisclaimer = try c.decodeIfPresent(Bool.self, forKey: .showDisclaimer) ?? true
        sample = try c.decodeIfPresent(Bool.self, forKey: .sample)
        filmingConsent = try c.decodeIfPresent(FilmingConsent.self, forKey: .filmingConsent)
        landSizeShown = try c.decodeIfPresent(Bool.self, forKey: .landSizeShown)
        landSize = try c.decodeIfPresent(Double.self, forKey: .landSize)
        areaTableShown = try c.decodeIfPresent(Bool.self, forKey: .areaTableShown)
        brandID = try c.decodeIfPresent(UUID.self, forKey: .brandID)
        styleOverrides = try? c.decodeIfPresent([String: BrandTemplate].self, forKey: .styleOverrides)
        templateOff = try c.decodeIfPresent(Bool.self, forKey: .templateOff)
        orientationFixed = try? c.decodeIfPresent(Bool.self, forKey: .orientationFixed)
        sheetPlanOffset = try? c.decodeIfPresent(Point2.self, forKey: .sheetPlanOffset)
        sheetSiteOffset = try? c.decodeIfPresent(Point2.self, forKey: .sheetSiteOffset)
        sheetSiteScale = try? c.decodeIfPresent(Double.self, forKey: .sheetSiteScale)
        pendingSite = try? c.decodeIfPresent(String.self, forKey: .pendingSite)
        openPlanNote = try? c.decodeIfPresent(String.self, forKey: .openPlanNote)
        loosePieces = try? c.decodeIfPresent([LoosePiece].self, forKey: .loosePieces)
        scanDiagnostic = try? c.decodeIfPresent(ScanDiagnostic.self, forKey: .scanDiagnostic)
        outdoorAsked = try? c.decodeIfPresent(Bool.self, forKey: .outdoorAsked)
        madeWithBuild = try? c.decodeIfPresent(String.self, forKey: .madeWithBuild)
        propertyType = try? c.decodeIfPresent(String.self, forKey: .propertyType)
        areaBasis = try? c.decodeIfPresent(String.self, forKey: .areaBasis)
        units = try? c.decodeIfPresent(String.self, forKey: .units)
        dressEmptyRooms = try? c.decodeIfPresent(Bool.self, forKey: .dressEmptyRooms)
        aiCheck = try? c.decodeIfPresent(AICheck.self, forKey: .aiCheck)
        practice = try? c.decodeIfPresent(Bool.self, forKey: .practice)
    }

    /// The land's area: what the user typed, otherwise the area inside the lot boundary.
    public var landArea: Double? {
        if let typed = landSize, typed > 0 { return typed }
        return site.hasTracedBoundary ? Geometry.area(site.boundary) : nil
    }

    /// The line printed above the internal size, e.g. "Land Size : 650 m² (approx.)". Nil when the size isn't known.
    public var landSizeText: String? {
        guard let area = landArea, area >= 1 else { return nil }
        return "Land Size : \(PlanNumbers.area(area, units: planUnits)) (approx.)"
    }

    /// One line of the areas table.
    public struct AreaRow: Hashable, Sendable {
        public var name: String
        public var area: Double
        public var isTotal: Bool
    }

    /// Living area per level, then garage, outdoor and the total. Empty lines are left out.
    public var areaRows: [AreaRow] {
        if let fixed = sheetAreaRows { return fixed }
        if isCommercial { return commercialAreaRows }
        // The breakdown agents and strata quote: internal living, balcony / terrace, outdoor living
        // (alfresco, deck), garage / carport, then the total (see `areaBreakdown`).
        guard floors.contains(where: { $0.internalArea >= 0.5 }) || garageArea >= 0.5 || externalArea >= 0.5 else { return [] }
        return areaBreakdown.rows
    }

    /// The line printed in the bottom right, e.g. "Internal Size : 112 m² (approx.)".
    public var internalSizeText: String {
        if let fixed = sheetSizeText { return fixed }
        if isCommercial { return commercialSizeText }
        return "Internal Size : \(PlanNumbers.area(internalArea, units: planUnits)) (approx.)"
    }

    /// The two switches for the whole plan. Switching a kind off hides every one of that kind,
    /// including ones added by hand while it was already off.
    public mutating func setShow(fixtures: Bool? = nil, furniture: Bool? = nil) {
        if let fixtures { showFixtures = fixtures }
        if let furniture { showFurniture = furniture }
        for f in floors.indices {
            for i in floors[f].icons.indices where floors[f].icons[i].pinned == true {
                let isFurniture = FixtureSymbols.isFurniture(floors[f].icons[i].symbol)
                if (isFurniture && furniture != nil) || (!isFurniture && fixtures != nil) { floors[f].icons[i].pinned = nil }
            }
        }
    }

    /// Whether an icon is shown under this plan's two toggles.
    public func shows(_ icon: PlacedIcon) -> Bool {
        icon.isShown(fixtures: showFixtures, furniture: showFurniture)
    }

    public static let defaultDisclaimer =
        "PLEASE NOTE: These Floorplan + Site Plans have been generated for marketing purposes and are to be used as a "
        + "guide only. While all care is taken, no guarantee can be given in respect of accuracy; sizes and dimensions "
        + "are approximate, actual may vary."

    public var title: String {
        addressLine1.isEmpty ? "Untitled home" : addressLine1
    }

    /// Estimated rooms come first: a calibrated plan with an estimated room is still partly estimated.
    public var accuracy: ScanAccuracy {
        let estimated = floors.contains { f in f.rooms.contains(where: \.isApproximate) || f.walls.contains(where: \.isAssumed) }
        if estimated { return .partlyEstimated }
        return abs(calibrationScale - 1) > 0.0005 ? .calibrated : .scanned
    }
}
