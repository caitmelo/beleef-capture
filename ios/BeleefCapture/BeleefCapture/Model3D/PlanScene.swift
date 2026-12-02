import Metal
import SceneKit
import UIKit

/// Builds a clean 3D model from the edited plan: walls with real openings, coloured floors,
/// timber doors, glass windows and simple fixtures. Plan (x, y) becomes scene (x, z); y is up.
enum PlanScene {
    static let storeyHeight: Double = 3.0

    struct Built {
        var scene: SCNScene
        var center: SCNVector3
        var radius: Float
        /// Solid wall pieces in plan space, for walk-through collisions.
        var solids: [(Point2, Point2)]
    }

    static func build(_ floor: Floor, template: PlanTemplate, elevation: Double = 0,
                      showFixtures: Bool = true, showFurniture: Bool = true) -> Built {
        let scene = SCNScene()
        scene.background.contents = UIColor.white
        let root = scene.rootNode
        var solids: [(Point2, Point2)] = []

        let wallMat = material(UIColor(white: 0.97, alpha: 1))
        let capMat = material(UIColor(white: 0.08, alpha: 1))
        let timber = material(UIColor(red: 0.66, green: 0.49, blue: 0.32, alpha: 1))
        let glass = material(UIColor(red: 0.72, green: 0.88, blue: 0.95, alpha: 0.45))
        glass.transparencyMode = .dualLayer

        // Floors.
        for room in floor.rooms {
            let poly = floor.polygon(of: room)
            guard poly.count >= 3 else { continue }
            let path = UIBezierPath()
            path.move(to: CGPoint(x: poly[0].x, y: poly[0].y))
            for p in poly.dropFirst() { path.addLine(to: CGPoint(x: p.x, y: p.y)) }
            path.close()
            let shape = SCNShape(path: path, extrusionDepth: 0.02)
            let color = PlanStyle.colourFill(room.kind) ?? UIColor(white: 0.93, alpha: 1)
            shape.materials = [material(template == .mono ? UIColor(white: room.kind.isExternal ? 0.86 : 0.97, alpha: 1) : color)]
            let node = SCNNode(geometry: shape)
            // Path (x, y) → scene (x, 0, y).
            node.eulerAngles.x = .pi / 2
            node.position = SCNVector3(0, Float(elevation), 0)
            root.addChildNode(node)
        }

        // Walls, broken around doors and windows.
        for wall in floor.walls {
            guard case let (a, b)? = floor.ends(of: wall) else { continue }
            let len = a.distance(to: b)
            guard len > 0.02 else { continue }
            let d = (b - a) / len
            let height = wall.height
            let yaw = -Float(atan2(d.y, d.x))

            func piece(from s: Double, to e: Double, bottom: Double, top: Double, mat material: SCNMaterial? = nil) {
                let mat = material ?? wallMat
                guard e - s > 0.005, top - bottom > 0.005 else { return }
                let box = SCNBox(width: CGFloat(e - s), height: CGFloat(top - bottom), length: CGFloat(wall.thickness), chamferRadius: 0)
                box.materials = [mat, mat, mat, mat, capMat, mat]   // dark top, like a plan cut
                let node = SCNNode(geometry: box)
                let mid = a + d * ((s + e) / 2)
                node.position = SCNVector3(Float(mid.x), Float(elevation + (bottom + top) / 2), Float(mid.y))
                node.eulerAngles.y = yaw
                root.addChildNode(node)
            }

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
                if o.kind == .window {
                    piece(from: s, to: e, bottom: 0, top: o.sill)
                    piece(from: s, to: e, bottom: o.sill, top: head, mat: glass)
                    solids.append((a + d * s, a + d * e))
                } else if o.kind == .door || o.kind == .doubleDoor {
                    addDoorLeaves(o, wall: wall, a: a, d: d, elevation: elevation, material: timber, to: root)
                } else if o.kind == .slidingDoor {
                    piece(from: s, to: (s + e) / 2, bottom: 0, top: head, mat: glass)
                }
                cursor = max(cursor, e)
            }
            if cursor < len {
                piece(from: cursor, to: len, bottom: 0, top: height)
                solids.append((a + d * cursor, b))
            }
        }

