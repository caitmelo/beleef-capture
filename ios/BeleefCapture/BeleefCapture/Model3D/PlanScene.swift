import Metal
import SceneKit
import simd
import UIKit

/// Builds a furnished 3D model from the edited plan: walls with real openings and dark tops,
/// timber, tile and paver floors, timber doors, glass windows, and furniture shown with
/// top-down photos. Plan (x, y) becomes scene (x, z); y is up.
enum PlanScene {
    struct Built {
        var scene: SCNScene
        var center: SCNVector3
        var radius: Float
        /// Solid wall pieces in plan space, for walk-through collisions.
        var solids: [(Point2, Point2)]
    }

    struct Options {
        var template: PlanTemplate = .iso3D
        var showFixtures = true
        var showFurniture = true
        /// Cut walls down to this height (the 3D listing look). Nil keeps each wall's real height,
        /// as the walk-through needs.
        var wallHeight: Double? = nil
        /// The brand's 3D look: wall colour, one flat floor colour, and how steeply the view looks down.
        var wallHex: String? = nil
        var floorHex: String? = nil
        var pitchDegrees: Double? = nil
        /// Soft shadows under walls and furniture. On for the 3D plan, off for the walk-through.
        var softShadows = false
        /// Put a bed, a sofa or a table in bedrooms, living and dining rooms the scan left empty.
        var dressEmptyRooms = false

        static func forProject(_ p: Project, template: PlanTemplate? = nil) -> Options {
            Options(template: template ?? p.template, showFixtures: p.showFixtures, showFurniture: p.showFurniture)
        }

        /// The 3D plan view: walls cut low (1.2 m, as in the reference render) so you can see into
        /// every room, with soft shadows.
        static func cutaway(_ p: Project) -> Options {
            var o = forProject(p, template: .iso3D)
            o.wallHeight = 1.2
            o.softShadows = true
            // Kept with the home once chosen there; otherwise the phone's last choice.
            o.dressEmptyRooms = p.dressEmptyRooms ?? UserDefaults.standard.bool(forKey: PlanScene.dressKey)
            if let t = p.brandTemplate(for: .iso3D) {
                if let h = t.wallHeight { o.wallHeight = min(max(h, 0.3), 3) }
                o.wallHex = t.wall3DHex
                o.floorHex = t.floor3DHex
                o.pitchDegrees = t.cameraPitch
            }
            return o
        }
    }

    static let roomPrefix = "room:"
    /// The setting behind "Dress empty rooms". Off unless the user turns it on.
    static let dressKey = "plan3D.dressEmptyRooms"
    /// Behind the model on screen: pale blue-grey, clearly darker than the walls.
    static let backdrop = UIColor(red: 0.86, green: 0.88, blue: 0.91, alpha: 1)

    /// The room whose floor is under a point of the view, looking through any wall in the way.
    @MainActor
    static func roomID(at point: CGPoint, in view: SCNView) -> UUID? {
        let hits = view.hitTest(point, options: [SCNHitTestOption.searchMode: SCNHitTestSearchMode.all.rawValue])
        for hit in hits {
            if let name = hit.node.name, name.hasPrefix(roomPrefix) {
                return UUID(uuidString: String(name.dropFirst(roomPrefix.count)))
            }
        }
        return nil
    }

