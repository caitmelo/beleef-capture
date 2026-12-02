import UIKit

struct AgencyBrand: Codable, Equatable {
    var agency: String
    var logoText: String
    var disclaimer: String

    static let beleef = AgencyBrand(agency: "Beleef", logoText: "", disclaimer: "")
}

/// One finished sheet. Normal use keeps a single style. Test mode can hold several.
enum PlanStyle: String, CaseIterable, Identifiable, Codable {
    case ausrealty2d
    case stone2d
    case stone3d

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ausrealty2d: return "Ausrealty"
        case .stone2d: return "Stone"
        case .stone3d: return "Stone 3D"
        }
    }

    var detail: String {
        switch self {
        case .ausrealty2d: return "Black and white plan"
        case .stone2d: return "Coloured plan"
        case .stone3d: return "Furnished 3D view"
        }
    }
}

struct PlanPoint: Codable, Equatable {
    var x: Double
    var y: Double
}

struct PlanOpening: Codable, Equatable {
    var kind: String
    var x1: Double
    var y1: Double
    var x2: Double
    var y2: Double
}

struct PlanFixture: Codable, Equatable {
    var kind: String
    var x: Double
    var y: Double
    var w: Double
    var d: Double
}

struct PlanRoom: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var kind: String
    var floor: String
    var x: Double
    var y: Double
    var width: Double
    var depth: Double
    var objects: [String]
    var confidence: Double
    var polygon: [PlanPoint]
    var openings: [PlanOpening]
    var fixtures: [PlanFixture]

    init(id: String, name: String, kind: String, floor: String, x: Double, y: Double, width: Double, depth: Double, objects: [String], confidence: Double = 0.9, polygon: [PlanPoint] = [], openings: [PlanOpening] = [], fixtures: [PlanFixture] = []) {
        self.id = id
        self.name = name
        self.kind = kind
        self.floor = floor
        self.x = x
        self.y = y
        self.width = width
        self.depth = depth
        self.objects = objects
        self.confidence = confidence
        self.polygon = polygon
        self.openings = openings
        self.fixtures = fixtures
    }

    enum CodingKeys: String, CodingKey {
        case id, name, kind, floor, x, y, width, depth, objects, confidence, polygon, openings, fixtures
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "room"
        floor = try c.decodeIfPresent(String.self, forKey: .floor) ?? "Ground floor"
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 1
        depth = try c.decodeIfPresent(Double.self, forKey: .depth) ?? 1
        objects = try c.decodeIfPresent([String].self, forKey: .objects) ?? []
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence) ?? 0.9
        polygon = try c.decodeIfPresent([PlanPoint].self, forKey: .polygon) ?? []
        openings = try c.decodeIfPresent([PlanOpening].self, forKey: .openings) ?? []
        fixtures = try c.decodeIfPresent([PlanFixture].self, forKey: .fixtures) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(kind, forKey: .kind)
        try c.encode(floor, forKey: .floor)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(width, forKey: .width)
        try c.encode(depth, forKey: .depth)
        try c.encode(objects, forKey: .objects)
        try c.encode(confidence, forKey: .confidence)
        try c.encode(polygon, forKey: .polygon)
        try c.encode(openings, forKey: .openings)
        try c.encode(fixtures, forKey: .fixtures)
    }

    var area: Double { width * depth }
    var outdoor: Bool {
        kind == "outdoor" || kind == "deck" || kind == "patio" || kind == "balcony" || kind == "alfresco" || kind == "pool"
    }
    var garage: Bool { kind == "garage" }
}

enum FloorPlanKit {
    static let teal = UIColor(red: 0, green: 185.0 / 255.0, blue: 188.0 / 255.0, alpha: 1)
    static let ink = UIColor(red: 58.0 / 255.0, green: 67.0 / 255.0, blue: 82.0 / 255.0, alpha: 1)
    static let outdoor = UIColor(white: 211.0 / 255.0, alpha: 1)
    static let grass = UIColor(red: 57.0 / 255.0, green: 176.0 / 255.0, blue: 84.0 / 255.0, alpha: 1)
    static let tree = UIColor(red: 36.0 / 255.0, green: 130.0 / 255.0, blue: 62.0 / 255.0, alpha: 1)
    static let stonePaper = UIColor(red: 255.0 / 255.0, green: 255.0 / 255.0, blue: 255.0 / 255.0, alpha: 1)
    static let cream = UIColor(red: 243.0 / 255.0, green: 226.0 / 255.0, blue: 196.0 / 255.0, alpha: 1)
    static let tile = UIColor(red: 168.0 / 255.0, green: 210.0 / 255.0, blue: 214.0 / 255.0, alpha: 1)

    static let stoneNote = "PLEASE NOTE: These Floorplan + Site Plans have been generated for marketing purposes and are to be used as a guide only. While all care is taken, no guarantee can be given in respect of accuracy; sizes and dimensions are approximate, actual may vary."
    static let stone3DNote = "The floor plan is not to scale; measurements are indicative and in metres. All features included in this 3D plan are for inspiration purposes only. This is not an exact replica of the property or the position of exterior elements. Plans should not be relied on. Interested parties should make and rely on their own enquiries."
    static let ausrealtyNote = "Scale in metres. Indicative only. Dimensions are approximate. All information contained herein is gathered from sources we believe to be reliable. However we cannot guarantee its accuracy and interested persons should rely on their own enquiries."

