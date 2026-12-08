import Foundation

/// How a room's size is written under its name.
public enum SizeFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 4.4 x 3.5m
    case plain
    /// 4.4m x 3.5m
    case eachUnit
    /// 4.4 x 3.5
    case noUnit
    public var id: String { rawValue }
    public var example: String { TemplateText.size(4.4, 3.5, format: self) }
}

public enum TemplateText {
    public static func trim(_ v: Double) -> String { PlanNumbers.metres(v) }

    public static func size(_ a: Double, _ b: Double, format: SizeFormat) -> String {
        if PlanNumbers.units == .imperial { return PlanNumbers.imperialSize(a, b) }
        switch format {
        case .plain: return "\(trim(a)) x \(trim(b))m"
        case .eachUnit: return "\(trim(a))m x \(trim(b))m"
        case .noUnit: return "\(trim(a)) x \(trim(b))"
        }
    }
}

/// The look of one plan style for a brand, usually matched from a reference plan. Every value is
/// optional: anything left out is drawn the standard way.
public struct BrandTemplate: Codable, Hashable, Sendable {
    // Drawing.
    public var wallHex: String?
    /// Wall thickness against the standard, 0.5 to 2.
    public var wallScale: Double?
    public var paperHex: String?
    /// One fill for every indoor room.
    public var fillHex: String?
    /// Fills by kind of room: "living", "bedroom", "wet", "garage", "outdoor".
    public var fills: [String: String]?
    /// Doors, windows and fixtures.
    public var lineHex: String?
    public var labelHex: String?
    public var uppercase: Bool?
    /// "regular", "medium", "semibold" or "bold".
    public var labelWeight: String?
    /// Room name size against the standard, 0.6 to 1.8.
    public var labelScale: Double?
    public var sizeFormat: SizeFormat?
    public var fontFamily: String?
    /// Free fonts that look like `fontFamily`, best first.
    public var similarFonts: [String]?

    // Sheet.
    public var orientation: SheetOrientation?
    public var northStyle: NorthStyle?
    public var northSide: NorthSide?
    public var logoCorner: LogoPlacement.Corner?
    /// Logo width as a fraction of the page, 0.06 to 0.3.
    public var logoWidth: Double?
    /// Logo centre as fractions of the page, when the reference shows where it sits.
    public var logoX: Double?
    public var logoY: Double?
    /// "top" or "bottom".
    public var addressPlacement: String?
    /// "left", "center" or "right".
    public var addressAlign: String?
    public var addressUppercase: Bool?
    public var addressHex: String?
    /// Address size against the standard, 0.6 to 1.6.
    public var addressScale: Double?
    public var showInternalSize: Bool?
    public var disclaimer: String?
    /// Where things sat on the reference, as [x, y, width, height] fractions of the page, by name:
    /// "plan", "address", "logo", "north", "size", "disclaimer", "site". Kept for reference.
    public var layout: [String: [Double]]?

    // 3D.
    public var wallHeight: Double?
    public var wall3DHex: String?
    public var floor3DHex: String?
    /// Degrees down from level, 25 to 85.
    public var cameraPitch: Double?

    public init() {}

    public var isEmpty: Bool { self == BrandTemplate() }

    /// The group a room's fill is looked up by.
    public static func fillGroup(_ kind: RoomKind) -> String {
        switch kind {
        case .bedroom, .study, .wir: return "bedroom"
        case .bathroom, .ensuite, .wc, .laundry: return "wet"
        case .garage: return "garage"
        case .alfresco, .patio, .deck, .balcony: return "outdoor"
        default: return "living"
        }
    }

    /// The fill for a kind of room, or nil to draw it the standard way.
    public func fill(for kind: RoomKind) -> String? {
        let group = BrandTemplate.fillGroup(kind)
        if let hex = fills?[group] { return hex }
        if group != "outdoor", group != "garage" { return fillHex }
        return nil
    }
}