    static func build(_ floor: Floor, options: Options = Options(), elevation: Double = 0) -> Built {
        let scene = SCNScene()
        // A pale backdrop the white walls stand out against. The exported sheet swaps it for white paper.
        scene.background.contents = PlanScene.backdrop
        let root = scene.rootNode
        var solids: [(Point2, Point2)] = []

        let wallMat = material(options.wallHex.flatMap { UIColor(hex: $0) } ?? UIColor(white: 0.97, alpha: 1))
        let flatFloor: UIColor? = options.floorHex.flatMap { UIColor(hex: $0) }
        let capMat = material(UIColor(white: 0.06, alpha: 1))
        // Doors are thin white leaves standing open, as in the reference render.
        let timber = material(UIColor(white: 0.98, alpha: 1))
        let glass = material(UIColor(red: 0.72, green: 0.88, blue: 0.95, alpha: 0.45))
        // Outside walls are heavier than walls between rooms, exactly as on the 2D plan.
        let exterior = PlanRenderer.exteriorWalls(floor)
        let railMat = material(UIColor(white: 0.62, alpha: 1))
        glass.transparencyMode = .dualLayer

        // Floors.
        // A hand-drawn section lies over the room it was drawn in, so it gets no floor of its own.
        for room in floor.rooms where !room.isSection {
            let poly = floor.polygon(of: room)
            guard poly.count >= 3 else { continue }
            let path = UIBezierPath()
            path.move(to: CGPoint(x: poly[0].x, y: poly[0].y))
            for p in poly.dropFirst() { path.addLine(to: CGPoint(x: p.x, y: p.y)) }
            path.close()
            let shape = SCNShape(path: path, extrusionDepth: 0.02)
            let xs = poly.map(\.x), ys = poly.map(\.y)
            let size = CGSize(width: (xs.max()! - xs.min()!), height: (ys.max()! - ys.min()!))
            if let flat = flatFloor {
                shape.materials = [material(flat)]
            } else {
                shape.materials = [floorMaterial(room.kind, template: options.template, size: size)]
            }
            let node = SCNNode(geometry: shape)
            // So a tap on the floor can say which room it is.
            node.name = roomPrefix + room.id.uuidString
            // Path (x, y) → scene (x, 0, y).
            node.eulerAngles.x = .pi / 2
            // A sunken or raised room sits at its own height within the level.
            node.position = SCNVector3(0, Float(elevation + (room.floorOffset ?? 0)), 0)
            root.addChildNode(node)
        }

        // Walls, broken around doors and windows. Ordinary walls on a level share one height (the
        // middle one scanned) so their tops are even; only a balustrade keeps its own low height.
        let fullHeights = floor.walls.filter { !$0.isDivider && !$0.isLow }.map(\.height).sorted()
        let levelHeight = fullHeights.isEmpty ? 2.7 : fullHeights[fullHeights.count / 2]
        // Walls round a room with a raked ceiling keep the height scanned, so the slope shows.
        var rakedWalls = Set<UUID>()
        for room in floor.rooms where room.rakedRange != nil {
            for w in floor.walls(of: room) { rakedWalls.insert(w.id) }
        }
        for wall in floor.walls where !wall.isDivider {
            guard case let (a, b)? = floor.ends(of: wall) else { continue }
            let len = a.distance(to: b)
            guard len > 0.02 else { continue }
            let d = (b - a) / len
            let scanned = wall.isLow || rakedWalls.contains(wall.id) ? wall.height : levelHeight
            let height = options.wallHeight.map { min($0, scanned) } ?? scanned
            let yaw = -Float(atan2(d.y, d.x))
            let isDoorway = floor.openings.contains { $0.wallID == wall.id && $0.kind == .opening && $0.width >= len - 0.01 }
            let drawn = exterior.contains(wall.id) ? PlanRenderer.exteriorWallMetres : PlanRenderer.interiorWallMetres

            // A balustrade is a slatted rail: thin posts under a top rail, not a solid wall.
            if wall.isLow, !wall.isGlass {
                let railHeight = min(max(height, 0.6), 1.1)
                let posts = max(2, Int((len / 0.14).rounded()) + 1)
                for i in 0..<posts {
                    let at = a + d * (len * Double(i) / Double(posts - 1))
                    let post = SCNBox(width: 0.03, height: CGFloat(railHeight), length: 0.03, chamferRadius: 0)
                    post.materials = [railMat]
                    let node = SCNNode(geometry: post)
                    node.position = SCNVector3(Float(at.x), Float(elevation + railHeight / 2), Float(at.y))
                    node.eulerAngles.y = yaw
                    root.addChildNode(node)
                }
                let rail = SCNBox(width: CGFloat(len), height: 0.04, length: 0.06, chamferRadius: 0)
                rail.materials = [railMat]
                let railNode = SCNNode(geometry: rail)
                let middle = (a + b) / 2
                railNode.position = SCNVector3(Float(middle.x), Float(elevation + railHeight), Float(middle.y))
                railNode.eulerAngles.y = yaw
                root.addChildNode(railNode)
                solids.append((a, b))
                continue
            }

            func piece(from s: Double, to e: Double, bottom: Double, top: Double, mat material: SCNMaterial? = nil) {
                guard e - s > 0.005, top - bottom > 0.005 else { return }
                // A wall of glass is a thin see-through pane, top included.
                let pane = wall.isGlass && material == nil
                let mat = material ?? (pane ? glass : wallMat)
                let box = SCNBox(width: CGFloat(e - s), height: CGFloat(top - bottom),
                                 length: CGFloat(pane ? 0.03 : drawn), chamferRadius: 0)
                box.materials = pane ? [mat] : [mat, mat, mat, mat, capMat, mat]   // dark top, like a plan cut
                let node = SCNNode(geometry: box)
                let mid = a + d * ((s + e) / 2)
                node.position = SCNVector3(Float(mid.x), Float(elevation + (bottom + top) / 2), Float(mid.y))
                node.eulerAngles.y = yaw
                root.addChildNode(node)
            }

            // An open doorway bridged by the scan import: no wall at all, not even a lintel.
            if isDoorway { continue }

            let openings = floor.openings.filter { $0.wallID == wall.id }.sorted { $0.offset < $1.offset }
            var cursor = 0.0
            for o in openings {
                let s = max(0, o.offset - o.width / 2), e = min(len, o.offset + o.width / 2)
                if s > cursor {
                    piece(from: cursor, to: s, bottom: 0, top: height)
                    solids.append((a + d * cursor, a + d * s))
                }
                let head = min(height, o.sill + o.height)
                piece(from: s, to: e, bottom: head, top: height)
                switch o.drawnKind {
                case .window:
                    piece(from: s, to: e, bottom: 0, top: o.sill)
                    piece(from: s, to: e, bottom: o.sill, top: head, mat: glass)
                    solids.append((a + d * s, a + d * e))
                case .door, .doubleDoor:
                    addDoorLeaves(o, wall: wall, a: a, d: d, elevation: elevation, material: timber, cut: options.wallHeight,
                                  wallHalf: drawn / 2, to: root)
                case .slidingDoor:
                    piece(from: s, to: e, bottom: 0, top: head, mat: glass)
                case .opening:
                    break
                }
                cursor = max(cursor, e)
            }
            if cursor < len {
                piece(from: cursor, to: len, bottom: 0, top: height)
                solids.append((a + d * cursor, b))
            }
            // A curved wall's pieces meet at a round post, so the wall reads as one smooth arc.
            if wall.isCurved, !wall.isGlass, openings.isEmpty {
                let post = SCNCylinder(radius: CGFloat(drawn / 2), height: CGFloat(height))
                post.materials = [wallMat, capMat, wallMat]
                let node = SCNNode(geometry: post)
                node.position = SCNVector3(Float(b.x), Float(elevation + height / 2), Float(b.y))
                root.addChildNode(node)
            }
        }

        // Fixtures and furniture.
        for icon in floor.icons {
            if icon.isShape || icon.symbol == "skylight" { continue }
            guard icon.isShown(fixtures: options.showFixtures, furniture: options.showFurniture) else { continue }
            if icon.symbol == "stairs.turn" {
                let node = SCNNode()
                node.position = SCNVector3(Float(icon.position.x), Float(elevation), Float(icon.position.y))
                node.eulerAngles.y = -Float(icon.rotation)
                node.addChildNode(turnModel(icon, base: turnBase(icon, in: floor)))
                root.addChildNode(node)
                continue
            }
            if let node = furnitureNode(icon, elevation: elevation) { root.addChildNode(node) }
        }
        if options.dressEmptyRooms, options.showFurniture {
            for icon in dressing(for: floor) {
                if let node = furnitureNode(icon, elevation: elevation) { root.addChildNode(node) }
            }
        }

        // Light.
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        // Soft fill, low enough that the sun still shades one side of every wall.
        ambient.light?.intensity = 480
        root.addChildNode(ambient)
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 820
        sun.light?.castsShadow = options.softShadows
        if options.softShadows {
            // Soft, pale contact shadows, as in a listing render.
            sun.light?.shadowMode = .deferred
            sun.light?.shadowColor = UIColor(white: 0, alpha: 0.28)
            sun.light?.shadowRadius = 10
            sun.light?.shadowSampleCount = 24
            sun.light?.shadowMapSize = CGSize(width: 2048, height: 2048)
            sun.light?.automaticallyAdjustsShadowProjection = true
        }
        sun.eulerAngles = SCNVector3(-Float.pi / 3, Float.pi / 5, 0)
        root.addChildNode(sun)

        let b = floor.bounds ?? (min: Point2.zero, max: Point2(10, 10))
        let center = SCNVector3(Float((b.min.x + b.max.x) / 2), Float(elevation + 1.2), Float((b.min.y + b.max.y) / 2))
        let radius = Float(max(b.max.x - b.min.x, b.max.y - b.min.y) / 2)
        return Built(scene: scene, center: center, radius: max(radius, 2), solids: solids)
    }