        // Fixtures as simple solids.
        let fixtureMat = material(UIColor(white: 0.99, alpha: 1))
        for icon in floor.icons {
            guard FixtureSymbols.isFurniture(icon.symbol) ? showFurniture : showFixtures else { continue }
            let h = fixtureHeight(icon.symbol)
            guard h > 0 else { continue }
            let box = SCNBox(width: CGFloat(icon.width), height: CGFloat(h), length: CGFloat(icon.depth), chamferRadius: 0.03)
            box.materials = [icon.symbol == "bed.double.fill" ? material(UIColor(white: 0.93, alpha: 1)) : fixtureMat]
            let node = SCNNode(geometry: box)
            node.position = SCNVector3(Float(icon.position.x), Float(elevation + h / 2), Float(icon.position.y))
            node.eulerAngles.y = -Float(icon.rotation)
            root.addChildNode(node)
        }

        // Light.
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 650
        root.addChildNode(ambient)
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 650
        sun.light?.castsShadow = true
        sun.light?.shadowMode = .deferred
        sun.light?.shadowColor = UIColor.black.withAlphaComponent(0.25)
        sun.eulerAngles = SCNVector3(-Float.pi / 3, Float.pi / 5, 0)
        root.addChildNode(sun)

        let b = floor.bounds ?? (min: Point2.zero, max: Point2(10, 10))
        let center = SCNVector3(Float((b.min.x + b.max.x) / 2), Float(elevation + 1.2), Float((b.min.y + b.max.y) / 2))
        let radius = Float(max(b.max.x - b.min.x, b.max.y - b.min.y) / 2)
        return Built(scene: scene, center: center, radius: max(radius, 2), solids: solids)
    }

    private static func addDoorLeaves(_ o: Opening, wall: Wall, a: Point2, d: Point2, elevation: Double,
                                      material: SCNMaterial, to root: SCNNode) {
        var n = d.perpendicular
        if o.flipSide { n = -n }
        let s = a + d * (o.offset - o.width / 2), e = a + d * (o.offset + o.width / 2)
        let leaves: [(hinge: Point2, width: Double)] = o.kind == .doubleDoor
            ? [(hinge: s, width: o.width / 2), (hinge: e, width: o.width / 2)]
            : [(hinge: o.hingeAtEnd ? e : s, width: o.width)]
        for leaf in leaves {
            let box = SCNBox(width: 0.035, height: CGFloat(o.height), length: CGFloat(leaf.width), chamferRadius: 0)
            box.materials = [material]
            let node = SCNNode(geometry: box)
            // Swung fully open, standing along the wall normal.
            let mid = leaf.hinge + n * (wall.thickness / 2 + leaf.width / 2)
            node.position = SCNVector3(Float(mid.x), Float(elevation + o.height / 2), Float(mid.y))
            node.eulerAngles.y = -Float(atan2(d.y, d.x))
            root.addChildNode(node)
        }
    }

    static func fixtureHeight(_ symbol: String) -> Double {
        switch symbol {
        case "toilet.fill": return 0.42
        case "bathtub.fill": return 0.55
        case "sink.fill", "stove.fill", "oven.fill", "dishwasher.fill", "washer.fill", "dryer.fill", "cabinet.fill": return 0.88
        case "refrigerator.fill": return 1.8
        case "bed.double.fill": return 0.5
        case "sofa.fill": return 0.8
        case "table.furniture.fill": return 0.75
        case "chair.fill": return 0.85
        case "tv.fill": return 0.6
        case "fireplace.fill": return 1.1
        case "stairs": return 0.2
        case "car.fill": return 1.4
        default: return 0
        }
    }

    static func material(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = color
        m.lightingModel = .physicallyBased
        m.roughness.contents = 0.85
        m.isDoubleSided = true
        return m
    }

    /// Fixed isometric camera, as on a 3D listing plan.
    static func isoCamera(for built: Built) -> SCNNode {
        let camera = SCNCamera()
        camera.usesOrthographicProjection = true
        camera.orthographicScale = Double(built.radius) * 1.25
        camera.zNear = 0.1
        camera.zFar = 500
        let node = SCNNode()
        node.camera = camera
        let dist = built.radius * 4
        node.position = SCNVector3(built.center.x - dist * 0.55, built.center.y + dist * 0.9, built.center.z + dist * 0.75)
        node.look(at: built.center)
        return node
    }

    /// Renders the iso view to an image for the 3D template.
    static func snapshot(_ floor: Floor, template: PlanTemplate, size: CGSize) -> UIImage? {
        let built = build(floor, template: template)
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = built.scene
        let cam = isoCamera(for: built)
        built.scene.rootNode.addChildNode(cam)
        renderer.pointOfView = cam
        return renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
    }
}