/// Reads the answer to "what does this reference plan look like". Anything odd is dropped, never trusted.
public enum TemplateParser {
    /// The first JSON object in a reply, which may have words or code fences around it.
    public static func jsonObject(in text: String) -> [String: Any]? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let data = String(text[start...end]).data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object
    }

    public static func hex(_ raw: Any?) -> String? {
        guard var s = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, UInt32(s, radix: 16) != nil else { return nil }
        return "#" + s.uppercased()
    }

    public static func number(_ raw: Any?, _ range: ClosedRange<Double>) -> Double? {
        var found: Double?
        if let n = raw as? NSNumber {
            // true and false arrive as numbers too; they are not measurements.
            found = CFGetTypeID(n) == CFBooleanGetTypeID() ? nil : n.doubleValue
        } else if let s = raw as? String {
            found = Double(s)
        }
        guard let v = found, v.isFinite else { return nil }
        return min(max(v, range.lowerBound), range.upperBound)
    }

    public static func bool(_ raw: Any?) -> Bool? {
        if let b = raw as? Bool { return b }
        if let s = (raw as? String)?.lowercased() {
            if ["true", "yes"].contains(s) { return true }
            if ["false", "no"].contains(s) { return false }
        }
        return nil
    }

    public static func word(_ raw: Any?, in allowed: [String]) -> String? {
        guard let s = (raw as? String)?.trimmingCharacters(in: .whitespaces).lowercased() else { return nil }
        return allowed.first { $0.lowercased() == s }
    }

    public static func name(_ raw: Any?) -> String? {
        guard let s = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, s.count <= 60 else { return nil }
        let lowered = s.lowercased()
        if ["unknown", "none", "null", "n/a"].contains(lowered) { return nil }
        return s
    }

    public static func parse(_ text: String) -> BrandTemplate? {
        guard let o = jsonObject(in: text) else { return nil }
        var t = BrandTemplate()
        t.wallHex = hex(o["wall"])
        t.wallScale = number(o["wallThickness"], 0.5...2)
        t.paperHex = hex(o["background"])
        t.fillHex = hex(o["roomFill"])
        if let fills = o["fills"] as? [String: Any] {
            var out: [String: String] = [:]
            for group in ["living", "bedroom", "wet", "garage", "outdoor"] {
                if let h = hex(fills[group]) { out[group] = h }
            }
            if !out.isEmpty { t.fills = out }
        }
        t.lineHex = hex(o["lines"])
        t.labelHex = hex(o["labelColour"])
        t.uppercase = bool(o["uppercase"])
        t.labelWeight = word(o["labelWeight"], in: ["regular", "medium", "semibold", "bold"])
        t.labelScale = number(o["labelSize"], 0.6...1.8)
        if let f = word(o["sizeFormat"], in: SizeFormat.allCases.map(\.rawValue)) { t.sizeFormat = SizeFormat(rawValue: f) }
        t.fontFamily = name(o["font"])
        if let similar = o["similarFonts"] as? [Any] {
            let names = similar.compactMap { name($0) }.prefix(3)
            if !names.isEmpty { t.similarFonts = Array(names) }
        }
        if let w = word(o["orientation"], in: ["landscape", "portrait"]) { t.orientation = SheetOrientation(rawValue: w) }
        if let w = word(o["northStyle"], in: ["arrow", "circle", "line", "none"]) { t.northStyle = NorthStyle(rawValue: w) }
        if let w = word(o["northSide"], in: ["left", "right"]) { t.northSide = NorthSide(rawValue: w) }
        if let w = word(o["logoCorner"], in: ["topLeft", "topRight", "bottomLeft", "bottomRight"]) {
            t.logoCorner = LogoPlacement.Corner(rawValue: w)
        }
        t.logoWidth = number(o["logoWidth"], 0.06...0.3)
        t.addressPlacement = word(o["addressPlacement"], in: ["top", "bottom"])
        t.addressAlign = word(o["addressAlign"], in: ["left", "center", "right"])
        t.addressUppercase = bool(o["addressUppercase"])
        t.addressHex = hex(o["addressColour"])
        t.addressScale = number(o["addressSize"], 0.6...1.6)
        t.showInternalSize = bool(o["internalSize"])
        if let d = (o["disclaimer"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), d.count >= 20, d.count <= 1500 {
            t.disclaimer = d
        }
        if let layout = o["layout"] as? [String: Any] {
            var out: [String: [Double]] = [:]
            for key in ["plan", "address", "logo", "north", "size", "disclaimer", "site"] {
                guard let raw = layout[key] as? [Any], raw.count == 4 else { continue }
                let box = raw.compactMap { number($0, 0...1) }
                guard box.count == 4, box[2] > 0.005, box[3] > 0.005, box[0] + box[2] <= 1.02, box[1] + box[3] <= 1.02 else { continue }
                out[key] = box
            }
            if !out.isEmpty { t.layout = out }
            // The logo's own box gives its centre and width.
            if let logo = out["logo"] {
                t.logoX = min(max(logo[0] + logo[2] / 2, 0.05), 0.95)
                t.logoY = min(max(logo[1] + logo[3] / 2, 0.05), 0.95)
                if t.logoWidth == nil { t.logoWidth = min(max(logo[2], 0.06), 0.3) }
            }
        }
        t.wallHeight = number(o["wallHeight"], 0.3...3)
        t.wall3DHex = hex(o["wall3D"])
        t.floor3DHex = hex(o["floor3D"])
        t.cameraPitch = number(o["cameraPitch"], 25...85)
        return t.isEmpty ? nil : t
    }

    /// What Claude is asked. `style` is "2D colour", "2D black & white" or "3D".
    public static func prompt(style: String) -> String {
        """
        This image is a real-estate floor plan sheet in the "\(style)" style. Describe how it is drawn so another plan can be drawn the same way. \
        Reply with one JSON object and nothing else. Leave out any key you cannot judge from the image. Colours are "#RRGGBB".

        {
          "wall": colour of the walls,
          "wallThickness": wall thickness against a typical plan, 0.5 (hairline) to 2 (very heavy), 1 is typical,
          "background": page colour,
          "roomFill": fill of ordinary indoor rooms if they are all one colour,
          "fills": {"living": ..., "bedroom": ..., "wet": ..., "garage": ..., "outdoor": ...} only for groups that are clearly tinted,
          "lines": colour of doors, windows and fixtures,
          "labelColour": colour of room names,
          "uppercase": true if room names are in capitals,
          "labelWeight": "regular" | "medium" | "semibold" | "bold",
          "labelSize": room name size against a typical plan, 0.6 to 1.8, 1 is typical,
          "sizeFormat": "plain" for "4.4 x 3.5m", "eachUnit" for "4.4m x 3.5m", "noUnit" for "4.4 x 3.5",
          "font": your best guess at the typeface family of the room names,
          "similarFonts": up to three Google Fonts families that look most like it, best first,
          "orientation": "landscape" | "portrait",
          "northStyle": "arrow" | "circle" | "line" | "none",
          "northSide": "left" | "right" (which side of the page the north symbol is nearer),
          "logoCorner": "topLeft" | "topRight" | "bottomLeft" | "bottomRight",
          "logoWidth": logo width as a fraction of the page width,
          "addressPlacement": "top" | "bottom",
          "addressAlign": "left" | "center" | "right",
          "addressUppercase": true if the address is in capitals,
          "addressColour": colour of the address,
          "addressSize": address size against a typical plan, 0.6 to 1.6, 1 is typical,
          "internalSize": true if a total internal area is printed,
          "disclaimer": the disclaimer text copied exactly, if there is one and it is readable,
          "layout": {"plan": [x, y, w, h], "address": [...], "logo": [...], "north": [...], "size": [...], "disclaimer": [...], "site": [...]} \
        where each box is fractions of the page from the top left, only for things that are on the sheet. Draw each box tight \
        around that item's own ink with no margin ("plan" is the floor plan drawing only, without the logo, address, north \
        symbol or size text; "logo" is the agency logo only; "size" is the internal or total area text). Boxes of different \
        items must not overlap. Give at least 3 decimal places,
          "wallHeight": for a 3D plan, wall height in metres as drawn (0.3 to 3),
          "wall3D": for a 3D plan, colour of the wall tops and faces,
          "floor3D": for a 3D plan, the floor colour if floors are one flat colour,
          "cameraPitch": for a 3D plan, degrees the view looks down from level (90 is straight down)
        }
        """
    }
}

