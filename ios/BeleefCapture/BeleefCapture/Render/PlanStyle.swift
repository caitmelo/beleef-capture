import UIKit

/// Colours and type for one listing template.
struct PlanStyle {
    var paper: UIColor
    var wall: UIColor
    var thinLine: UIColor
    var fixture: UIColor
    var label: UIColor
    var sizeText: UIColor
    var accent: UIColor
    var uppercaseLabels: Bool
    /// Room names are this much bigger than the base size. 1 for both 2D templates, so they match.
    var labelScale: CGFloat = 1
    /// How room sizes are written, and how heavy walls are drawn against the standard.
    var sizeFormat: SizeFormat = .plain
    var wallScale: CGFloat = 1
    /// The fill of a hand-drawn section, set apart from the white rooms.
    var sectionFill: UIColor = UIColor(white: 0.32, alpha: 1)
    /// The brand's typeface, when it has one. Nil is the system font.
    var fontFamily: String?
    var labelFont: (CGFloat) -> UIFont
    var sizeFont: (CGFloat) -> UIFont
    var fill: (RoomKind) -> UIColor?

    /// The standard look for a style, with a brand's template laid over it when there is one.
    static func make(_ template: PlanTemplate, accent: UIColor, overrides: BrandTemplate?) -> PlanStyle {
        var style = make(template, accent: accent)
        guard let t = overrides else { return style }
        if let hex = t.paperHex, let c = UIColor(hex: hex) { style.paper = c }
        if let hex = t.wallHex, let c = UIColor(hex: hex) { style.wall = c }
        if let hex = t.lineHex, let c = UIColor(hex: hex) {
            style.thinLine = c
            style.fixture = c
        }
        if let hex = t.labelHex, let c = UIColor(hex: hex) {
            style.label = c
            style.sizeText = c
        }
        if let u = t.uppercase { style.uppercaseLabels = u }
        if let s = t.labelScale { style.labelScale = CGFloat(min(max(s, 0.6), 1.8)) }
        if let f = t.sizeFormat { style.sizeFormat = f }
        if let w = t.wallScale { style.wallScale = CGFloat(min(max(w, 0.5), 2)) }
        let weight = PlanStyle.weight(t.labelWeight)
        let family = t.fontFamily
        style.fontFamily = family
        if family != nil || t.labelWeight != nil {
            style.labelFont = { size in
                FontLibrary.font(family: family, weight: weight ?? .medium, size: size)
            }
            style.sizeFont = { size in
                FontLibrary.font(family: family, weight: .regular, size: size)
            }
        }
        if t.fillHex != nil || !(t.fills ?? [:]).isEmpty {
            let standard = style.fill
            style.fill = { kind in
                if let hex = t.fill(for: kind), let c = UIColor(hex: hex) { return c }
                return standard(kind)
            }
        }
        return style
    }

    static func weight(_ name: String?) -> UIFont.Weight? {
        switch name {
        case "regular": return .regular
        case "medium": return .medium
        case "semibold": return .semibold
        case "bold": return .bold
        default: return nil
        }
    }

    static func make(_ template: PlanTemplate, accent: UIColor) -> PlanStyle {
        switch template {
        case .mono:
            // Black and white. Lettering is exactly the 2D colour plan's; only the colours differ.
            var plain = PlanStyle(
                paper: .white,
                wall: .black,
                thinLine: UIColor(white: 0.12, alpha: 1),
                fixture: UIColor(white: 0.27, alpha: 1),
                label: .black,
                sizeText: .black,
                accent: accent,
                uppercaseLabels: true,
                labelFont: PlanStyle.roomNameFont,
                sizeFont: PlanStyle.roomSizeFont,
                fill: { kind in PlanStyle.referenceOutdoor(kind) }
            )
            // Mid grey in black and white, so lettering and outlines still read.
            plain.sectionFill = UIColor(white: 0.55, alpha: 1)
            return plain
        case .colour, .iso3D:
            // Soft colour by kind of room, small uppercase labels.
            return PlanStyle(
                paper: .white,
                wall: UIColor(white: 0.07, alpha: 1),
                thinLine: UIColor(white: 0.25, alpha: 1),
                fixture: UIColor(white: 0.35, alpha: 1),
                label: UIColor(white: 0.1, alpha: 1),
                sizeText: UIColor(white: 0.2, alpha: 1),
                accent: accent,
                uppercaseLabels: true,
                labelFont: PlanStyle.roomNameFont,
                sizeFont: PlanStyle.roomSizeFont,
                fill: { kind in template == .colour ? PlanStyle.softFill(kind) : PlanStyle.outdoorTint(kind) }
            )
        }
    }

