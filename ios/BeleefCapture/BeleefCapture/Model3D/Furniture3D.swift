import SceneKit
import UIKit

/// Simple furnished models for the 3D plan, built from soft-edged boxes and cylinders in the
/// reference render's palette: greys, whites and timber. Each model sits in a box `width` wide
/// (x) and `depth` deep (z), centred on the origin, with its back at -z (against the wall).
enum Furniture3D {
    // The palette.
    static let white = UIColor(white: 0.97, alpha: 1)
    static let linen = UIColor(red: 0.93, green: 0.92, blue: 0.90, alpha: 1)
    static let midGrey = UIColor(white: 0.62, alpha: 1)
    static let charcoal = UIColor(white: 0.30, alpha: 1)
    static let slate = UIColor(red: 0.42, green: 0.46, blue: 0.54, alpha: 1)
    static let timber = UIColor(red: 0.62, green: 0.47, blue: 0.33, alpha: 1)
    static let paleTimber = UIColor(red: 0.80, green: 0.68, blue: 0.52, alpha: 1)
    static let steel = UIColor(white: 0.78, alpha: 1)
    static let glassBlue = UIColor(red: 0.72, green: 0.88, blue: 0.95, alpha: 0.45)

    private static var materials: [String: SCNMaterial] = [:]

    static func mat(_ color: UIColor, rough: CGFloat = 0.85) -> SCNMaterial {
        let key = color.hexString + "\(rough)" + "\(color.cgColor.alpha)"
        if let hit = materials[key] { return hit }
        let m = SCNMaterial()
        m.diffuse.contents = color
        m.lightingModel = .physicallyBased
        m.roughness.contents = rough
        m.isDoubleSided = true
        if color.cgColor.alpha < 1 { m.transparencyMode = .dualLayer }
        materials[key] = m
        return m
    }

    /// A box with its centre at (x, z) and its base at `y`.
    @discardableResult
    static func box(_ parent: SCNNode, x: Double, z: Double, y: Double, w: Double, h: Double, d: Double,
                    color: UIColor, round: Double = 0.02) -> SCNNode {
        let chamfer = max(0, min(round, min(w, h, d) / 2 - 0.001))
        let geometry = SCNBox(width: CGFloat(max(w, 0.005)), height: CGFloat(max(h, 0.005)), length: CGFloat(max(d, 0.005)),
                              chamferRadius: CGFloat(chamfer))
        geometry.materials = [mat(color)]
        let node = SCNNode(geometry: geometry)
        node.position = SCNVector3(Float(x), Float(y + h / 2), Float(z))
        parent.addChildNode(node)
        return node
    }

    /// An upright cylinder with its base at `y`.
    @discardableResult
    static func cylinder(_ parent: SCNNode, x: Double, z: Double, y: Double, radius: Double, h: Double, color: UIColor) -> SCNNode {
        let geometry = SCNCylinder(radius: CGFloat(max(radius, 0.005)), height: CGFloat(max(h, 0.005)))
        geometry.materials = [mat(color)]
        let node = SCNNode(geometry: geometry)
        node.position = SCNVector3(Float(x), Float(y + h / 2), Float(z))
        parent.addChildNode(node)
        return node
    }