    /// Largest unnamed bedroom becomes the next Bed number, starting at Bed 1. Names already typed are kept.
    static func label(_ rooms: [PlanRoom]) -> [PlanRoom] {
        var copy = rooms
        let used = copy.compactMap { room -> Int? in
            guard room.kind == "bedroom" else { return nil }
            let parts = room.name.split(separator: " ")
            guard parts.count == 2, parts[0].lowercased() == "bed" else { return nil }
            return Int(parts[1])
        }
        var next = (used.max() ?? 0) + 1
        let openBeds = copy.enumerated().filter { $0.element.kind == "bedroom" && $0.element.name.isEmpty }.sorted { $0.element.area > $1.element.area }
        for item in openBeds {
            copy[item.offset].name = "Bed \(next)"
            next += 1
        }
        for index in copy.indices where copy[index].name.isEmpty {
            switch copy[index].kind {
            case "bathroom":
                copy[index].name = copy[index].area < 3 ? "WC" : (copy[index].area < 8 ? "Ensuite" : "Bath")
            case "kitchen": copy[index].name = "Kitchen"
            case "living": copy[index].name = "Living"
            case "dining": copy[index].name = "Dining"
            case "laundry": copy[index].name = "L'dry"
            case "wir": copy[index].name = "Robe"
            case "hall": copy[index].name = "Hall"
            case "entry": copy[index].name = "Entry"
            case "patio": copy[index].name = "Patio"
            case "deck": copy[index].name = "Deck"
            case "alfresco": copy[index].name = "Alfresco"
            case "balcony", "outdoor": copy[index].name = "Balcony"
            case "pool": copy[index].name = "Pool"
            case "garage": copy[index].name = "Lock Up Garage"
            case "office": copy[index].name = "Study"
            case "room": copy[index].name = "Room"
            default: break
            }
        }
        return copy
    }

    static func sampleRooms() -> [PlanRoom] {
        let raw: [PlanRoom] = [
            PlanRoom(id: "living", name: "", kind: "living", floor: "Ground floor", x: 0, y: 0, width: 5.4, depth: 4.0, objects: ["sofa", "door", "window"]),
            PlanRoom(id: "dining", name: "", kind: "dining", floor: "Ground floor", x: 5.4, y: 0, width: 3.6, depth: 4.0, objects: ["table"]),
            PlanRoom(id: "kitchen", name: "", kind: "kitchen", floor: "Ground floor", x: 5.4, y: 4.0, width: 3.6, depth: 2.6, objects: ["stove", "sink"]),
            PlanRoom(id: "bed1", name: "", kind: "bedroom", floor: "Ground floor", x: 0, y: 4.0, width: 3.6, depth: 3.2, objects: ["bed", "window"]),
            PlanRoom(id: "bath", name: "", kind: "bathroom", floor: "Ground floor", x: 3.6, y: 4.0, width: 1.8, depth: 3.2, objects: ["toilet", "bathtub"]),
            PlanRoom(id: "bed2", name: "", kind: "bedroom", floor: "Ground floor", x: 0, y: 7.2, width: 3.6, depth: 3.1, objects: ["bed"]),
            PlanRoom(id: "laundry", name: "", kind: "laundry", floor: "Ground floor", x: 3.6, y: 7.2, width: 2.4, depth: 3.1, objects: ["washer"]),
            PlanRoom(id: "balcony", name: "", kind: "outdoor", floor: "Ground floor", x: -1.8, y: 0, width: 1.8, depth: 7.2, objects: []),
            PlanRoom(id: "garage", name: "", kind: "garage", floor: "Lower ground", x: 0, y: 0, width: 5.6, depth: 6.2, objects: ["car"]),
        ]
        return label(raw)
    }