/// Google Fonts, reached without a key: the stylesheet lists the font files for a family.
public enum GoogleFonts {
    /// A plain agent, so the stylesheet lists TrueType files instead of the web-only formats browsers get.
    public static let userAgent = "BeleefCapture/1.0"

    public static func cssURL(family: String) -> URL? {
        let cleaned = family.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: "+")
        guard !cleaned.isEmpty,
              cleaned.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "+" || $0 == "-" }) else { return nil }
        return URL(string: "https://fonts.googleapis.com/css2?family=\(cleaned):wght@400;600;700&display=swap")
    }

    /// A second try for families that have no 600 weight: whatever the regular weight is.
    public static func plainCSSURL(family: String) -> URL? {
        guard let url = cssURL(family: family) else { return nil }
        return URL(string: url.absoluteString.replacingOccurrences(of: ":wght@400;600;700", with: ""))
    }

    /// The font files a stylesheet lists, with the weight each is for. Only https files from Google's font host.
    public static func fontFiles(inCSS css: String) -> [(weight: Int, url: URL)] {
        var out: [(weight: Int, url: URL)] = []
        for block in css.components(separatedBy: "@font-face").dropFirst() {
            var weight = 400
            if let r = block.range(of: "font-weight:") {
                let digits = block[r.upperBound...].drop { $0 == " " }.prefix { $0.isNumber }
                weight = Int(digits) ?? 400
            }
            guard let open = block.range(of: "url(") else { continue }
            let rest = block[open.upperBound...]
            guard let close = rest.firstIndex(of: ")") else { continue }
            let raw = rest[..<close].trimmingCharacters(in: CharacterSet(charactersIn: "'\" "))
            guard let url = URL(string: raw), url.scheme == "https", url.host == "fonts.gstatic.com" else { continue }
            let ext = url.pathExtension.lowercased()
            guard ext == "ttf" || ext == "otf" else { continue }
            if !out.contains(where: { $0.url == url }) { out.append((weight, url)) }
        }
        return out
    }

    /// A folder name for a family: letters, digits and dashes only.
    public static func folderName(_ family: String) -> String {
        let s = family.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let joined = String(s).split(separator: "-").joined(separator: "-")
        return joined.isEmpty ? "font" : joined
    }
}