    // MARK: Furniture

    /// Top-down photo for a symbol, from the bundled cutouts.
    static func cutoutName(_ symbol: String) -> String? {
        switch symbol {
        case "bed.double.fill": return "cutout-bed"
        case "sofa.fill": return "cutout-sofa"
        case "table.furniture.fill": return "cutout-dining-table"
        case "chair.fill": return "cutout-dining-chair"
        case "toilet.fill": return "cutout-toilet"
        case "bathtub.fill": return "cutout-bath"
        case "sink.fill": return "cutout-vanity"
        case "stove.fill": return "cutout-cooktop"
        case "tree.fill": return "cutout-plant"
        default: return nil
        }
    }

    private static var cutoutCache: [String: UIImage] = [:]

    private static func cutout(_ name: String) -> UIImage? {
        if let hit = cutoutCache[name] { return hit }
        let image = UIImage(named: name)
        cutoutCache[name] = image
        return image
    }

    static func furnitureNode(_ icon: PlacedIcon, elevation: Double) -> SCNNode? {
        let h = fixtureHeight(icon.symbol)
        guard h > 0 else { return nil }
        let node = SCNNode()
        node.position = SCNVector3(Float(icon.position.x), Float(elevation), Float(icon.position.y))
        node.eulerAngles.y = -Float(icon.rotation)

        // Stairs are drawn as stairs (F3): treads climbing the flight, never a white box.
        if icon.symbol == "stairs" || icon.symbol == "stairs.down" || icon.symbol == "landing.stair" {
            node.addChildNode(stairsModel(icon))
            return node
        }

        // A furnished model where there is one.
        if let model = Furniture3D.model(icon.symbol, width: icon.width, depth: icon.depth) {
            node.addChildNode(model)
            return node
        }

        // Otherwise a soft block for the body.
        let body = SCNBox(width: CGFloat(icon.width * 0.96), height: CGFloat(h), length: CGFloat(icon.depth * 0.96), chamferRadius: 0.03)
        // Cars are dark; everything else is a soft white block.
        body.materials = [material(UIColor(white: icon.symbol == "car.fill" ? 0.17 : 0.96, alpha: 1))]
        let bodyNode = SCNNode(geometry: body)
        bodyNode.position = SCNVector3(0, Float(h / 2), 0)
        node.addChildNode(bodyNode)

        // The photo on top, back edge to the wall.
        if let name = cutoutName(icon.symbol), let image = cutout(name) {
            let plane = SCNPlane(width: CGFloat(icon.width), height: CGFloat(icon.depth))
            let m = SCNMaterial()
            m.diffuse.contents = image
            m.lightingModel = .constant
            m.transparencyMode = .aOne
            m.isDoubleSided = true
            plane.materials = [m]
            let top = SCNNode(geometry: plane)
            top.eulerAngles.x = -.pi / 2
            top.position = SCNVector3(0, Float(h) + 0.005, 0)
            node.addChildNode(top)
        }
        return node
    }