    static func render(
        style: PlanStyle,
        rooms: [PlanRoom],
        address: String,
        includeSite: Bool,
        brand: AgencyBrand = .beleef,
        sitePhoto: UIImage? = nil,
        internalOverride: Double? = nil,
        externalOverride: Double? = nil
    ) -> UIImage {
        let size = CGSize(width: 1600, height: 1100)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            let ctx = context.cgContext
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            switch style {
            case .ausrealty2d:
                drawAusrealty(ctx, size: size, rooms: rooms, address: address, includeSite: includeSite, brand: brand, sitePhoto: sitePhoto, internalOverride: internalOverride)
            case .stone2d:
                drawStone2D(ctx, size: size, rooms: rooms, address: address, includeSite: includeSite, brand: brand, sitePhoto: sitePhoto, internalOverride: internalOverride, externalOverride: externalOverride)
            case .stone3d:
                drawStone3D(ctx, size: size, rooms: rooms, address: address, brand: brand)
            }
        }
    }

    static func pdf(image: UIImage) -> Data {
        let page = CGRect(x: 0, y: 0, width: 841, height: 595)
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        return renderer.pdfData { context in
            context.beginPage()
            image.draw(in: page.insetBy(dx: 18, dy: 18))
        }
    }

    static func save(id: String, style: PlanStyle, image: UIImage) -> URL {
        let url = ScanArchive.folder(id).appendingPathComponent("plan-\(style.rawValue).png")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? image.pngData()?.write(to: url, options: .atomic)
        let pdfURL = url.deletingPathExtension().appendingPathExtension("pdf")
        try? pdf(image: image).write(to: pdfURL, options: .atomic)
        return url
    }

    static func savedImages(id: String) -> [(PlanStyle, UIImage)] {
        PlanStyle.allCases.compactMap { style in
            let url = ScanArchive.folder(id).appendingPathComponent("plan-\(style.rawValue).png")
            guard let image = UIImage(contentsOfFile: url.path) else { return nil }
            return (style, image)
        }
    }

    static func internalArea(_ rooms: [PlanRoom]) -> Double {
        rooms.filter { !$0.outdoor && !$0.garage }.reduce(0) { $0 + $1.area }
    }

    static func externalArea(_ rooms: [PlanRoom]) -> Double {
        rooms.filter { $0.outdoor }.reduce(0) { $0 + $1.area }
    }

    // MARK: Stone 2D

    private static func drawStone2D(_ ctx: CGContext, size: CGSize, rooms: [PlanRoom], address: String, includeSite: Bool, brand: AgencyBrand, sitePhoto: UIImage?, internalOverride: Double?, externalOverride: Double?) {
        let street = address.components(separatedBy: ",").first ?? address
        let suburb = address.components(separatedBy: ",").dropFirst().joined(separator: ",").trimmingCharacters(in: .whitespaces)
        drawText(street.isEmpty ? "Address" : street, at: CGPoint(x: 48, y: 46), font: .systemFont(ofSize: 28, weight: .semibold), color: ink, ctx: ctx)
        if !suburb.isEmpty {
            drawText(suburb, at: CGPoint(x: 48, y: 80), font: .systemFont(ofSize: 28, weight: .bold), color: teal, ctx: ctx)
        }
        drawSyntheticBanner(address, at: CGPoint(x: 48, y: 112), ctx: ctx)
        stoneLogo(ctx, origin: CGPoint(x: size.width - 250, y: 36), word: brand.logoText.isEmpty ? "STONE" : brand.logoText)

        let planRooms = rooms.filter { $0.floor == rooms.first?.floor }
        let bounds = union(planRooms)
        let planRect = CGRect(x: 70, y: 140, width: includeSite ? size.width * 0.62 : size.width - 140, height: size.height - 280)
        drawRooms(ctx, rooms: planRooms, bounds: bounds, rect: planRect, stone: true, uppercase: true)
        let floorName = (planRooms.first?.floor ?? "Ground floor").uppercased()
        drawText(floorName, at: CGPoint(x: planRect.midX - 70, y: planRect.maxY + 16), font: .systemFont(ofSize: 14, weight: .medium), color: .darkGray, ctx: ctx)

        if includeSite {
            let site = CGRect(x: planRect.maxX + 36, y: 170, width: size.width - planRect.maxX - 80, height: planRect.height - 20)
            drawStoneSite(ctx, rect: site, rooms: planRooms, photo: sitePhoto)
        }

        let internalM = internalOverride ?? internalArea(rooms)
        let externalM = externalOverride ?? externalArea(rooms)
        drawText("INTERNAL:   \(Int(internalM.rounded())) sqm", at: CGPoint(x: 48, y: size.height - 92), font: .systemFont(ofSize: 16, weight: .bold), color: .black, ctx: ctx)
        drawText("EXTERNAL:   \(Int(externalM.rounded())) sqm", at: CGPoint(x: 48, y: size.height - 68), font: .systemFont(ofSize: 16, weight: .bold), color: .black, ctx: ctx)
        let note = brand.disclaimer.isEmpty ? stoneNote : brand.disclaimer
        drawWrapped(note, in: CGRect(x: 48, y: size.height - 48, width: size.width - 160, height: 40), font: .systemFont(ofSize: 9), color: .darkGray, ctx: ctx)
        northArrow(ctx, center: CGPoint(x: size.width - 70, y: size.height - 70), teal: true)
    }

    private static func drawStoneSite(_ ctx: CGContext, rect: CGRect, rooms: [PlanRoom], photo: UIImage?) {
        if let photo {
            drawPhoto(photo, in: rect.insetBy(dx: 4, dy: 4))
            UIColor.black.setStroke()
            let border = UIBezierPath(rect: rect)
            border.lineWidth = 2
            border.stroke()
            return
        }
        drawFootprintSite(ctx, rect: rect, rooms: rooms)
    }

    // MARK: Ausrealty 2D

    private static func drawAusrealty(_ ctx: CGContext, size: CGSize, rooms: [PlanRoom], address: String, includeSite: Bool, brand: AgencyBrand, sitePhoto: UIImage?, internalOverride: Double?) {
        var cursorY: CGFloat = 36
        if includeSite {
            let site = CGRect(x: 36, y: cursorY, width: size.width - 72, height: 360)
            drawAusrealtySite(ctx, rect: site, rooms: rooms.filter { $0.floor == "Ground floor" }, address: address, photo: sitePhoto)
            if !brand.logoText.isEmpty {
                drawText(brand.logoText, at: CGPoint(x: size.width - 220, y: 8), font: .systemFont(ofSize: 14, weight: .bold), color: .black, ctx: ctx)
            }
            cursorY = site.maxY + 28
            drawSyntheticBanner(address, at: CGPoint(x: 48, y: 8), ctx: ctx)
            drawText("BUILDING FOOTPRINT — ROOF AND SITE BOUNDARY UNKNOWN", at: CGPoint(x: 48, y: cursorY - 22), font: .systemFont(ofSize: 13, weight: .bold), color: .black, ctx: ctx)
        }
        let floors = Dictionary(grouping: rooms, by: \.floor)
        let names = floors.keys.sorted()
        let count = max(names.count, 1)
        let gap: CGFloat = 24
        let width = (size.width - 96 - gap * CGFloat(count - 1)) / CGFloat(count)
        for (index, name) in names.enumerated() {
            let block = floors[name] ?? []
            let rect = CGRect(x: 48 + CGFloat(index) * (width + gap), y: cursorY, width: width, height: size.height - cursorY - 90)
            drawRooms(ctx, rooms: block, bounds: union(block), rect: rect.insetBy(dx: 8, dy: 28), stone: false, uppercase: false)
            let title = name.uppercased()
            let titleWidth = (title as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 14, weight: .bold)]).width
            drawText(title, at: CGPoint(x: rect.midX - titleWidth / 2, y: rect.maxY - 22), font: .systemFont(ofSize: 14, weight: .bold), color: .black, ctx: ctx)
        }
        zArrow(ctx, origin: CGPoint(x: 48, y: size.height - 56))
        let area = "Internal Area : \(Int((internalOverride ?? internalArea(rooms)).rounded())) m²"
        let areaWidth = (area as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 14, weight: .bold)]).width
        drawText(area, at: CGPoint(x: size.width - 48 - areaWidth, y: size.height - 52), font: .systemFont(ofSize: 14, weight: .bold), color: .black, ctx: ctx)
        drawWrapped(brand.disclaimer.isEmpty ? ausrealtyNote : brand.disclaimer, in: CGRect(x: 110, y: size.height - 36, width: size.width - 160, height: 28), font: .systemFont(ofSize: 8), color: .gray, ctx: ctx)
    }

    private static func drawAusrealtySite(_ ctx: CGContext, rect: CGRect, rooms: [PlanRoom], address: String, photo: UIImage?) {
        _ = address
        if let photo {
            drawPhoto(photo, in: rect.insetBy(dx: 6, dy: 6))
            UIColor.black.setStroke()
            UIBezierPath(rect: rect).stroke()
            return
        }
        drawFootprintSite(ctx, rect: rect, rooms: rooms)
    }

    // MARK: Stone 3D

    private static func drawStone3D(_ ctx: CGContext, size: CGSize, rooms: [PlanRoom], address: String, brand: AgencyBrand) {
        let street = address.components(separatedBy: ",").first ?? address
        let suburb = address.components(separatedBy: ",").dropFirst().joined(separator: ",").trimmingCharacters(in: .whitespaces)
        drawText(street.isEmpty ? "Address" : street, at: CGPoint(x: 48, y: 40), font: .systemFont(ofSize: 26, weight: .semibold), color: ink, ctx: ctx)
        if !suburb.isEmpty {
            drawText(suburb, at: CGPoint(x: 48, y: 72), font: .systemFont(ofSize: 26, weight: .bold), color: teal, ctx: ctx)
        }
        stoneLogo(ctx, origin: CGPoint(x: size.width - 250, y: 32), word: brand.logoText.isEmpty ? "STONE" : brand.logoText)
        let plan = rooms.filter { $0.floor == "Ground floor" }
        let bounds = union(plan)
        let origin = CGPoint(x: size.width * 0.48, y: size.height * 0.58)
        let scale: CGFloat = 42
        for room in plan.sorted(by: { $0.y > $1.y }) {
            let fill = room.kind == "bathroom" || room.kind == "laundry" ? tile : (room.outdoor ? UIColor(white: 0.78, alpha: 1) : cream)
            isoRoom(ctx, room: room, bounds: bounds, origin: origin, scale: scale, fill: fill)
        }
        drawWrapped(brand.disclaimer.isEmpty ? stone3DNote : brand.disclaimer, in: CGRect(x: 80, y: size.height - 58, width: size.width - 160, height: 40), font: .systemFont(ofSize: 9), color: .darkGray, ctx: ctx)
        northArrow(ctx, center: CGPoint(x: size.width - 80, y: size.height - 110), teal: true)
    }

    private static func iso(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat, origin: CGPoint, scale: CGFloat) -> CGPoint {
        let sx = (x - y) * 0.86
        let sy = (x + y) * 0.5 - z
        return CGPoint(x: origin.x + sx * scale, y: origin.y + sy * scale)
    }

    private static func isoRoom(_ ctx: CGContext, room: PlanRoom, bounds: CGRect, origin: CGPoint, scale: CGFloat, fill: UIColor) {
        let x0 = CGFloat(room.x - bounds.minX)
        let y0 = CGFloat(room.y - bounds.minY)
        let x1 = x0 + CGFloat(room.width)
        let y1 = y0 + CGFloat(room.depth)
        let z: CGFloat = room.outdoor ? 0.05 : 0.15
        let wall: CGFloat = 0.9
        func corner(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CGPoint { iso(x, y, z, origin: origin, scale: scale) }
        let floor = UIBezierPath()
        floor.move(to: corner(x0, y0, z))
        floor.addLine(to: corner(x1, y0, z))
        floor.addLine(to: corner(x1, y1, z))
        floor.addLine(to: corner(x0, y1, z))
        floor.close()
        fill.setFill()
        floor.fill()
        UIColor.black.setStroke()
        floor.lineWidth = 3
        floor.stroke()
        if !room.outdoor {
            let faces = [
                (x0, y0, x1, y0),
                (x1, y0, x1, y1),
                (x1, y1, x0, y1),
                (x0, y1, x0, y0),
            ]
            for face in faces {
                let side = UIBezierPath()
                side.move(to: corner(face.0, face.1, z))
                side.addLine(to: corner(face.2, face.3, z))
                side.addLine(to: corner(face.2, face.3, z + wall))
                side.addLine(to: corner(face.0, face.1, z + wall))
                side.close()
                UIColor.white.setFill()
                side.fill()
                side.lineWidth = 2.5
                side.stroke()
            }
        }
        if room.kind == "bedroom" {
            let bed = CGRect(x: x0 + 0.4, y: y0 + 0.5, width: min(1.6, CGFloat(room.width) - 0.8), height: min(2.0, CGFloat(room.depth) - 0.8))
            let bedPath = UIBezierPath()
            bedPath.move(to: corner(bed.minX, bed.minY, z + 0.25))
            bedPath.addLine(to: corner(bed.maxX, bed.minY, z + 0.25))
            bedPath.addLine(to: corner(bed.maxX, bed.maxY, z + 0.25))
            bedPath.addLine(to: corner(bed.minX, bed.maxY, z + 0.25))
            bedPath.close()
            UIColor(white: 0.45, alpha: 1).setFill()
            bedPath.fill()
        }
        if room.garage {
            drawText("CAR", at: corner(x0 + 0.4, y0 + CGFloat(room.depth) / 2, z + 0.3), font: .systemFont(ofSize: 12, weight: .bold), color: .darkGray, ctx: ctx)
        }
    }

    // MARK: Shared drawing

    private static func drawSurvey(_ ctx: CGContext, rooms: [PlanRoom], bounds: CGRect, rect: CGRect, stone: Bool, uppercase: Bool) {
        let scale = min(rect.width / bounds.width, rect.height / bounds.height) * 0.92
        let usedW = bounds.width * scale
        let usedH = bounds.height * scale
        let ox = rect.minX + (rect.width - usedW) / 2
        let oy = rect.minY + (rect.height - usedH) / 2
        func map(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: ox + CGFloat(x - bounds.minX) * scale, y: oy + CGFloat(y - bounds.minY) * scale)
        }
        for room in rooms {
            let pts = room.polygon.count >= 3
                ? room.polygon.map { map($0.x, $0.y) }
                : [map(room.x, room.y), map(room.x + room.width, room.y), map(room.x + room.width, room.y + room.depth), map(room.x, room.y + room.depth)]
            guard pts.count >= 3 else { continue }
            let path = UIBezierPath()
            path.move(to: pts[0])
            for point in pts.dropFirst() { path.addLine(to: point) }
            path.close()
            fill(for: room, stone: stone).setFill()
            path.fill()
        }
        var counts: [String: Int] = [:]
        var edges: [String: (PlanPoint, PlanPoint)] = [:]
        func key(_ a: PlanPoint, _ b: PlanPoint) -> String {
            let left = String(format: "%.2f,%.2f", a.x, a.y)
            let right = String(format: "%.2f,%.2f", b.x, b.y)
            return left < right ? "\(left)|\(right)" : "\(right)|\(left)"
        }
        for room in rooms where room.polygon.count >= 3 {
            for index in room.polygon.indices {
                let a = room.polygon[index]
                let b = room.polygon[(index + 1) % room.polygon.count]
                let id = key(a, b)
                counts[id, default: 0] += 1
                edges[id] = (a, b)
            }
        }
        for (id, edge) in edges {
            let exterior = (counts[id] ?? 1) < 2
            let path = UIBezierPath()
            path.move(to: map(edge.0.x, edge.0.y))
            path.addLine(to: map(edge.1.x, edge.1.y))
            UIColor.black.setStroke()
            path.lineWidth = exterior ? 8 : 5
            path.lineCapStyle = .square
            path.stroke()
        }
        for room in rooms {
            let cx = room.polygon.map(\.x).reduce(0, +) / Double(max(room.polygon.count, 1))
            let cy = room.polygon.map(\.y).reduce(0, +) / Double(max(room.polygon.count, 1))
            for opening in room.openings {
                let path = UIBezierPath()
                path.move(to: map(opening.x1, opening.y1))
                path.addLine(to: map(opening.x2, opening.y2))
                UIColor.white.setStroke()
                path.lineWidth = 7
                path.stroke()
                if opening.kind == "door" {
                    let hinge = map(opening.x1, opening.y1)
                    let latch = map(opening.x2, opening.y2)
                    let dx = latch.x - hinge.x
                    let dy = latch.y - hinge.y
                    let length = max(8, hypot(dx, dy))
                    let nx = -dy / length
                    let ny = dx / length
                    let into = map(cx, cy)
                    let sign: CGFloat = (into.x - hinge.x) * nx + (into.y - hinge.y) * ny >= 0 ? 1 : -1
                    let leaf = CGPoint(x: hinge.x + nx * length * sign, y: hinge.y + ny * length * sign)
                    UIColor.black.setStroke()
                    let swing = UIBezierPath()
                    swing.move(to: hinge)
                    swing.addLine(to: leaf)
                    swing.addArc(withCenter: hinge, radius: length, startAngle: atan2(dy, dx), endAngle: atan2(leaf.y - hinge.y, leaf.x - hinge.x), clockwise: sign < 0)
                    swing.lineWidth = 1.1
                    swing.stroke()
                } else {
                    UIColor.black.setStroke()
                    let glass = UIBezierPath()
                    glass.move(to: map(opening.x1, opening.y1))
                    glass.addLine(to: map(opening.x2, opening.y2))
                    glass.lineWidth = 1.4
                    glass.stroke()
                }
            }
            let fixtures = room.fixtures
            for fixture in fixtures {
                let center = map(fixture.x, fixture.y)
                let w = max(10, CGFloat(fixture.w) * scale)
                let h = max(10, CGFloat(fixture.d) * scale)
                let box = CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
                drawFixtureSymbol(ctx, kind: fixture.kind, box: box)
            }
        }
        let font = surveyFont(rooms: rooms, scale: scale, uppercase: uppercase)
        let dimFont = UIFont.systemFont(ofSize: font, weight: .medium)
        let nameFont = UIFont.systemFont(ofSize: font, weight: .bold)
        for room in rooms {
            let ring = room.polygon
            let measured = ring.count >= 3 ? ScanLayout.orientedSize(ring) : (width: room.width, depth: room.depth, angle: CGFloat(0))
            let cx = ring.isEmpty ? room.x + room.width / 2 : ring.map(\.x).reduce(0, +) / Double(ring.count)
            let cy = ring.isEmpty ? room.y + room.depth / 2 : ring.map(\.y).reduce(0, +) / Double(ring.count)
            let title = uppercase ? room.name.uppercased() : room.name
            guard !title.isEmpty else { continue }
            let dim = String(format: "%.1f x %.1fm", measured.width, measured.depth)
            let titleWidth = (title as NSString).size(withAttributes: [.font: nameFont]).width
            let dimWidth = (dim as NSString).size(withAttributes: [.font: dimFont]).width
            let origin = map(cx, cy)
            var angle = measured.angle
            if angle > .pi / 2 { angle -= .pi }
            if angle < -.pi / 2 { angle += .pi }
            ctx.saveGState()
            ctx.translateBy(x: origin.x, y: origin.y)
            ctx.rotate(by: angle)
            drawText(title, at: CGPoint(x: -titleWidth / 2, y: -font - 2), font: nameFont, color: .black, ctx: ctx)
            drawText(dim, at: CGPoint(x: -dimWidth / 2, y: 2), font: dimFont, color: .darkGray, ctx: ctx)
            ctx.restoreGState()
        }
    }

    private static func surveyFont(rooms: [PlanRoom], scale: CGFloat, uppercase: Bool) -> CGFloat {
        var size: CGFloat = 18
        while size > 8 {
            let fits = rooms.allSatisfy { room -> Bool in
                let ring = room.polygon
                let measured = ring.count >= 3 ? ScanLayout.orientedSize(ring) : (width: room.width, depth: room.depth, angle: CGFloat(0))
                let title = uppercase ? room.name.uppercased() : room.name
                if title.isEmpty { return true }
                let dim = String(format: "%.1f x %.1fm", measured.width, measured.depth)
                let nameFont = UIFont.systemFont(ofSize: size, weight: .bold)
                let dimFont = UIFont.systemFont(ofSize: size, weight: .medium)
                let width = max(
                    (title as NSString).size(withAttributes: [.font: nameFont]).width,
                    (dim as NSString).size(withAttributes: [.font: dimFont]).width
                )
                let along = CGFloat(max(measured.width, measured.depth)) * scale - 12
                let across = CGFloat(min(measured.width, measured.depth)) * scale - 12
                return width <= along && size * 2.3 <= across
            }
            if fits { return size }
            size -= 0.5
        }
        return 8
    }

    private static func drawFixtureSymbol(_ ctx: CGContext, kind: String, box: CGRect) {
        UIColor.black.setStroke()
        let path = UIBezierPath(rect: box)
        path.lineWidth = 1.1
        switch kind {
        case "toilet":
            UIBezierPath(ovalIn: box.insetBy(dx: box.width * 0.2, dy: box.height * 0.15)).stroke()
        case "bed", "sofa", "table", "stove", "refrigerator", "sink":
            path.stroke()
        case "washer":
            UIBezierPath(ovalIn: box.insetBy(dx: box.width * 0.15, dy: box.height * 0.15)).stroke()
        case "car":
            UIBezierPath(roundedRect: box, cornerRadius: 4).stroke()
        case "bathtub":
            UIBezierPath(roundedRect: box, cornerRadius: min(box.width, box.height) * 0.4).stroke()
        default:
            path.stroke()
        }
        _ = ctx
    }

    private static func drawRooms(_ ctx: CGContext, rooms: [PlanRoom], bounds: CGRect, rect: CGRect, stone: Bool, uppercase: Bool) {
        guard bounds.width > 0.1, bounds.height > 0.1 else { return }
        if rooms.contains(where: { $0.polygon.count >= 3 }) {
            drawSurvey(ctx, rooms: rooms, bounds: bounds, rect: rect, stone: stone, uppercase: uppercase)
            return
        }
        let scale = min(rect.width / bounds.width, rect.height / bounds.height)
        func point(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(
                x: rect.minX + CGFloat(x - bounds.minX) * scale,
                y: rect.minY + CGFloat(y - bounds.minY) * scale
            )
        }
        for room in rooms {
            let box = CGRect(x: point(room.x, room.y).x, y: point(room.x, room.y).y, width: CGFloat(room.width) * scale, height: CGFloat(room.depth) * scale)
            fill(for: room, stone: stone).setFill()
            UIBezierPath(rect: box).fill()
            UIColor.black.setStroke()
            let wall = UIBezierPath(rect: box)
            wall.lineWidth = max(9, min(16, box.width * 0.035))
            wall.stroke()
            drawOpeningSymbols(ctx, room: room, box: box)
            let title = uppercase ? room.name.uppercased() : room.name
            let dim = stone
                ? String(format: "%.1f m x %.1f m", room.width, room.depth)
                : String(format: "%.1f x %.1fm", room.width, room.depth)
            let titleFont = UIFont.systemFont(ofSize: max(9, min(16, box.width / 8)), weight: stone ? .semibold : .regular)
            let dimFont = UIFont.systemFont(ofSize: max(8, titleFont.pointSize * 0.75))
            let titleWidth = (title as NSString).size(withAttributes: [.font: titleFont]).width
            drawText(title, at: CGPoint(x: box.midX - titleWidth / 2, y: box.midY - titleFont.pointSize), font: titleFont, color: .black, ctx: ctx)
            if room.area > 4 {
                let dimWidth = (dim as NSString).size(withAttributes: [.font: dimFont]).width
                drawText(dim, at: CGPoint(x: box.midX - dimWidth / 2, y: box.midY + 2), font: dimFont, color: .darkGray, ctx: ctx)
            }
            fixture(ctx, room: room, box: box)
        }
    }

    private static func fill(for room: PlanRoom, stone: Bool) -> UIColor {
        if room.outdoor { return outdoor }
        _ = stone
        return .white
    }

    private static func drawOpeningSymbols(_ ctx: CGContext, room: PlanRoom, box: CGRect) {
        _ = (ctx, room, box)
    }

    private static func fixture(_ ctx: CGContext, room: PlanRoom, box: CGRect) {
        UIColor.black.setStroke()
        let names = room.objects.map { $0.lowercased() }
        if names.contains(where: { $0.contains("toilet") }) {
            let oval = CGRect(x: box.midX - 8, y: box.maxY - 28, width: 16, height: 16)
            UIBezierPath(ovalIn: oval).stroke()
        }
        if names.contains(where: { $0.contains("stove") || $0.contains("oven") }) {
            let stove = CGRect(x: box.minX + 10, y: box.minY + 10, width: 22, height: 16)
            UIBezierPath(rect: stove).stroke()
        }
        if names.contains(where: { $0.contains("car") }) {
            let car = CGRect(x: box.midX - 28, y: box.midY - 16, width: 56, height: 28)
            UIBezierPath(roundedRect: car, cornerRadius: 8).stroke()
        }
    }

    private static func drawPhoto(_ image: UIImage, in rect: CGRect) {
        let aspect = image.size.width / max(image.size.height, 1)
        let box: CGRect
        if aspect > rect.width / max(rect.height, 1) {
            let height = rect.width / aspect
            box = CGRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height)
        } else {
            let width = rect.height * aspect
            box = CGRect(x: rect.midX - width / 2, y: rect.minY, width: width, height: rect.height)
        }
        image.draw(in: box)
    }

    private static func stoneLogo(_ ctx: CGContext, origin: CGPoint, word: String) {
        let box = CGRect(x: origin.x, y: origin.y, width: 168, height: 64)
        let path = UIBezierPath(roundedRect: box, cornerRadius: 6)
        path.move(to: CGPoint(x: box.minX + 28, y: box.maxY))
        path.addLine(to: CGPoint(x: box.minX + 18, y: box.maxY + 14))
        path.addLine(to: CGPoint(x: box.minX + 48, y: box.maxY))
        ink.setStroke()
        path.lineWidth = 3
        path.stroke()
        let font = UIFont.systemFont(ofSize: word.count > 8 ? 16 : 28, weight: .semibold)
        let width = (word as NSString).size(withAttributes: [.font: font]).width
        drawText(word, at: CGPoint(x: box.midX - width / 2, y: box.midY - font.pointSize / 2), font: font, color: ink, ctx: ctx)
    }

    private static func northArrow(_ ctx: CGContext, center: CGPoint, teal: Bool) {
        let color = teal ? self.teal : UIColor.black
        color.setFill()
        let path = UIBezierPath()
        path.move(to: CGPoint(x: center.x, y: center.y - 28))
        path.addLine(to: CGPoint(x: center.x + 12, y: center.y + 16))
        path.addLine(to: CGPoint(x: center.x, y: center.y + 6))
        path.addLine(to: CGPoint(x: center.x - 12, y: center.y + 16))
        path.close()
        path.fill()
        drawText("N", at: CGPoint(x: center.x - 7, y: center.y + 18), font: .systemFont(ofSize: 16, weight: .bold), color: color, ctx: ctx)
    }

    private static func zArrow(_ ctx: CGContext, origin: CGPoint) {
        UIColor.black.setStroke()
        let path = UIBezierPath()
        path.lineWidth = 4
        path.move(to: CGPoint(x: origin.x, y: origin.y + 18))
        path.addLine(to: CGPoint(x: origin.x + 22, y: origin.y + 18))
        path.addLine(to: CGPoint(x: origin.x, y: origin.y))
        path.addLine(to: CGPoint(x: origin.x + 26, y: origin.y))
        path.stroke()
        let head = UIBezierPath()
        head.move(to: CGPoint(x: origin.x + 26, y: origin.y))
        head.addLine(to: CGPoint(x: origin.x + 16, y: origin.y - 6))
        head.move(to: CGPoint(x: origin.x + 26, y: origin.y))
        head.addLine(to: CGPoint(x: origin.x + 16, y: origin.y + 6))
        head.lineWidth = 4
        head.stroke()
    }

    /// The outline of the scanned rooms. This is not a measured roof and not a lot.
    private static func drawFootprintSite(_ ctx: CGContext, rect: CGRect, rooms: [PlanRoom]) {
        UIColor(white: 0.96, alpha: 1).setFill()
        UIBezierPath(rect: rect).fill()
        UIColor(white: 0.75, alpha: 1).setStroke()
        let frame = UIBezierPath(rect: rect)
        frame.lineWidth = 1
        frame.stroke()
        let note = "Scan-derived building footprint. Roof and site boundary unknown."
        drawText(note, at: CGPoint(x: rect.minX + 8, y: rect.maxY - 18), font: .systemFont(ofSize: 11, weight: .medium), color: .darkGray, ctx: ctx)
        let inner = rect.insetBy(dx: 16, dy: 22)
        let indoors = rooms.filter { !$0.outdoor }
        let source = indoors.isEmpty ? rooms : indoors
        let bounds = union(source)
        guard bounds.width > 0.2, bounds.height > 0.2 else { return }
        let fit = min(inner.width / bounds.width, (inner.height - 8) / bounds.height)
        func map(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(
                x: inner.midX + CGFloat(x - bounds.midX) * fit,
                y: inner.midY + CGFloat(y - bounds.midY) * fit - 6
            )
        }
        let house = UIBezierPath()
        for room in source {
            let pts: [CGPoint]
            if room.polygon.count >= 3 {
                pts = room.polygon.map { map($0.x, $0.y) }
            } else {
                pts = [
                    map(room.x, room.y),
                    map(room.x + room.width, room.y),
                    map(room.x + room.width, room.y + room.depth),
                    map(room.x, room.y + room.depth),
                ]
            }
            guard let first = pts.first else { continue }
            house.move(to: first)
            for point in pts.dropFirst() { house.addLine(to: point) }
            house.close()
        }
        UIColor.white.setFill()
        house.fill()
        UIColor.black.setStroke()
        house.lineWidth = 1.6
        house.stroke()
        _ = ctx
    }

    private static func drawSyntheticBanner(_ address: String, at point: CGPoint, ctx: CGContext) {
        let folded = address.lowercased()
        guard folded.contains("synthetic") || folded.contains("sample") else { return }
        drawText(
            "SYNTHETIC TEST SAMPLE — not a real property. Not 166 Belmore Rd.",
            at: point,
            font: .systemFont(ofSize: 15, weight: .bold),
            color: UIColor(red: 0.54, green: 0.11, blue: 0.11, alpha: 1),
            ctx: ctx
        )
    }

    private static func union(_ rooms: [PlanRoom]) -> CGRect {
        var rect = CGRect.null
        for room in rooms {
            if room.polygon.count >= 3 {
                for point in room.polygon {
                    let dot = CGRect(x: point.x, y: point.y, width: 0, height: 0)
                    rect = rect.isNull ? dot : rect.union(dot)
                }
            } else {
                let box = CGRect(x: room.x, y: room.y, width: room.width, height: room.depth)
                rect = rect.isNull ? box : rect.union(box)
            }
        }
        return rect.isNull ? .zero : rect
    }

    private static func drawText(_ text: String, at point: CGPoint, font: UIFont, color: UIColor, ctx: CGContext) {
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        attributed.draw(at: point)
    }

    private static func drawWrapped(_ text: String, in rect: CGRect, font: UIFont, color: UIColor, ctx: CGContext) {
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        attributed.draw(in: rect)
    }
}
