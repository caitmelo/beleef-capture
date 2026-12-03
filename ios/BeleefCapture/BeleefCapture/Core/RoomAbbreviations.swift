import Foundation

/// The short names plans use when a room is too small for its full name: WC, LIN, ROBE, PTY…
public enum RoomAbbreviations {
    /// Longest phrases first, so "butler's pantry" is not read as "pantry".
    static let table: [(phrase: String, short: String)] = [
        ("walk in robe", "WIR"), ("walk-in robe", "WIR"), ("walk in wardrobe", "WIR"), ("walk-in wardrobe", "WIR"),
        ("butler's pantry", "BP"), ("butlers pantry", "BP"),
        ("powder room", "PDR"), ("water closet", "WC"), ("toilet", "WC"),
        ("linen", "LIN"), ("wardrobe", "ROBE"), ("robe", "ROBE"), ("pantry", "PTY"),
        ("ensuite", "ENS"), ("en suite", "ENS"), ("laundry", "L'DRY"), ("bathroom", "BATH"),
        ("cupboards", "CPD"), ("cupboard", "CPD"), ("storage", "STORE"), ("store room", "STORE"),
        ("hallway", "HALL"), ("corridor", "CORR"), ("entry", "ENTRY"), ("study", "STUDY"),
        ("bedroom", "BED"), ("kitchenette", "KIT"), ("kitchen", "KIT"), ("dining", "DIN"), ("living", "LIV"),
        ("garage", "GAR"), ("balcony", "BALC"), ("mud room", "MUD"), ("comms room", "COMMS"),
        ("meeting room", "MTG"), ("accessible wc", "ACC WC"), ("plant", "PLANT"), ("lift", "LIFT"),
    ]

    /// The short form of a room name, keeping its number: "Bedroom 2" is "BED 2". Nil when the name
    /// is not one plans abbreviate, or is already as short as its abbreviation.
    public static func short(for name: String) -> String? {
        let clean = name.trimmingCharacters(in: .whitespaces)
        let lower = clean.lowercased()
        guard !lower.isEmpty else { return nil }
        if lower == "wc" { return nil }
        let digits = clean.filter(\.isNumber)
        for entry in table where lower.contains(entry.phrase) {
            let out = digits.isEmpty ? entry.short : "\(entry.short) \(digits)"
            return out.count < clean.count ? out : nil
        }
        return nil
    }
}