    /// A flight of treads in the icon's own axes: it climbs towards the top of the drawing (−z), each tread
    /// 18 cm higher. The top of a flight on the upper level is its treads striped flat across the stairwell;
    /// a landing is a flat block at half a storey.
    static func stairsModel(_ icon: PlacedIcon) -> SCNNode {
        let group = SCNNode()
        let width = CGFloat(max(0.6, icon.width * 0.96))
        if icon.symbol == "landing.stair" {
            let slab = SCNBox(width: width, height: 0.12, length: CGFloat(max(0.6, icon.depth * 0.96)), chamferRadius: 0.01)
            slab.materials = [material(UIColor(white: 0.9, alpha: 1))]
            let n = SCNNode(geometry: slab)
            n.position = SCNVector3(0, 1.3, 0)
            group.addChildNode(n)
            return group
        }
        let run = max(0.6, icon.depth)
        let treads = max(3, min(18, Int((run / 0.27).rounded())))
        let going = run / Double(treads)
        let rise = 0.18
        let down = icon.symbol == "stairs.down"
        for k in 0..<treads {
            // Climbing towards −z: tread 0 at the bottom (+z end).
            let z = run / 2 - going * (Double(k) + 0.5)
            // From above, the top of a flight is its treads striped across the stairwell.
            let height = down ? 0.04 : rise * Double(k + 1)
            let box = SCNBox(width: width, height: CGFloat(max(0.04, height)), length: CGFloat(going * 0.98), chamferRadius: 0.005)
            box.materials = [material(UIColor(white: k % 2 == 0 ? 0.93 : 0.86, alpha: 1))]
            let n = SCNNode(geometry: box)
            n.position = SCNVector3(0, Float(height / 2), Float(z))
            group.addChildNode(n)
        }
        return group
    }

