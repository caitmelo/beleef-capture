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
    var labelFont: (CGFloat) -> UIFont
    var sizeFont: (CGFloat) -> UIFont
    var fill: (RoomKind) -> UIColor?

    static func make(_ template: PlanTemplate, accent: UIColor) -> PlanStyle {
        switch template {
        case .mono:
            // Black and white, mixed-case labels. Outdoor areas in light grey.
            return PlanStyle(
                paper: .white,
                wall: .black,
                thinLine: UIColor(white: 0.15, alpha: 1),
                fixture: UIColor(white: 0.2, alpha: 1),
                label: .black,
                sizeText: .black,
                accent: accent,
                uppercaseLabels: false,
                labelFont: { UIFont.systemFont(ofSize: $0, weight: .regular) },
                sizeFont: { UIFont.systemFont(ofSize: $0, weight: .regular) },
                fill: { kind in kind.isExternal ? UIColor(white: 0.88, alpha: 1) : nil }
            )
        case .colour, .iso3D:
            // Warm fills by room type, small uppercase labels.
            return PlanStyle(
                paper: .white,
                wall: UIColor(white: 0.07, alpha: 1),
                thinLine: UIColor(white: 0.25, alpha: 1),
                fixture: UIColor(white: 0.35, alpha: 1),
                label: UIColor(white: 0.1, alpha: 1),
                sizeText: UIColor(white: 0.2, alpha: 1),
                accent: accent,
                uppercaseLabels: true,
                labelFont: { UIFont.systemFont(ofSize: $0, weight: .medium) },
                sizeFont: { UIFont.systemFont(ofSize: $0, weight: .regular) },
                fill: { kind in PlanStyle.colourFill(kind) }
            )
        }
    }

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