extension Project {
    /// The brand's look for a plan style, or nil when there is none or it is switched off for this home.
    public func brandTemplate(for style: PlanTemplate) -> BrandTemplate? {
        if templateOff == true { return nil }
        return styleOverrides?[style.rawValue]
    }

    /// Lays the sheet out the way the current style's template says: orientation, north symbol, logo,
    /// internal size and disclaimer. Colours and lettering are read when the plan is drawn.
    public mutating func applyTemplateLayout(currentLogo: LogoPlacement) {
        guard let t = brandTemplate(for: template) else { return }
        if let o = t.orientation { orientation = o; orientationFixed = true }
        if let s = t.northStyle { northStyle = s }
        if let s = t.northSide { northSide = s }
        if let show = t.showInternalSize { showInternalSize = show }
        if let d = t.disclaimer, !d.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            disclaimer = d
            showDisclaimer = true
        }
        var placement = logo ?? currentLogo
        let width = t.logoWidth ?? placement.width
        if let x = t.logoX, let y = t.logoY {
            placement = LogoPlacement(x: x, y: y, width: width)
            logo = placement
        } else if let corner = t.logoCorner {
            logo = .corner(corner, width: width)
        } else if t.logoWidth != nil {
            placement.width = width
            logo = placement
        }
    }

    /// Takes on a brand's templates. Returns true if the look changed. Nothing happens while the
    /// template is switched off for this home.
    @discardableResult
    public mutating func adopt(templates: [String: BrandTemplate]?, currentLogo: LogoPlacement) -> Bool {
        if templateOff == true { return false }
        let wanted = (templates ?? [:]).isEmpty ? nil : templates
        if styleOverrides == wanted { return false }
        styleOverrides = wanted
        applyTemplateLayout(currentLogo: currentLogo)
        return true
    }
}

/// Cutting the agency logo out of a reference sheet: which pixels to take, the near-white margin
/// trimmed off, and the white background made see-through.
public enum LogoCut {
    /// A pixel rectangle, from the top left.
    public struct Pixels: Equatable, Sendable {
        public var x: Int, y: Int, w: Int, h: Int
        public init(x: Int, y: Int, w: Int, h: Int) {
            self.x = x
            self.y = y
            self.w = w
            self.h = h
        }
    }

    /// The pixels for a layout box ([x, y, w, h] fractions of the page), grown by `pad` of its size on
    /// each side (the reader's boxes can be a little tight) and kept on the image. Nil when the box is
    /// too small to hold a logo or isn't a box.
    public static func pixelRect(box: [Double], width: Int, height: Int, pad: Double = 0.06) -> Pixels? {
        guard box.count == 4, width > 0, height > 0, box.allSatisfy({ $0.isFinite }) else { return nil }
        let W = Double(width), H = Double(height)
        let bw = box[2] * W, bh = box[3] * H
        let x0 = max(0, (box[0] * W - bw * pad).rounded(.down))
        let y0 = max(0, (box[1] * H - bh * pad).rounded(.down))
        let x1 = min(W, (box[0] * W + bw * (1 + pad)).rounded(.up))
        let y1 = min(H, (box[1] * H + bh * (1 + pad)).rounded(.up))
        guard x1 - x0 >= 8, y1 - y0 >= 8 else { return nil }
        return Pixels(x: Int(x0), y: Int(y0), w: Int(x1 - x0), h: Int(y1 - y0))
    }