    /// How high the turn of a flight starts: at the top of the flight it turns from (nil on the level above,
    /// where the top of the flight is drawn flat).
    static func turnBase(_ icon: PlacedIcon, in floor: Floor) -> Double? {
        let flights = floor.icons.filter { ($0.symbol == "stairs" || $0.symbol == "stairs.down") && $0.position.distance(to: icon.position) < 3.5 }
        guard let flight = flights.min(by: { $0.position.distance(to: icon.position) < $1.position.distance(to: icon.position) }) else { return 0 }
        if flight.symbol == "stairs.down" { return nil }
        let up = Point2(sin(flight.rotation), -cos(flight.rotation))
        guard (icon.position - flight.position).dot(up) > 0 else { return 0 }
        let run = max(0.6, flight.depth)
        return 0.18 * Double(max(3, min(18, Int((run / 0.27).rounded()))))
    }

    /// The turn of a flight as steps: treads climbing in along the icon's −z, then round to its +x side
    /// (mirrored for a flight that turns left), from `base` up. Flat stripes on the level above (`base` nil).
    static func turnModel(_ icon: PlacedIcon, base: Double?) -> SCNNode {
        let group = SCNNode()
        let w = max(0.6, icon.width), d = max(0.6, icon.depth)
        let rise = 0.18
        // Two treads coming in from the bottom edge, a winder at the corner, two going out to the side.
        let treads: [(x: Double, z: Double, sx: Double, sz: Double)] = [
            (-w * 0.2, d * 0.375, w * 0.6, d * 0.25),
            (-w * 0.2, d * 0.125, w * 0.6, d * 0.25),
            (-w * 0.2, -d * 0.25, w * 0.6, d * 0.5),
            (w * 0.225, -d * 0.2, w * 0.25, d * 0.6),
            (w * 0.425, -d * 0.2, w * 0.15, d * 0.6),
        ]
        for (k, t) in treads.enumerated() {
            let height = base.map { $0 + rise * Double(k + 1) } ?? 0.04
            let box = SCNBox(width: CGFloat(t.sx * 0.98), height: CGFloat(max(0.04, height)), length: CGFloat(t.sz * 0.98), chamferRadius: 0.005)
            box.materials = [material(UIColor(white: k % 2 == 0 ? 0.93 : 0.86, alpha: 1))]
            let n = SCNNode(geometry: box)
            n.position = SCNVector3(Float(t.x), Float(height / 2), Float(t.z))
            group.addChildNode(n)
        }
        if icon.mirrored == true { group.scale = SCNVector3(-1, 1, 1) }
        return group
    }