    /// The model for a plan symbol, or nil when there is none (the caller then draws a plain block).
    static func model(_ symbol: String, width w: Double, depth d: Double) -> SCNNode? {
        let n = SCNNode()
        switch symbol {
        case "bed.double.fill":
            // Base, mattress, two pillows at the head (back), and a throw across the foot.
            box(n, x: 0, z: 0, y: 0, w: w, h: 0.28, d: d, color: charcoal)
            box(n, x: 0, z: -d / 2 + 0.03, y: 0, w: w, h: 0.95, d: 0.06, color: charcoal)
            box(n, x: 0, z: 0.02, y: 0.28, w: w * 0.97, h: 0.22, d: d * 0.95, color: white, round: 0.06)
            let pw = w * 0.4
            box(n, x: -w * 0.24, z: -d / 2 + 0.34, y: 0.5, w: pw, h: 0.11, d: 0.42, color: linen, round: 0.05)
            box(n, x: w * 0.24, z: -d / 2 + 0.34, y: 0.5, w: pw, h: 0.11, d: 0.42, color: linen, round: 0.05)
            box(n, x: 0, z: d * 0.2, y: 0.5, w: w * 0.99, h: 0.035, d: d * 0.5, color: slate, round: 0.015)
        case "sofa.fill":
            let arm = min(0.18, w * 0.1)
            box(n, x: 0, z: 0.03, y: 0, w: w, h: 0.38, d: d * 0.94, color: midGrey, round: 0.05)
            box(n, x: 0, z: -d / 2 + 0.11, y: 0.3, w: w, h: 0.48, d: 0.22, color: midGrey, round: 0.06)
            box(n, x: -w / 2 + arm / 2, z: 0.03, y: 0.3, w: arm, h: 0.28, d: d * 0.94, color: midGrey, round: 0.05)
            box(n, x: w / 2 - arm / 2, z: 0.03, y: 0.3, w: arm, h: 0.28, d: d * 0.94, color: midGrey, round: 0.05)
            let seats = max(2, Int((w / 0.75).rounded()))
            let sw = (w - 2 * arm) / Double(seats)
            for i in 0..<seats {
                let x = -w / 2 + arm + sw * (Double(i) + 0.5)
                box(n, x: x, z: 0.1, y: 0.38, w: sw * 0.95, h: 0.1, d: d * 0.62, color: UIColor(white: 0.70, alpha: 1), round: 0.04)
            }
        case "table.furniture.fill":
            // A table with chairs tucked in along both long sides.
            let tw = w * 0.82, td = d * 0.56
            box(n, x: 0, z: 0, y: 0.7, w: tw, h: 0.05, d: td, color: white, round: 0.015)
            for sx in [-1.0, 1.0] {
                for sz in [-1.0, 1.0] {
                    box(n, x: sx * (tw / 2 - 0.07), z: sz * (td / 2 - 0.07), y: 0, w: 0.05, h: 0.7, d: 0.05, color: paleTimber, round: 0.005)
                }
            }
            let chairs = max(1, Int((tw / 0.62).rounded(.down)))
            for i in 0..<chairs {
                let x = -tw / 2 + tw * (Double(i) + 0.5) / Double(chairs)
                for side in [-1.0, 1.0] {
                    let chair = SCNNode()
                    addChair(chair, size: 0.44)
                    chair.position = SCNVector3(Float(x), 0, Float(side * (td / 2 + 0.16)))
                    // Facing the table.
                    chair.eulerAngles.y = side > 0 ? .pi : 0
                    n.addChildNode(chair)
                }
            }
        case "chair.fill":
            addChair(n, size: min(w, d))
        case "desk.fill", "desk":
            box(n, x: 0, z: 0, y: 0.7, w: w, h: 0.04, d: d, color: white, round: 0.01)
            box(n, x: -w / 2 + 0.03, z: 0, y: 0, w: 0.04, h: 0.7, d: d * 0.9, color: white, round: 0.005)
            box(n, x: w / 2 - 0.03, z: 0, y: 0, w: 0.04, h: 0.7, d: d * 0.9, color: white, round: 0.005)
        case "tv.fill":
            box(n, x: 0, z: 0, y: 0, w: w, h: 0.42, d: max(d, 0.3), color: paleTimber, round: 0.01)
            box(n, x: 0, z: -max(d, 0.3) / 2 + 0.05, y: 0.46, w: w * 0.8, h: 0.6, d: 0.04, color: UIColor(white: 0.1, alpha: 1), round: 0.005)
        case "toilet.fill":
            box(n, x: 0, z: -d / 2 + 0.09, y: 0.38, w: w * 0.95, h: 0.36, d: 0.17, color: white, round: 0.03)
            let bowl = cylinder(n, x: 0, z: 0.08, y: 0, radius: min(w, d * 0.7) / 2 * 0.92, h: 0.4, color: white)
            bowl.scale = SCNVector3(1, 1, Float(max(1, d * 0.68 / max(w * 0.92, 0.01))))
            let seat = cylinder(n, x: 0, z: 0.08, y: 0.4, radius: min(w, d * 0.7) / 2 * 0.95, h: 0.03, color: linen)
            seat.scale = bowl.scale
        case "sink.fill":
            // A vanity: timber cabinet, stone top, an inset basin and a tap.
            box(n, x: 0, z: 0, y: 0, w: w, h: 0.8, d: d, color: timber, round: 0.01)
            box(n, x: 0, z: 0, y: 0.8, w: w * 1.01, h: 0.04, d: d * 1.01, color: white, round: 0.008)
            box(n, x: 0, z: 0.02, y: 0.835, w: min(w * 0.6, 0.5), h: 0.012, d: d * 0.55, color: steel, round: 0.004)
            cylinder(n, x: 0, z: -d * 0.33, y: 0.84, radius: 0.015, h: 0.12, color: steel)
        case "bathtub.fill":
            box(n, x: 0, z: 0, y: 0, w: w, h: 0.55, d: d, color: white, round: 0.06)
            box(n, x: 0, z: 0, y: 0.54, w: w * 0.84, h: 0.015, d: d * 0.7, color: UIColor(red: 0.82, green: 0.92, blue: 0.95, alpha: 1), round: 0.006)
            cylinder(n, x: -w * 0.42, z: 0, y: 0.55, radius: 0.015, h: 0.12, color: steel)
        case "shower.fill":
            // A low tray and two glass screens on the open sides.
            box(n, x: 0, z: 0, y: 0, w: w, h: 0.04, d: d, color: white, round: 0.01)
            box(n, x: 0, z: d / 2 - 0.01, y: 0.04, w: w, h: 1.1, d: 0.015, color: glassBlue, round: 0)
            box(n, x: w / 2 - 0.01, z: 0, y: 0.04, w: 0.015, h: 1.1, d: d, color: glassBlue, round: 0)
            cylinder(n, x: -w * 0.3, z: -d * 0.3, y: 0.04, radius: 0.04, h: 0.01, color: steel)
        case "stove.fill":
            box(n, x: 0, z: 0, y: 0, w: w, h: 0.88, d: d, color: white, round: 0.01)
            box(n, x: 0, z: 0, y: 0.88, w: w * 0.92, h: 0.012, d: d * 0.85, color: UIColor(white: 0.1, alpha: 1), round: 0.004)
            for sx in [-1.0, 1.0] {
                for sz in [-1.0, 1.0] {
                    cylinder(n, x: sx * w * 0.22, z: sz * d * 0.2, y: 0.892, radius: min(w, d) * 0.1, h: 0.004, color: UIColor(white: 0.32, alpha: 1))
                }
            }
        case "oven.fill", "dishwasher.fill", "washer.fill", "dryer.fill":
            box(n, x: 0, z: 0, y: 0, w: w, h: 0.88, d: d, color: white, round: 0.01)
            box(n, x: 0, z: d / 2, y: 0.2, w: w * 0.8, h: 0.5, d: 0.01, color: steel, round: 0.003)
        case "refrigerator.fill":
            box(n, x: 0, z: 0, y: 0, w: w, h: 1.2, d: d, color: steel, round: 0.02)
        case "cabinet.fill", "robe.builtin", "pantry.builtin", "linen.builtin", "store.builtin", "joinery.builtin":
            // Joinery, cut at bench height so the room behind still reads.
            box(n, x: 0, z: 0, y: 0, w: w, h: 0.9, d: d, color: white, round: 0.01)
            if symbol == "robe.builtin" {
                // A hanging rail with clothes, seen from above.
                box(n, x: 0, z: 0, y: 0.9, w: w * 0.94, h: 0.02, d: 0.03, color: steel, round: 0.005)
                let hangers = max(3, Int(w / 0.12))
                for i in 0..<hangers {
                    let x = -w * 0.45 + w * 0.9 * Double(i) / Double(max(1, hangers - 1))
                    let shade = [slate, midGrey, timber, linen][i % 4]
                    box(n, x: x, z: 0, y: 0.905, w: 0.04, h: 0.02, d: d * 0.75, color: shade, round: 0.004)
                }
            }
        case "bench.island", "sink.kitchen", "vanity.double":
            box(n, x: 0, z: 0, y: 0, w: w, h: 0.86, d: d, color: white, round: 0.01)
            box(n, x: 0, z: 0, y: 0.86, w: w * 1.01, h: 0.04, d: d * 1.02, color: white, round: 0.008)
        case "bench.builtin", "bar.builtin":
            let high = symbol == "bar.builtin" ? 1.05 : 0.45
            box(n, x: 0, z: 0, y: 0, w: w, h: high - 0.04, d: d, color: symbol == "bar.builtin" ? timber : white, round: 0.01)
            box(n, x: 0, z: 0, y: high - 0.04, w: w * 1.01, h: 0.04, d: d * 1.02, color: white, round: 0.008)
        case "fireplace.fill":
            box(n, x: 0, z: 0, y: 0, w: w, h: 1.1, d: d, color: white, round: 0.01)
            box(n, x: 0, z: d / 2, y: 0.12, w: w * 0.6, h: 0.5, d: 0.02, color: UIColor(white: 0.08, alpha: 1), round: 0.004)
        case "car.fill":
            addCar(n, width: w, length: d)
        case "tree.fill":
            cylinder(n, x: 0, z: 0, y: 0, radius: min(w, d) * 0.16, h: 0.35, color: white)
            let leaves = SCNSphere(radius: CGFloat(min(w, d) * 0.4))
            leaves.materials = [mat(UIColor(red: 0.30, green: 0.55, blue: 0.28, alpha: 1))]
            let top = SCNNode(geometry: leaves)
            top.position = SCNVector3(0, Float(0.35 + min(w, d) * 0.3), 0)
            n.addChildNode(top)
        default:
            return nil
        }
        return n
    }

