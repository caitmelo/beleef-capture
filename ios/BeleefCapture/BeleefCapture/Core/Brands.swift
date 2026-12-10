import Foundation

/// One saved brand: what goes on a sheet for an agency. The logo image itself is a file kept beside the list.
public struct Brand: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// The name in the list, e.g. "Sales" or "Property management".
    public var name: String
    public var agencyName: String
    public var disclaimer: String
    public var accentHex: String
    public var logoPlacement: LogoPlacement
    public var hasLogo: Bool
    /// The brand's look for each plan style, keyed by the style's raw value ("colour", "mono", "iso3D").
    /// Optional so brands saved before templates still load.
    public var templates: [String: BrandTemplate]?
    /// The office's address and phone number, printed at the top of every inspection report page.
    /// Optional so brands saved before reports carried them still load.
    public var officeAddress: String?
    public var phone: String?

    public init(id: UUID = UUID(), name: String, agencyName: String = "", disclaimer: String = Project.defaultDisclaimer,
                accentHex: String = "#14B3B8", logoPlacement: LogoPlacement = .corner(.topRight), hasLogo: Bool = false) {
        self.id = id
        self.name = name
        self.agencyName = agencyName
        self.disclaimer = disclaimer
        self.accentHex = accentHex
        self.logoPlacement = logoPlacement
        self.hasLogo = hasLogo
    }

    public func template(for style: PlanTemplate) -> BrandTemplate? { templates?[style.rawValue] }

    public mutating func setTemplate(_ t: BrandTemplate?, for style: PlanTemplate) {
        var all = templates ?? [:]
        if let t, !t.isEmpty { all[style.rawValue] = t } else { all[style.rawValue] = nil }
        templates = all.isEmpty ? nil : all
    }

    public var hasTemplate: Bool { !(templates ?? [:]).isEmpty }

    /// Never blank in a list.
    public var title: String {
        let n = name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { return n }
        let a = agencyName.trimmingCharacters(in: .whitespaces)
        return a.isEmpty ? "My brand" : a
    }
}

public enum BrandBook {
    /// The first brand, made from the single logo, agency name and disclaimer the app kept before brands.
    public static func migrated(agencyName: String, disclaimer: String, accentHex: String,
                                logoPlacement: LogoPlacement, hasLogo: Bool) -> Brand {
        let agency = agencyName.trimmingCharacters(in: .whitespaces)
        let text = disclaimer.trimmingCharacters(in: .whitespacesAndNewlines)
        return Brand(name: agency.isEmpty ? "My brand" : agency, agencyName: agency,
                     disclaimer: text.isEmpty ? Project.defaultDisclaimer : disclaimer,
                     accentHex: accentHex, logoPlacement: logoPlacement, hasLogo: hasLogo)
    }

    /// Removes a brand. The last one can't be removed, and a new default is picked if the default went.
    public static func removing(_ id: UUID, from brands: [Brand], defaultID: UUID?) -> (brands: [Brand], defaultID: UUID?) {
        guard brands.count > 1, brands.contains(where: { $0.id == id }) else { return (brands, defaultID) }
        let left = brands.filter { $0.id != id }
        let stillThere = defaultID.map { d in left.contains { $0.id == d } } ?? false
        return (left, stillThere ? defaultID : left.first?.id)
    }
}