    static func fixtureHeight(_ symbol: String) -> Double {
        switch symbol {
        case "toilet.fill": return 0.42
        case "bathtub.fill": return 0.55
        case "shower.fill": return 0.05
        case "sink.fill", "stove.fill", "oven.fill", "dishwasher.fill", "washer.fill", "dryer.fill", "cabinet.fill": return 0.88
        case "refrigerator.fill": return 1.8
        case "bed.double.fill": return 0.5
        case "sofa.fill": return 0.8
        case "table.furniture.fill": return 0.75
        case "chair.fill": return 0.85
        case "tv.fill": return 0.6
        case "fireplace.fill": return 1.1
        case "stairs", "stairs.down", "steps.level", "landing.stair": return 0.2
        case "garden.zen", "garden.indoor", "water.feature": return 0.1
        case "wine.wall": return 2.1
        case "bench.builtin": return 0.45
        case "bench.island", "sink.kitchen", "vanity.double": return 0.9
        case "bar.builtin": return 1.05
        case "car.fill": return 1.4
        case "tree.fill": return 1.2
        default: return 0
        }
    }

    // MARK: Materials

    static func material(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = color
        m.lightingModel = .physicallyBased
        m.roughness.contents = 0.85
        m.isDoubleSided = true
        return m
    }

    enum Surface { case timber, tile, paver, plain, carpet, concrete }

    /// Floors as in the reference render: warm sand carpet in living areas and bedrooms, pale
    /// blue-green tiles in wet areas and the kitchen, grey pavers outside, timber boards on a deck,
    /// concrete in the garage.
    static func surface(for kind: RoomKind) -> Surface {
        switch kind {
        case .bathroom, .ensuite, .wc, .laundry, .kitchen: return .tile
        case .alfresco, .patio, .balcony: return .paver
        case .deck: return .timber
        case .garage: return .concrete
        default: return .carpet
        }
    }