    /// Room lettering shared by both 2D templates, so they match exactly.
    /// Helvetica Neue, regular weight, as listing plans are lettered. Falls back to the system font.
    static let roomNameFont: (CGFloat) -> UIFont = { PlanStyle.planFont($0) }
    static let roomSizeFont: (CGFloat) -> UIFont = { PlanStyle.planFont($0) }

    static func planFont(_ size: CGFloat, bold: Bool = false) -> UIFont {
        UIFont(name: bold ? "HelveticaNeue-Bold" : "HelveticaNeue", size: size)
            ?? UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
    }

    // The standard plan's fixed colours (see "Plan style spec" in the README).
    /// Direction arrows on stairs and sliding doors.
    static let arrowRed = UIColor(red: 0.84, green: 0.13, blue: 0.11, alpha: 1)      // #D6211C
    /// The tile grid under wet areas.
    static let tileLine = UIColor(white: 0.84, alpha: 1)                              // #D6D6D6
    static let deckBeige = UIColor(red: 0.914, green: 0.835, blue: 0.773, alpha: 1)   // #E9D5C5
    static let balconySage = UIColor(red: 0.902, green: 0.910, blue: 0.847, alpha: 1) // #E6E8D8
    static let patioGrey = UIColor(red: 0.937, green: 0.937, blue: 0.922, alpha: 1)   // #EFEFEB

    /// Outdoor areas are tinted on every 2D plan, black and white included, as on the reference plans.
    static func referenceOutdoor(_ kind: RoomKind) -> UIColor? {
        switch kind {
        case .deck, .alfresco: return deckBeige
        case .balcony: return balconySage
        case .patio: return patioGrey
        default: return nil
        }
    }

    /// The 2D colour plan: every kind of room has its own soft colour, pale enough for black
    /// lettering and fixtures to read on top.
    static func softFill(_ kind: RoomKind) -> UIColor? {
        switch kind {
        case .living, .family, .dining: return UIColor(red: 0.96, green: 0.92, blue: 0.84, alpha: 1)   // warm beige
        case .kitchen: return UIColor(red: 0.95, green: 0.90, blue: 0.78, alpha: 1)                    // light sand
        case .bedroom, .study, .wir: return UIColor(red: 0.88, green: 0.91, blue: 0.95, alpha: 1)      // pale blue-grey
        case .bathroom, .ensuite, .wc, .laundry: return UIColor(red: 0.82, green: 0.92, blue: 0.96, alpha: 1) // pale blue
        case .deck, .alfresco: return deckBeige
        case .balcony: return balconySage
        case .patio: return patioGrey
        case .garage, .storage: return UIColor(white: 0.90, alpha: 1)                                  // light grey
        case .hallway, .entry, .stairs: return UIColor(red: 0.98, green: 0.97, blue: 0.94, alpha: 1)   // off-white
        case .other: return UIColor(red: 0.97, green: 0.95, blue: 0.90, alpha: 1)
        }
    }

    /// The 3D sheet's flat drawing: interiors stay white, outdoor areas are tinted.
    static func outdoorTint(_ kind: RoomKind) -> UIColor? {
        referenceOutdoor(kind)
    }

    /// Floor colours for the 3D model in colour.
    static func colourFill(_ kind: RoomKind) -> UIColor? {
        switch kind {
        case .bedroom, .study, .wir: return UIColor(red: 0.96, green: 0.91, blue: 0.78, alpha: 1)    // warm sand
        case .living, .family, .dining, .hallway, .entry, .stairs:
            return UIColor(red: 0.97, green: 0.94, blue: 0.86, alpha: 1)                              // pale timber
        case .kitchen, .laundry, .storage: return UIColor(red: 0.90, green: 0.93, blue: 0.93, alpha: 1) // soft grey-blue
        case .bathroom, .ensuite, .wc: return UIColor(red: 0.80, green: 0.91, blue: 0.92, alpha: 1)   // tile blue
        case .garage: return UIColor(white: 0.86, alpha: 1)
        case .alfresco, .patio, .deck, .balcony: return UIColor(white: 0.84, alpha: 1)
        case .other: return UIColor(red: 0.97, green: 0.94, blue: 0.86, alpha: 1)
        }
    }
}

extension UIColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}