    /// True for a pixel that is paper rather than logo: every channel at `threshold` or over.
    public static func isNearWhite(_ r: UInt8, _ g: UInt8, _ b: UInt8, threshold: UInt8 = 235) -> Bool {
        r >= threshold && g >= threshold && b >= threshold
    }

    /// The box around everything that isn't near white (or see-through) in an RGBA buffer, four bytes a
    /// pixel, rows from the top. Nil when there is nothing but paper.
    public static func trimmed(rgba: [UInt8], width: Int, height: Int, threshold: UInt8 = 235) -> Pixels? {
        guard width > 0, height > 0, rgba.count >= width * height * 4 else { return nil }
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                if rgba[i + 3] < 16 { continue }
                if isNearWhite(rgba[i], rgba[i + 1], rgba[i + 2], threshold: threshold) { continue }
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return Pixels(x: minX, y: minY, w: maxX - minX + 1, h: maxY - minY + 1)
    }

    /// Makes near-white pixels fully see-through (all four bytes zero, as premultiplied images want).
    /// Returns how many pixels were cleared.
    @discardableResult
    public static func clearWhite(_ rgba: inout [UInt8], threshold: UInt8 = 235) -> Int {
        var cleared = 0
        var i = 0
        while i + 3 < rgba.count {
            if isNearWhite(rgba[i], rgba[i + 1], rgba[i + 2], threshold: threshold) {
                rgba[i] = 0
                rgba[i + 1] = 0
                rgba[i + 2] = 0
                rgba[i + 3] = 0
                cleared += 1
            }
            i += 4
        }
        return cleared
    }
}

/// Where the things on a sheet go when the reference showed them: each box read from the reference,
/// scaled to this page. A box is left out (and that item placed by the standard rules) when it is
/// missing, too small, off the page, or lies over one that matters more.
public enum TemplateLayout {
    /// Most important first: a box lying over an earlier one is not believed.
    public static let order = ["plan", "address", "logo", "size", "north", "disclaimer", "site"]

    public struct Rect: Equatable, Sendable {
        public var x: Double, y: Double, w: Double, h: Double
        public init(x: Double, y: Double, w: Double, h: Double) {
            self.x = x
            self.y = y
            self.w = w
            self.h = h
        }
        public var maxX: Double { x + w }
        public var maxY: Double { y + h }
        public var midX: Double { x + w / 2 }
        public var midY: Double { y + h / 2 }

        /// How much of the smaller of the two lies inside the other, 0 to 1.
        public func overlapShare(_ o: Rect) -> Double {
            let iw = min(maxX, o.maxX) - max(x, o.x), ih = min(maxY, o.maxY) - max(y, o.y)
            guard iw > 0, ih > 0 else { return 0 }
            let smaller = min(w * h, o.w * o.h)
            return smaller > 0 ? iw * ih / smaller : 0
        }
    }

    /// The boxes to use, in page points, by name.
    public static func boxes(_ layout: [String: [Double]]?, pageWidth W: Double, pageHeight H: Double,
                             minSide: Double = 8, maxOverlap: Double = 0.15) -> [String: Rect] {
        guard let layout, W > 0, H > 0 else { return [:] }
        var kept: [(key: String, rect: Rect)] = []
        for key in order {
            guard let b = layout[key], b.count == 4, b.allSatisfy({ $0.isFinite }) else { continue }
            let r = Rect(x: b[0] * W, y: b[1] * H, w: b[2] * W, h: b[3] * H)
            guard r.w >= minSide, r.h >= minSide, r.x >= -1, r.y >= -1, r.maxX <= W + 1, r.maxY <= H + 1 else { continue }
            if kept.contains(where: { $0.rect.overlapShare(r) > maxOverlap }) { continue }
            kept.append((key, r))
        }
        var out: [String: Rect] = [:]
        for k in kept { out[k.key] = k.rect }
        return out
    }

    /// A logo of `aspect` (width over height) fitted inside a box, centred.
    public static func fit(aspect: Double, in box: Rect) -> Rect {
        guard aspect > 0, box.w > 0, box.h > 0 else { return box }
        var w = box.w, h = box.w / aspect
        if h > box.h {
            h = box.h
            w = h * aspect
        }
        return Rect(x: box.midX - w / 2, y: box.midY - h / 2, w: w, h: h)
    }
}