    /// Floors repeat a small texture once per metre (tiles) or every two metres (timber).
    static func floorMaterial(_ kind: RoomKind, template: PlanTemplate, size: CGSize) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.roughness.contents = 0.8
        m.isDoubleSided = true
        guard template == .iso3D else {
            // Light grey rather than white, so the floor reads against white walls.
            m.diffuse.contents = template == .mono
                ? UIColor(white: kind.isExternal ? 0.74 : 0.82, alpha: 1)
                : (PlanStyle.colourFill(kind) ?? UIColor(white: 0.82, alpha: 1))
            return m
        }
        let surface = surface(for: kind)
        // Tiles are 0.5 m (four to a metre square); boards, carpet and concrete repeat every two metres.
        let repeatEvery: CGFloat = (surface == .tile || surface == .paver) ? 1 : 2
        m.diffuse.contents = texture(surface)
        m.diffuse.wrapS = .repeat
        m.diffuse.wrapT = .repeat
        m.diffuse.contentsTransform = SCNMatrix4MakeScale(Float(max(size.width, 0.5) / repeatEvery),
                                                          Float(max(size.height, 0.5) / repeatEvery), 1)
        return m
    }

    private static var textureCache: [String: UIImage] = [:]

    static func texture(_ s: Surface) -> UIImage {
        let key = "\(s)"
        if let hit = textureCache[key] { return hit }
        let size = CGSize(width: 256, height: 256)
        let image = UIGraphicsImageRenderer(size: size).image { ctx in
            let cg = ctx.cgContext
            switch s {
            case .timber:
                // Warm planks, staggered joints.
                let base = UIColor(red: 0.93, green: 0.84, blue: 0.62, alpha: 1)
                base.setFill()
                cg.fill(CGRect(origin: .zero, size: size))
                let rows = 8
                let h = size.height / CGFloat(rows)
                for r in 0..<rows {
                    let shade = CGFloat((r * 37) % 7) / 7 * 0.06
                    UIColor(red: 0.93 - shade, green: 0.84 - shade, blue: 0.62 - shade, alpha: 1).setFill()
                    cg.fill(CGRect(x: 0, y: CGFloat(r) * h, width: size.width, height: h))
                    UIColor(white: 0.55, alpha: 0.25).setStroke()
                    cg.setLineWidth(1)
                    cg.stroke(CGRect(x: 0, y: CGFloat(r) * h, width: size.width, height: h))
                    let joint = CGFloat((r * 97) % 256)
                    cg.move(to: CGPoint(x: joint, y: CGFloat(r) * h))
                    cg.addLine(to: CGPoint(x: joint, y: CGFloat(r + 1) * h))
                    cg.strokePath()
                }
            case .tile:
                UIColor(red: 0.62, green: 0.78, blue: 0.80, alpha: 1).setFill()
                cg.fill(CGRect(origin: .zero, size: size))
                UIColor(white: 1, alpha: 0.75).setStroke()
                cg.setLineWidth(3)
                for i in 0...3 {
                    let v = CGFloat(i) * size.width / 3
                    cg.move(to: CGPoint(x: v, y: 0)); cg.addLine(to: CGPoint(x: v, y: size.height))
                    cg.move(to: CGPoint(x: 0, y: v)); cg.addLine(to: CGPoint(x: size.width, y: v))
                }
                cg.strokePath()
            case .paver:
                UIColor(white: 0.62, alpha: 1).setFill()
                cg.fill(CGRect(origin: .zero, size: size))
                UIColor(white: 0.5, alpha: 1).setStroke()
                cg.setLineWidth(2)
                for i in 0...2 {
                    let v = CGFloat(i) * size.width / 2
                    cg.move(to: CGPoint(x: v, y: 0)); cg.addLine(to: CGPoint(x: v, y: size.height))
                    cg.move(to: CGPoint(x: 0, y: v)); cg.addLine(to: CGPoint(x: size.width, y: v))
                }
                cg.strokePath()
            case .plain:
                UIColor(white: 0.95, alpha: 1).setFill()
                cg.fill(CGRect(origin: .zero, size: size))
            case .carpet, .concrete:
                // A flat colour with a fine speckle, so a big floor is not a dead flat fill.
                let base: (CGFloat, CGFloat, CGFloat) = s == .carpet ? (0.953, 0.878, 0.647) : (0.72, 0.72, 0.72)
                UIColor(red: base.0, green: base.1, blue: base.2, alpha: 1).setFill()
                cg.fill(CGRect(origin: .zero, size: size))
                var seed: UInt32 = 12345
                for _ in 0..<2600 {
                    seed = seed &* 1664525 &+ 1013904223
                    let x = CGFloat(seed >> 8 & 0xFF)
                    seed = seed &* 1664525 &+ 1013904223
                    let y = CGFloat(seed >> 8 & 0xFF)
                    seed = seed &* 1664525 &+ 1013904223
                    let light = (seed >> 12) & 1 == 0
                    UIColor(white: light ? 1 : 0, alpha: s == .carpet ? 0.05 : 0.07).setFill()
                    cg.fill(CGRect(x: x, y: y, width: 1.5, height: 1.5))
                }
            }
        }
        textureCache[key] = image
        return image
    }

    private static func addDoorLeaves(_ o: Opening, wall: Wall, a: Point2, d: Point2, elevation: Double,
                                      material: SCNMaterial, cut: Double?, wallHalf: Double, to root: SCNNode) {
        // In the cut-away view a door is cut at the same height as the walls.
        let leafHeight = cut.map { min($0, o.height) } ?? o.height
        var n = d.perpendicular
        if o.flipSide { n = -n }
        let s = a + d * (o.offset - o.width / 2), e = a + d * (o.offset + o.width / 2)
        let leaves: [(hinge: Point2, width: Double)] = o.drawnKind == .doubleDoor
            ? [(hinge: s, width: o.width / 2), (hinge: e, width: o.width / 2)]
            : [(hinge: o.hingeAtEnd ? e : s, width: o.width)]
        for leaf in leaves {
            let box = SCNBox(width: 0.035, height: CGFloat(leafHeight), length: CGFloat(leaf.width), chamferRadius: 0)
            box.materials = [material]
            let node = SCNNode(geometry: box)
            // Swung fully open, standing along the wall normal.
            let mid = leaf.hinge + n * (wallHalf + leaf.width / 2)
            node.position = SCNVector3(Float(mid.x), Float(elevation + leafHeight / 2), Float(mid.y))
            node.eulerAngles.y = -Float(atan2(d.y, d.x))
            root.addChildNode(node)
        }
    }

    // MARK: Dressing empty rooms

    /// A bed for a bedroom, a sofa for a living room and a table for a dining room that the scan
    /// left empty. Only used when the user turns on "Dress empty rooms"; nothing is added to the plan.
    static func dressing(for floor: Floor) -> [PlacedIcon] {
        var out: [PlacedIcon] = []
        for room in floor.rooms where !room.isSection && !room.isVoid {
            let symbol: String
            let size: (w: Double, d: Double)
            switch room.kind {
            case .bedroom:
                symbol = "bed.double.fill"
                size = (1.53, 2.03)
            case .living, .family:
                symbol = "sofa.fill"
                size = (2.1, 0.9)
            case .dining:
                symbol = "table.furniture.fill"
                size = (1.8, 1.5)
            default: continue
            }
            let poly = floor.polygon(of: room)
            guard poly.count >= 3 else { continue }
            // Already furnished: leave the room as the scan found it.
            let furnished = floor.icons.contains { FixtureSymbols.isFurniture($0.symbol) && Geometry.contains(poly, $0.position) }
            if furnished { continue }
            let xs = poly.map(\.x), ys = poly.map(\.y)
            guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { continue }
            guard x1 - x0 > size.w + 0.8, y1 - y0 > size.d + 0.8 else { continue }
            // Against the top wall for a bed or a sofa, in the middle for a table.
            let centre = Geometry.centroid(poly)
            var at = centre
            if symbol != "table.furniture.fill" { at = Point2(centre.x, y0 + size.d / 2 + 0.12) }
            guard Geometry.contains(poly, at) else { continue }
            out.append(PlacedIcon(symbol: symbol, position: at, rotation: 0, width: size.w, depth: size.d))
        }
        return out
    }

    // MARK: Cameras

    /// Default turn for the 3D plan view, in radians: square to the page, as in the reference render.
    static let defaultYaw: Float = 0
    /// How steeply the 3D plan looks down, in degrees from the horizon.
    static let defaultPitch: Double = 62

    /// The 3D listing camera: orthographic, looking down at about 55°, turned by `yaw` around the home.
    /// The editor's 3D view and the exported 3D sheet both use it, so they match.
    static func isoCamera(for built: Built, yaw: Float = defaultYaw, pitchDegrees: Double? = nil) -> SCNNode {
        let camera = SCNCamera()
        camera.usesOrthographicProjection = true
        camera.orthographicScale = Double(built.radius) * 1.2
        camera.zNear = 0.1
        camera.zFar = 500
        // A touch of shading where walls meet floors and furniture meets the ground.
        camera.screenSpaceAmbientOcclusionIntensity = 0.9
        camera.screenSpaceAmbientOcclusionRadius = 0.6
        camera.screenSpaceAmbientOcclusionBias = 0.03
        camera.screenSpaceAmbientOcclusionDepthThreshold = 0.2
        camera.screenSpaceAmbientOcclusionNormalThreshold = 0.3
        let node = SCNNode()
        node.camera = camera
        place(node, around: built, yaw: yaw, pitchDegrees: pitchDegrees)
        return node
    }

    /// Moves a camera to look at the home from `yaw`, 55° down.
    static func place(_ node: SCNNode, around built: Built, yaw: Float, pitchDegrees: Double? = nil) {
        // Always above the floor and never past straight down, so the model can't end up upside down.
        let degrees = Float(OrbitMath.clampPitch(pitchDegrees ?? defaultPitch))
        let pitch: Float = degrees * .pi / 180
        let dist = max(built.radius, 2) * 4
        let horizontal = dist * cos(pitch)
        node.position = SCNVector3(built.center.x + horizontal * sin(yaw),
                                   built.center.y + dist * sin(pitch),
                                   built.center.z + horizontal * cos(yaw))
        // Turn, then tilt, with no roll: "up" on screen is always up in the home. (look(at:) can
        // roll the camera over when it is nearly overhead.)
        let turn = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
        let tilt = simd_quatf(angle: -pitch, axis: SIMD3<Float>(1, 0, 0))
        node.simdOrientation = turn * tilt
    }

    /// Renders the iso view to an image for the 3D template.
    static func snapshot(_ floor: Floor, options: Options, size: CGSize) -> UIImage? {
        let built = build(floor, options: options)
        // On the sheet the model sits on white paper.
        built.scene.background.contents = UIColor.white
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = built.scene
        let cam = isoCamera(for: built, pitchDegrees: options.pitchDegrees)
        built.scene.rootNode.addChildNode(cam)
        renderer.pointOfView = cam
        return renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
    }
}