    static func addChair(_ n: SCNNode, size: Double) {
        let s = max(0.36, min(size, 0.55))
        box(n, x: 0, z: 0.02, y: 0.4, w: s, h: 0.06, d: s * 0.95, color: paleTimber, round: 0.02)
        box(n, x: 0, z: -s / 2 + 0.03, y: 0.44, w: s, h: 0.42, d: 0.05, color: paleTimber, round: 0.02)
        for sx in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                box(n, x: sx * (s / 2 - 0.04), z: sz * (s / 2 - 0.05), y: 0, w: 0.035, h: 0.4, d: 0.035, color: charcoal, round: 0.004)
            }
        }
    }

    /// A car, nose towards -z: dark body, cabin with glass, four wheels.
    static func addCar(_ n: SCNNode, width w: Double, length l: Double) {
        let bodyColor = UIColor(white: 0.22, alpha: 1)
        box(n, x: 0, z: 0, y: 0.22, w: w * 0.96, h: 0.5, d: l * 0.98, color: bodyColor, round: 0.12)
        // The cabin sits back from the bonnet; its sides are dark glass.
        box(n, x: 0, z: l * 0.06, y: 0.7, w: w * 0.82, h: 0.42, d: l * 0.5, color: UIColor(white: 0.12, alpha: 1), round: 0.14)
        box(n, x: 0, z: l * 0.06, y: 1.1, w: w * 0.7, h: 0.03, d: l * 0.36, color: bodyColor, round: 0.01)
        for sx in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                let wheel = cylinder(n, x: sx * (w / 2 - 0.1), z: sz * l * 0.3, y: 0, radius: 0.32, h: 0.2, color: UIColor(white: 0.08, alpha: 1))
                wheel.eulerAngles.z = .pi / 2
                wheel.position.y = 0.32
            }
        }
        // Headlights.
        box(n, x: -w * 0.32, z: -l * 0.485, y: 0.5, w: w * 0.18, h: 0.08, d: 0.02, color: UIColor(white: 0.9, alpha: 1), round: 0.005)
        box(n, x: w * 0.32, z: -l * 0.485, y: 0.5, w: w * 0.18, h: 0.08, d: 0.02, color: UIColor(white: 0.9, alpha: 1), round: 0.005)
    }
}
