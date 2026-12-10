import Foundation

// The appliance register: every appliance supplied with the property, with what its data plate and
// any service tag or safety check sticker said, a photo of it and a close-up of the plate, and when in
// the video it was seen. It is evidence: when a landlord says "that oven is brand new", the ingoing
// register shows the plate that said it was made in 2005. Outgoing and periodic reports compare their
// register with the ingoing one (same unit, replaced, missing, new).
//
// Nothing here guesses: a serial or model that couldn't be read is left blank and marked "Not
// readable". Pure Foundation, tested with `swift test`.

// MARK: - What an appliance is

public enum ApplianceKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case oven, cooktop, rangehood, dishwasher, microwave, hotWater, splitAirCon, ductedAirCon, heater
    case washingMachine, dryer, garbageDisposal, poolPump, fridge, other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .oven: return "Oven"
        case .cooktop: return "Cooktop"
        case .rangehood: return "Rangehood"
        case .dishwasher: return "Dishwasher"
        case .microwave: return "Microwave"
        case .hotWater: return "Hot water system"
        case .splitAirCon: return "Air conditioner (split)"
        case .ductedAirCon: return "Air conditioning (ducted)"
        case .heater: return "Heater"
        case .washingMachine: return "Washing machine"
        case .dryer: return "Dryer"
        case .garbageDisposal: return "Garbage disposal"
        case .poolPump: return "Pool pump"
        case .fridge: return "Fridge"
        case .other: return "Appliance"
        }
    }

    /// How the coach says it: "the oven", "the hot water system".
    public var spokenName: String {
        switch self {
        case .splitAirCon: return "air conditioner"
        case .ductedAirCon: return "air conditioning unit"
        case .other: return "appliance"
        default: return title.lowercased()
        }
    }

    /// Kinds that can be the same unit recorded two ways (a split system and "air conditioning").
    public var family: String {
        switch self {
        case .splitAirCon, .ductedAirCon: return "aircon"
        case .washingMachine, .dryer: return rawValue
        default: return rawValue
        }
    }

    /// From a model's or a detector's word: "oven", "Hot water system", "washerDryer", "range_hood".
    public init?(word: String) {
        var t = ""
        for ch in word {
            if ch.isUppercase, let last = t.last, last.isLowercase { t.append(" ") }
            t.append(ch)
        }
        t = " " + t.lowercased().replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ") + " "
        func has(_ words: [String]) -> Bool { words.contains { t.contains($0) } }
        if has(["hot water", "water heater", " hws ", "boiler"]) { self = .hotWater; return }
        if has(["range hood", "rangehood", "exhaust hood", "canopy"]) { self = .rangehood; return }
        if has(["dish washer", "dishwasher"]) { self = .dishwasher; return }
        if has(["cooktop", "cook top", "hotplate", "hot plate", "stove top", "stovetop", " hob "]) { self = .cooktop; return }
        if has(["microwave"]) { self = .microwave; return }
        if has(["oven", "griller", "grill", "stove", "range "]) { self = .oven; return }
        if has(["ducted"]) { self = .ductedAirCon; return }
        if has(["air con", "aircon", "air conditioner", "air conditioning", "split system", " split ", "heat pump", "reverse cycle"]) { self = .splitAirCon; return }
        if has(["heater", "heating", "gas log", "fireplace", "panel heater"]) { self = .heater; return }
        if has(["washer dryer", "washing machine", " washer "]) { self = .washingMachine; return }
        if has(["dryer", "drier"]) { self = .dryer; return }
        if has(["disposal", "insinkerator", "garbage"]) { self = .garbageDisposal; return }
        if has(["pool pump", " pump ", "pool filter"]) { self = .poolPump; return }
        if has(["fridge", "refrigerator", "freezer"]) { self = .fridge; return }
        return nil
    }
}

public enum ApplianceFuel: String, Codable, Sendable, CaseIterable, Identifiable {
    case unknown, gas, electric, solar, heatPump
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .unknown: return "Unknown"
        case .gas: return "Gas"
        case .electric: return "Electric"
        case .solar: return "Solar"
        case .heatPump: return "Heat pump"
        }
    }

    public init(word: String) {
        let t = word.lowercased()
        if t.contains("heat pump") || t.contains("heatpump") { self = .heatPump }
        else if t.contains("solar") { self = .solar }
        else if t.contains("gas") || t.contains("lpg") { self = .gas }
        else if t.contains("electric") || t.contains("induction") || t.contains("ceramic") { self = .electric }
        else { self = .unknown }
    }
}

/// Where a value on the register came from.
public enum FieldSource: String, Codable, Sendable, CaseIterable {
    /// Read from the data plate, service tag or sticker in the video.
    case plate
    /// Typed by the inspector.
    case typed
    /// The plate was there but this couldn't be read. The value stays blank.
    case notReadable

    public var title: String {
        switch self {
        case .plate: return "From plate"
        case .typed: return "Typed"
        case .notReadable: return "Not readable"
        }
    }
}

/// One value on the register and where it came from.
public struct PlateField: Codable, Equatable, Sendable {
    public var value: String
    public var source: FieldSource?

    public init(_ value: String = "", source: FieldSource? = nil) {
        self.value = value
        self.source = source
    }

    public static let notReadable = PlateField("", source: .notReadable)

    public var trimmed: String { value.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var isBlank: Bool { trimmed.isEmpty }
    public var isNotReadable: Bool { isBlank && source == .notReadable }

    /// The value, "Not readable", or "".
    public var text: String { isNotReadable ? "Not readable" : trimmed }

    /// Typed in the editor: the value is now the inspector's.
    public mutating func edit(_ s: String) {
        guard s != value else { return }
        value = s
        source = s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : .typed
    }

    enum CodingKeys: String, CodingKey { case value, source }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
        source = try? c.decodeIfPresent(FieldSource.self, forKey: .source)
    }
}

/// One appliance on the register.
public struct ApplianceRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var kind: ApplianceKind
    /// A name of its own, for "other" ("Ceiling fan") or to tell two apart ("Split system, bedroom 1").
    public var name: String
    public var fuel: ApplianceFuel
    public var brand: PlateField
    public var model: PlateField
    public var serial: PlateField
    /// Year of manufacture, a month and year, or the plate's date code.
    public var made: PlateField
    /// The room it is in.
    public var location: String
    /// "Good", "Fair", "Poor", "Not working", or "".
    public var condition: String
    public var notes: String
    /// A photo of the appliance.
    public var photo: ReportPhoto?
    /// A close-up of the data plate or compliance sticker.
    public var platePhoto: ReportPhoto?
    /// Seconds into the video where it was seen.
    public var time: Double?
    /// The last service date on a service tag, and who did it.
    public var lastService: PlateField
    public var serviceBy: PlateField
    /// The last gas or electrical safety check date on a sticker, and who did it.
    public var safetyCheck: PlateField
    /// "Gas", "Electrical" or "".
    public var safetyCheckType: String
    public var safetyCheckBy: PlateField
    /// Filled in from the video rather than added by hand.
    public var fromVideo: Bool
    public var recordedAt: Date?

    public init(id: UUID = UUID(), kind: ApplianceKind, name: String = "", fuel: ApplianceFuel = .unknown,
                brand: PlateField = PlateField(), model: PlateField = PlateField(), serial: PlateField = PlateField(),
                made: PlateField = PlateField(), location: String = "", condition: String = "", notes: String = "") {
        self.id = id
        self.kind = kind
        self.name = name
        self.fuel = fuel
        self.brand = brand
        self.model = model
        self.serial = serial
        self.made = made
        self.location = location
        self.condition = condition
        self.notes = notes
        self.lastService = PlateField()
        self.serviceBy = PlateField()
        self.safetyCheck = PlateField()
        self.safetyCheckType = ""
        self.safetyCheckBy = PlateField()
        self.fromVideo = false
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, name, fuel, brand, model, serial, made, location, condition, notes, photo, platePhoto, time
        case lastService, serviceBy, safetyCheck, safetyCheckType, safetyCheckBy, fromVideo, recordedAt
    }

    /// Every key is optional: a register saved by any version still opens.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        kind = (try? c.decodeIfPresent(ApplianceKind.self, forKey: .kind)) ?? .other
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        fuel = (try? c.decodeIfPresent(ApplianceFuel.self, forKey: .fuel)) ?? .unknown
        func field(_ k: CodingKeys) -> PlateField { (try? c.decodeIfPresent(PlateField.self, forKey: k)) ?? PlateField() }
        brand = field(.brand)
        model = field(.model)
        serial = field(.serial)
        made = field(.made)
        location = (try? c.decodeIfPresent(String.self, forKey: .location)) ?? ""
        condition = (try? c.decodeIfPresent(String.self, forKey: .condition)) ?? ""
        notes = (try? c.decodeIfPresent(String.self, forKey: .notes)) ?? ""
        photo = try? c.decodeIfPresent(ReportPhoto.self, forKey: .photo)
        platePhoto = try? c.decodeIfPresent(ReportPhoto.self, forKey: .platePhoto)
        time = try? c.decodeIfPresent(Double.self, forKey: .time)
        lastService = field(.lastService)
        serviceBy = field(.serviceBy)
        safetyCheck = field(.safetyCheck)
        safetyCheckType = (try? c.decodeIfPresent(String.self, forKey: .safetyCheckType)) ?? ""
        safetyCheckBy = field(.safetyCheckBy)
        fromVideo = (try? c.decodeIfPresent(Bool.self, forKey: .fromVideo)) ?? false
        recordedAt = try? c.decodeIfPresent(Date.self, forKey: .recordedAt)
    }

    public var title: String {
        let n = name.trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? kind.title : n
    }

    /// "Westinghouse WFE914SA", or what of it is known.
    public var brandModelText: String {
        [brand.text, model.text].filter { !$0.isEmpty }.joined(separator: " ")
    }

    public static let conditions = ["Good", "Fair", "Poor", "Not working"]
}

// MARK: - Dates and ages

public struct PlateDate: Equatable, Sendable {
    public var year: Int
    public var month: Int?
}

public enum ApplianceDates {
    static let monthNames = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    static let shortMonths = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    static func parts(_ d: Date) -> (year: Int, month: Int) {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: d)
        return (c.year ?? 2000, c.month ?? 1)
    }

    /// The year (and month, when the text says it) in what a plate or tag says: "2005", "03/2005",
    /// "2005-03", "MFD 2005.03", "12/03/2023", "March 2023". Nil when no plausible four-digit year
    /// is there: a two-digit year or a date code is never guessed at.
    public static func parse(_ text: String, asOf now: Date = Date()) -> PlateDate? {
        let tokens = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let latest = parts(now).year + 1
        guard let yi = tokens.firstIndex(where: { $0.count == 4 && Int($0).map { $0 >= 1950 && $0 <= latest } == true }),
              let year = Int(tokens[yi]) else { return nil }
        var month: Int?
        for t in tokens {
            if let i = monthNames.firstIndex(where: { t.hasPrefix($0) && t.allSatisfy(\.isLetter) }) { month = i + 1; break }
        }
        if month == nil {
            let numbers = tokens.indices.filter { $0 != yi && Int(tokens[$0]) != nil && tokens[$0].count <= 2 }
            if numbers.count == 2, yi > numbers[1] {
                // day/month/year, as Australian dates are written.
                month = Int(tokens[numbers[1]])
            } else if numbers.count == 1 {
                month = Int(tokens[numbers[0]])
            }
            if let m = month, !(1...12).contains(m) { month = nil }
        }
        return PlateDate(year: year, month: month)
    }

    /// Whole months from a plate date to now (from mid-year when the month isn't known).
    public static func months(from d: PlateDate, asOf now: Date) -> Int {
        let n = parts(now)
        return max(0, (n.year - d.year) * 12 + (n.month - (d.month ?? 6)))
    }

    /// "Mar 2023" or "2023".
    public static func label(_ d: PlateDate) -> String {
        guard let m = d.month else { return "\(d.year)" }
        return "\(shortMonths[m - 1]) \(d.year)"
    }

    /// "21 years old", "1 year old", "under a year old".
    public static func ageText(_ d: PlateDate, asOf now: Date) -> String {
        let n = parts(now)
        var years = n.year - d.year
        if let m = d.month, n.month < m { years -= 1 }
        if years < 1 { return "under a year old" }
        return years == 1 ? "1 year old" : "\(years) years old"
    }

    /// "1 yr 9 mo ago", "3 yr ago", "5 mo ago", "this month". Only the year known: "about 3 yr ago".
    public static func agoText(_ d: PlateDate, asOf now: Date) -> String {
        let total = months(from: d, asOf: now)
        if d.month == nil {
            let y = max(0, parts(now).year - d.year)
            return y == 0 ? "this year" : "about \(y) yr ago"
        }
        if total < 1 { return "this month" }
        let y = total / 12, m = total % 12
        var bits: [String] = []
        if y > 0 { bits.append("\(y) yr") }
        if m > 0 { bits.append("\(m) mo") }
        return bits.joined(separator: " ") + " ago"
    }
}

extension ApplianceRecord {
    /// "Made 2005 · 21 years old", "Made: not readable", "Made: 0512 (date code)", or "".
    public func madeText(asOf now: Date = Date()) -> String {
        if made.isNotReadable { return "Made: not readable" }
        guard !made.isBlank else { return "" }
        guard let d = ApplianceDates.parse(made.trimmed, asOf: now) else { return "Made: \(made.trimmed) (date code)" }
        return "Made \(ApplianceDates.label(d)) · \(ApplianceDates.ageText(d, asOf: now))"
    }

    /// "Serviced Mar 2023 · 3 yr 9 mo ago · by ABC Plumbing", or "No service record seen".
    public func serviceText(asOf now: Date = Date()) -> String {
        if lastService.isNotReadable { return "Service tag seen, date not readable" }
        guard !lastService.isBlank else { return "No service record seen" }
        var s: String
        if let d = ApplianceDates.parse(lastService.trimmed, asOf: now) {
            s = "Serviced \(ApplianceDates.label(d)) · \(ApplianceDates.agoText(d, asOf: now))"
        } else {
            s = "Serviced \(lastService.trimmed)"
        }
        if !serviceBy.isBlank { s += " · by \(serviceBy.trimmed)" }
        return s
    }

    /// "Gas safety check Mar 2023 · 3 yr 9 mo ago", or "No safety check sticker seen".
    public func safetyText(asOf now: Date = Date()) -> String {
        let what = safetyCheckType.trimmingCharacters(in: .whitespaces).isEmpty ? "Safety check" : "\(safetyCheckType.trimmingCharacters(in: .whitespaces)) safety check"
        if safetyCheck.isNotReadable { return "\(what) sticker seen, date not readable" }
        guard !safetyCheck.isBlank else { return "No safety check sticker seen" }
        var s: String
        if let d = ApplianceDates.parse(safetyCheck.trimmed, asOf: now) {
            s = "\(what) \(ApplianceDates.label(d)) · \(ApplianceDates.agoText(d, asOf: now))"
        } else {
            s = "\(what) \(safetyCheck.trimmed)"
        }
        if !safetyCheckBy.isBlank { s += " · by \(safetyCheckBy.trimmed)" }
        return s
    }
}

// MARK: - The ingoing register an outgoing or periodic report is compared with

/// A copy of the ingoing report's register, kept on the later report so its comparison stays
/// exactly as it was when the report was finalised.
public struct ApplianceBaseline: Codable, Equatable, Sendable {
    public var reportID: UUID
    public var kind: InspectionKind
    /// When the ingoing inspection was done.
    public var date: Date
    /// When this copy was taken.
    public var takenAt: Date
    public var records: [ApplianceRecord]

    public init(reportID: UUID, kind: InspectionKind, date: Date, takenAt: Date, records: [ApplianceRecord]) {
        self.reportID = reportID
        self.kind = kind
        self.date = date
        self.takenAt = takenAt
        self.records = records
    }

    public init(of report: ConditionReport, now: Date = Date()) {
        self.init(reportID: report.id, kind: report.kind, date: report.createdAt, takenAt: now, records: report.applianceList)
    }

    public var dateText: String { Comparison.dateText(date) }
}

extension ConditionReport {
    public var applianceList: [ApplianceRecord] { appliances ?? [] }

    /// Outgoing and periodic reports are compared with the ingoing register.
    public var comparesAppliances: Bool { kind != .ingoing }

    /// The ingoing report this report's register is compared with: the one it was started from, else
    /// the latest ingoing report for the same address made before it.
    public func applianceBaselineSource(among reports: [ConditionReport]) -> ConditionReport? {
        guard comparesAppliances else { return nil }
        if let from = comparedWith, let r = reports.first(where: { $0.id == from && $0.kind == .ingoing }) { return r }
        return reports.filter {
            $0.kind == .ingoing && $0.id != id && $0.createdAt <= createdAt
                && ConditionReport.addressLikeness($0.address, address) >= 1
        }.max { $0.createdAt < $1.createdAt }
    }

    /// The baseline copy brought up to date. Returns true when it changed. A finalised report keeps its own.
    @discardableResult
    public mutating func refreshApplianceBaseline(among reports: [ConditionReport], now: Date = Date()) -> Bool {
        guard !isLocked, comparesAppliances else { return false }
        guard let source = applianceBaselineSource(among: reports) else {
            if applianceBaseline == nil { return false }
            applianceBaseline = nil
            return true
        }
        if let b = applianceBaseline, b.reportID == source.id, b.records == source.applianceList { return false }
        applianceBaseline = ApplianceBaseline(of: source, now: now)
        return true
    }
}

// MARK: - Same unit, replaced, missing, new

public enum ApplianceStatus: String, Codable, Sendable {
    case sameUnit, replaced, missing, new, unconfirmed

    public var title: String {
        switch self {
        case .sameUnit: return "Same unit"
        case .replaced: return "Replaced"
        case .missing: return "Missing"
        case .new: return "New"
        case .unconfirmed: return "Not confirmed"
        }
    }
}

/// What a pairing rests on.
public enum ApplianceMatchBasis: String, Codable, Sendable {
    case serial, model, brand, made, kind, none
}

/// One line of the register, with the ingoing unit beside it when there is a comparison.
public struct ApplianceComparison: Equatable, Identifiable, Sendable {
    public var current: ApplianceRecord?
    public var baseline: ApplianceRecord?
    /// Nil on an ingoing report, which has nothing to compare with.
    public var status: ApplianceStatus?
    public var basis: ApplianceMatchBasis

    public var id: UUID { current?.id ?? baseline?.id ?? UUID() }
    public var record: ApplianceRecord? { current ?? baseline }
}

public enum ApplianceMatch {
    /// A serial as it can be compared: upper case, letters and digits only, the letter O read as zero.
    public static func normalisedSerial(_ s: String) -> String {
        String(s.uppercased().filter { $0.isLetter || $0.isNumber }.map { $0 == "O" ? "0" : $0 })
    }

    static func word(_ s: String) -> String { normalisedSerial(s) }

    static func serialKey(_ r: ApplianceRecord) -> String? {
        let k = normalisedSerial(r.serial.trimmed)
        return k.count >= 3 ? k : nil
    }

    static func modelKey(_ r: ApplianceRecord) -> String? {
        let k = word(r.model.trimmed)
        return k.count >= 2 ? k : nil
    }

    static func brandKey(_ r: ApplianceRecord) -> String? {
        let k = word(r.brand.trimmed)
        return k.isEmpty ? nil : k
    }

    /// Two locations are the same room: the same name, or the same kind of room and number.
    public static func sameLocation(_ a: String, _ b: String) -> Bool {
        let na = ConditionReport.normalise(a), nb = ConditionReport.normalise(b)
        if na.isEmpty || nb.isEmpty { return false }
        if na == nb { return true }
        guard let fa = RoomMatcher.family(of: a), fa == RoomMatcher.family(of: b) else { return false }
        return RoomMatcher.number(in: a) == RoomMatcher.number(in: b)
    }

    /// Whether a paired unit is the same one, and why.
    public static func classify(_ c: ApplianceRecord, _ b: ApplianceRecord) -> (ApplianceStatus, ApplianceMatchBasis) {
        if let sc = serialKey(c), let sb = serialKey(b) { return sc == sb ? (.sameUnit, .serial) : (.replaced, .serial) }
        if let bc = brandKey(c), let bb = brandKey(b), bc != bb { return (.replaced, .brand) }
        if let mc = modelKey(c), let mb = modelKey(b) { return mc == mb ? (.sameUnit, .model) : (.replaced, .model) }
        if let dc = ApplianceDates.parse(c.made.trimmed), let db = ApplianceDates.parse(b.made.trimmed), abs(dc.year - db.year) > 1 {
            return (.replaced, .made)
        }
        return (.unconfirmed, .kind)
    }

    /// Pairs this inspection's register with the ingoing one: serial first (exact, after
    /// normalising), then brand and model, then the same kind in the same room, then the same kind
    /// anywhere. Unpaired ingoing units are missing; unpaired current ones are new.
    public static func compare(current: [ApplianceRecord], baseline: [ApplianceRecord]) -> [ApplianceComparison] {
        var pairOf: [UUID: UUID] = [:]
        var used = Set<UUID>()
        func pair(_ test: (ApplianceRecord, ApplianceRecord) -> Bool) {
            for c in current where pairOf[c.id] == nil {
                if let b = baseline.first(where: { !used.contains($0.id) && test(c, $0) }) {
                    pairOf[c.id] = b.id
                    used.insert(b.id)
                }
            }
        }
        pair { c, b in serialKey(c) != nil && serialKey(c) == serialKey(b) }
        pair { c, b in
            c.kind.family == b.kind.family && modelKey(c) != nil && modelKey(c) == modelKey(b)
                && (brandKey(c) == nil || brandKey(b) == nil || brandKey(c) == brandKey(b))
                && (serialKey(c) == nil || serialKey(b) == nil)
        }
        pair { c, b in c.kind.family == b.kind.family && sameLocation(c.location, b.location) }
        pair { c, b in c.kind.family == b.kind.family }
        var out: [ApplianceComparison] = []
        for c in current {
            if let bid = pairOf[c.id], let b = baseline.first(where: { $0.id == bid }) {
                let (status, basis) = classify(c, b)
                out.append(ApplianceComparison(current: c, baseline: b, status: status, basis: basis))
            } else {
                out.append(ApplianceComparison(current: c, baseline: nil, status: .new, basis: .none))
            }
        }
        for b in baseline where !used.contains(b.id) {
            out.append(ApplianceComparison(current: nil, baseline: b, status: .missing, basis: .none))
        }
        return out
    }
}

extension ConditionReport {
    /// The register as it is shown and printed: with the ingoing unit and a status beside each
    /// appliance on an outgoing or periodic report that has an ingoing register to compare with.
    public var applianceLines: [ApplianceComparison] {
        guard comparesAppliances, let base = applianceBaseline else {
            return applianceList.map { ApplianceComparison(current: $0, baseline: nil, status: nil, basis: .none) }
        }
        return ApplianceMatch.compare(current: applianceList, baseline: base.records)
    }

    /// What the status means in words, with the ingoing date: "Same unit as at the ingoing
    /// inspection on 12 Mar 2024 (serial matches)".
    public func applianceStatusText(_ line: ApplianceComparison) -> String {
        guard let status = line.status else { return "" }
        let on = applianceBaseline.map { " on \($0.dateText)" } ?? ""
        switch status {
        case .sameUnit:
            let why = line.basis == .serial ? "serial matches" : "brand and model match"
            return "Same unit as at the ingoing inspection\(on) (\(why))"
        case .replaced:
            let was = line.baseline.map { b -> String in
                var bits = [b.brandModelText]
                if !b.serial.isBlank { bits.append("serial \(b.serial.trimmed)") }
                let made = b.madeText()
                if !made.isEmpty { bits.append(made.replacingOccurrences(of: "Made", with: "made")) }
                return bits.filter { !$0.isEmpty }.joined(separator: ", ")
            } ?? ""
            return "Replaced since the ingoing inspection\(on)" + (was.isEmpty ? "" : ". Was: \(was)")
        case .missing:
            return "Recorded at the ingoing inspection\(on), not seen at this inspection"
        case .new:
            return "Not on the ingoing register\(on)"
        case .unconfirmed:
            return "Same kind of appliance as at the ingoing inspection\(on). The plate couldn't be read to confirm it is the same unit"
        }
    }
}

// MARK: - From the video

/// An appliance the AI saw in a room's stills, with what it could read from its plate and tags.
public struct ApplianceSighting: Equatable, Sendable {
    public var kind: ApplianceKind
    public var name: String
    public var fuel: ApplianceFuel
    public var room: String
    /// Where in the room, in a few words.
    public var place: String
    /// The still that shows the appliance best, and its box there.
    public var frameIndex: Int?
    public var box: [Double]?
    /// Stills that show the data plate, best first, and the plate's box in each.
    public var plateFrames: [Int]
    public var plateBoxes: [Int: [Double]]
    public var brand: PlateField
    public var model: PlateField
    public var serial: PlateField
    public var made: PlateField
    public var lastService: PlateField
    public var serviceBy: PlateField
    public var safetyCheck: PlateField
    public var safetyCheckType: String
    public var safetyCheckBy: PlateField
    public var condition: String

    public init(kind: ApplianceKind, room: String, name: String = "", fuel: ApplianceFuel = .unknown, place: String = "",
                frameIndex: Int? = nil, box: [Double]? = nil, plateFrames: [Int] = [], plateBoxes: [Int: [Double]] = [:]) {
        self.kind = kind
        self.room = room
        self.name = name
        self.fuel = fuel
        self.place = place
        self.frameIndex = frameIndex
        self.box = box
        self.plateFrames = plateFrames
        self.plateBoxes = plateBoxes
        self.brand = PlateField()
        self.model = PlateField()
        self.serial = PlateField()
        self.made = PlateField()
        self.lastService = PlateField()
        self.serviceBy = PlateField()
        self.safetyCheck = PlateField()
        self.safetyCheckType = ""
        self.safetyCheckBy = PlateField()
        self.condition = ""
    }

    /// The better of two readings of the same value: read beats not readable beats nothing.
    static func better(_ a: PlateField, _ b: PlateField) -> PlateField {
        if !a.isBlank { return a }
        if !b.isBlank { return b }
        return a.source == .notReadable ? a : b
    }

    /// Takes in a reading of the plate from a close-up. What the close-up read, or found
    /// unreadable, wins over the smaller stills.
    public mutating func adopt(_ r: PlateReading) {
        func take(_ mine: inout PlateField, _ theirs: PlateField) {
            if !theirs.isBlank || theirs.source == .notReadable { mine = theirs }
        }
        take(&brand, r.brand)
        take(&model, r.model)
        take(&serial, r.serial)
        take(&made, r.made)
        take(&lastService, r.lastService)
        take(&serviceBy, r.serviceBy)
        take(&safetyCheck, r.safetyCheck)
        take(&safetyCheckBy, r.safetyCheckBy)
        if !r.safetyCheckType.isEmpty { safetyCheckType = r.safetyCheckType }
        if fuel == .unknown { fuel = r.fuel }
    }

    /// Sightings of the same appliance (same kind of thing in the same room, no clash of serials)
    /// made into one, keeping the best reading of every value.
    public static func merge(_ list: [ApplianceSighting]) -> [ApplianceSighting] {
        var out: [ApplianceSighting] = []
        for s in list {
            let k = ApplianceMatch.normalisedSerial(s.serial.trimmed)
            if let i = out.firstIndex(where: { o in
                let ok = ApplianceMatch.normalisedSerial(o.serial.trimmed)
                return o.kind.family == s.kind.family && ConditionReport.normalise(o.room) == ConditionReport.normalise(s.room)
                    && (k.isEmpty || ok.isEmpty || k == ok)
            }) {
                var o = out[i]
                o.brand = better(o.brand, s.brand)
                o.model = better(o.model, s.model)
                o.serial = better(o.serial, s.serial)
                o.made = better(o.made, s.made)
                o.lastService = better(o.lastService, s.lastService)
                o.serviceBy = better(o.serviceBy, s.serviceBy)
                o.safetyCheck = better(o.safetyCheck, s.safetyCheck)
                o.safetyCheckBy = better(o.safetyCheckBy, s.safetyCheckBy)
                if o.safetyCheckType.isEmpty { o.safetyCheckType = s.safetyCheckType }
                if o.fuel == .unknown { o.fuel = s.fuel }
                if o.place.isEmpty { o.place = s.place }
                if o.condition.isEmpty { o.condition = s.condition }
                if o.frameIndex == nil { o.frameIndex = s.frameIndex; o.box = s.box }
                for f in s.plateFrames where !o.plateFrames.contains(f) { o.plateFrames.append(f) }
                for (f, b) in s.plateBoxes where o.plateBoxes[f] == nil { o.plateBoxes[f] = b }
                out[i] = o
            } else {
                out.append(s)
            }
        }
        return out
    }
}

/// What a close-up of a data plate, service tag or safety sticker said.
public struct PlateReading: Equatable, Sendable {
    public var brand = PlateField()
    public var model = PlateField()
    public var serial = PlateField()
    public var made = PlateField()
    public var lastService = PlateField()
    public var serviceBy = PlateField()
    public var safetyCheck = PlateField()
    public var safetyCheckType = ""
    public var safetyCheckBy = PlateField()
    public var fuel: ApplianceFuel = .unknown
    public init() {}
}

public enum ApplianceFrames {
    /// The sharpest still of the plate, out of those the model boxed it in (best first breaks ties).
    public static func sharpest(_ frames: [Int], boxed: Set<Int>, sharpness: [Int: Double]) -> Int? {
        let usable = frames.filter { boxed.isEmpty || boxed.contains($0) }
        guard !usable.isEmpty else { return frames.first }
        var best = usable[0]
        for f in usable.dropFirst() where (sharpness[f] ?? 0) > (sharpness[best] ?? 0) { best = f }
        return best
    }

    /// The plate's box grown by a margin, so the close-up shows the plate whole and where it is.
    public static func cropBox(_ box: [Double], margin: Double = 0.35, minSide: Double = 0.18) -> [Double] {
        guard box.count == 4 else { return [0, 0, 1, 1] }
        let w = max(minSide, box[2] * (1 + 2 * margin)), h = max(minSide, box[3] * (1 + 2 * margin))
        let cx = box[0] + box[2] / 2, cy = box[1] + box[3] / 2
        let x = min(max(0, cx - w / 2), max(0, 1 - w)), y = min(max(0, cy - h / 2), max(0, 1 - h))
        return [x, y, min(1, w), min(1, h)]
    }
}

extension FindingParser {
    static let unreadableWords: Set<String> = ["", "null", "none", "unknown", "n/a", "na", "unreadable", "illegible", "not readable", "not visible", "?"]

    /// A plate value as the model gave it: read, not readable, or not there. A serial or model with
    /// a guess in it ("12?45", "AB…", "XXXX") is not readable: it is never kept.
    static func plateField(_ v: Any?, unreadable: Bool, code: Bool) -> PlateField {
        let raw = ((v as? NSNumber).map { $0.stringValue } ?? (v as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if unreadable { return .notReadable }
        if unreadableWords.contains(raw.lowercased()) { return PlateField() }
        if raw.contains("?") || raw.contains("…") || raw.contains("...") || raw.contains("*") || raw.contains("_") { return .notReadable }
        if code {
            let allowed = raw.allSatisfy { $0.isLetter || $0.isNumber || " -/.".contains($0) }
            let compact = ApplianceMatch.normalisedSerial(raw)
            if !allowed || compact.count < 3 || compact.count > 30 || Set(compact).count == 1 { return .notReadable }
        }
        return PlateField(raw, source: .plate)
    }

    static func reading(from object: [String: Any]) -> PlateReading {
        var r = PlateReading()
        let unreadable = Set(((object["unreadable"] as? [Any]) ?? []).compactMap { ($0 as? String)?.lowercased() })
        let plateSeen = bool(object["plateSeen"]) ?? (object["plate"] != nil)
        r.brand = plateField(object["brand"], unreadable: unreadable.contains("brand"), code: false)
        r.model = plateField(object["model"], unreadable: unreadable.contains("model"), code: true)
        r.serial = plateField(object["serial"], unreadable: unreadable.contains("serial"), code: true)
        r.made = plateField(object["made"], unreadable: unreadable.contains("made"), code: false)
        if !r.made.isBlank, !r.made.trimmed.contains(where: \.isNumber) { r.made = .notReadable }
        // A plate that was seen but gave no serial: the serial wasn't readable, never guessed.
        if plateSeen {
            if r.serial.isBlank { r.serial = .notReadable }
            if r.model.isBlank { r.model = .notReadable }
        }
        if let service = object["service"] as? [String: Any] {
            r.lastService = plateField(service["date"], unreadable: bool(service["dateReadable"]) == false, code: false)
            r.serviceBy = plateField(service["by"], unreadable: false, code: false)
        }
        if let check = object["safetyCheck"] as? [String: Any] {
            r.safetyCheck = plateField(check["date"], unreadable: bool(check["dateReadable"]) == false, code: false)
            r.safetyCheckBy = plateField(check["by"], unreadable: false, code: false)
            let t = ((check["type"] as? String) ?? "").lowercased()
            r.safetyCheckType = t.contains("gas") ? "Gas" : t.contains("elec") ? "Electrical" : ""
        }
        if let f = object["fuel"] as? String { r.fuel = ApplianceFuel(word: f) }
        return r
    }

    /// Appliances in a room's reply: `"appliances": [{"type": "oven", "fuel": "gas", "photo": 3,
    /// "box": [...], "plate": {"photos": [4, 6], "boxes": {"4": [...]}}, "plateSeen": true,
    /// "brand": "Chef", "model": "CFG503WALP", "serial": null, "made": "2005", "unreadable": ["serial"],
    /// "service": {"date": "03/2023", "by": "ABC Gas"}, "safetyCheck": {"type": "gas", "date": "..."},
    /// "condition": "fair", "place": "under the cooktop"}]`.
    public static func appliances(from text: String, room: String, photoIndexes: [Int]) -> [ApplianceSighting] {
        guard let data = jsonSlice(expandCompact(text)), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = object["appliances"] as? [[String: Any]] else { return [] }
        func frame(_ v: Any?) -> Int? {
            let n = (v as? NSNumber)?.intValue ?? (v as? String).flatMap { Int($0) }
            guard let n, photoIndexes.indices.contains(n - 1) else { return nil }
            return photoIndexes[n - 1]
        }
        var out: [ApplianceSighting] = []
        for row in list {
            let word = ((row["type"] as? String) ?? (row["appliance"] as? String) ?? "")
            guard let kind = ApplianceKind(word: word) else { continue }
            var s = ApplianceSighting(kind: kind, room: room)
            s.name = kind == .other ? word : ""
            s.fuel = ApplianceFuel(word: (row["fuel"] as? String) ?? "")
            s.place = ((row["place"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
            s.frameIndex = frame(row["photo"])
            s.box = box(row["box"])
            if let plate = row["plate"] as? [String: Any] {
                s.plateFrames = ((plate["photos"] as? [Any]) ?? []).compactMap { frame($0) }
                for (k, v) in (plate["boxes"] as? [String: Any]) ?? [:] {
                    if let f = frame(k), let b = box(v) { s.plateBoxes[f] = b }
                }
            }
            var fields = row
            if fields["plateSeen"] == nil { fields["plateSeen"] = !s.plateFrames.isEmpty }
            let r = reading(from: fields)
            s.brand = r.brand
            s.model = r.model
            s.serial = r.serial
            s.made = r.made
            s.lastService = r.lastService
            s.serviceBy = r.serviceBy
            s.safetyCheck = r.safetyCheck
            s.safetyCheckType = r.safetyCheckType
            s.safetyCheckBy = r.safetyCheckBy
            let c = ((row["condition"] as? String) ?? "").lowercased()
            s.condition = ApplianceRecord.conditions.first { c.hasPrefix($0.lowercased()) } ?? ""
            out.append(s)
        }
        return out
    }

    /// A close-up of a plate read on its own: `{"plateSeen": true, "brand": ..., "model": ...,
    /// "serial": ..., "made": ..., "unreadable": [...], "service": {...}, "safetyCheck": {...}}`.
    public static func plateReading(from text: String) -> PlateReading? {
        guard let data = jsonSlice(text), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return reading(from: object)
    }
}

extension ConditionReport {
    /// Puts what the video showed on the register. An appliance already on it (the same kind of
    /// thing in the same room) only has its blanks filled: nothing typed is ever replaced. `photos`
    /// saves a sighting's stills (only those asked for) and gives the appliance photo and the plate close-up.
    /// Returns how many appliances were added.
    @discardableResult
    public mutating func applyAppliances(_ sightings: [ApplianceSighting], time: (Int) -> Double? = { _ in nil },
                                         photos: (ApplianceSighting, _ wantPhoto: Bool, _ wantPlate: Bool) -> (photo: ReportPhoto?, plate: ReportPhoto?)) -> Int {
        var list = applianceList
        var added = 0
        for s in ApplianceSighting.merge(sightings) {
            let room = matchRoom(named: s.room).map { rooms[$0].name } ?? s.room
            let serialKey = ApplianceMatch.normalisedSerial(s.serial.trimmed)
            let existing = list.firstIndex { r in
                guard r.kind.family == s.kind.family, ApplianceMatch.sameLocation(r.location, room) || r.location.isEmpty else { return false }
                let rk = ApplianceMatch.normalisedSerial(r.serial.trimmed)
                return rk.isEmpty || serialKey.isEmpty || rk == serialKey
            }
            var r = existing.map { list[$0] } ?? ApplianceRecord(kind: s.kind, location: room)
            func fill(_ mine: inout PlateField, _ theirs: PlateField) {
                if mine.source == .typed { return }
                if mine.isBlank { mine = ApplianceSighting.better(theirs, mine) }
            }
            fill(&r.brand, s.brand)
            fill(&r.model, s.model)
            fill(&r.serial, s.serial)
            fill(&r.made, s.made)
            fill(&r.lastService, s.lastService)
            fill(&r.serviceBy, s.serviceBy)
            fill(&r.safetyCheck, s.safetyCheck)
            fill(&r.safetyCheckBy, s.safetyCheckBy)
            if r.safetyCheckType.isEmpty { r.safetyCheckType = s.safetyCheckType }
            if r.fuel == .unknown { r.fuel = s.fuel }
            if r.location.isEmpty { r.location = room }
            if r.condition.isEmpty { r.condition = s.condition }
            if r.notes.isEmpty, !s.place.isEmpty { r.notes = s.place.prefix(1).uppercased() + s.place.dropFirst() }
            if r.name.isEmpty { r.name = s.name }
            if r.photo == nil || r.platePhoto == nil {
                let saved = photos(s, r.photo == nil, r.platePhoto == nil)
                if r.photo == nil { r.photo = saved.photo }
                if r.platePhoto == nil { r.platePhoto = saved.plate }
            }
            if r.time == nil { r.time = (s.plateFrames.first ?? s.frameIndex).flatMap(time) }
            if let i = existing {
                list[i] = r
            } else {
                r.fromVideo = true
                list.append(r)
                added += 1
            }
        }
        appliances = list
        return added
    }
}

// MARK: - The coach while filming

/// "Film the sticker on the oven", said once per kind of appliance, when it is first seen in a
/// kitchen, laundry, bathroom or outside. Shown for four seconds, with ten seconds' quiet after, as
/// the room reminders are.
public struct ApplianceCuePicker: Equatable, Sendable {
    public private(set) var prompted = Set<ApplianceKind>()
    public private(set) var current: ApplianceKind?
    private var until: Double = -100
    private var quietUntil: Double = -100
    public static let show: Double = 4
    public static let gap: Double = 10

    public init() {}

    /// Kinds the live detectors name (RoomPlan's objects, the phone's classifier, the live AI check),
    /// that the coach asks about. A fridge is usually the tenant's own: not asked about.
    public static func kinds(in seen: Set<String>) -> [ApplianceKind] {
        var found = Set<ApplianceKind>()
        for word in seen {
            if let k = ApplianceKind(word: word), k != .fridge { found.insert(k) }
        }
        // Always in the same order, so what is asked first doesn't depend on how the set was read.
        return ApplianceKind.allCases.filter { found.contains($0) }
    }

    /// Areas where plates are worth asking for: kitchens, laundries, bathrooms and outside.
    public static func areaWanted(_ family: String?) -> Bool {
        guard let family else { return false }
        return ["kitchen", "laundry", "bathroom", "ensuite", "toilet", "outside", "garage"].contains(family)
    }

    /// The area family for a kind of room the scanner can tell the phone is in.
    public static func area(for kind: RoomKind?) -> String? {
        switch kind {
        case .kitchen?: return "kitchen"
        case .laundry?: return "laundry"
        case .bathroom?, .ensuite?, .wc?: return "bathroom"
        case .garage?: return "garage"
        case .alfresco?, .patio?, .deck?, .balcony?: return "outside"
        default: return nil
        }
    }

    /// The line on screen.
    public static func text(_ k: ApplianceKind) -> String {
        k == .hotWater ? "Film the hot water system's sticker, and any service tag"
            : "Film the sticker on the \(k.spokenName), and any service tag"
    }

    /// `seen`: what the detectors name now. `area`: the room family the phone is in ("kitchen",
    /// "outside"), or nil. A hot water system is asked for in a laundry or outside even before one is
    /// seen: they are rarely named by the detectors. Returns the appliance to ask about, while shown.
    public mutating func update(seen: Set<String>, area: String?, time: Double) -> ApplianceKind? {
        if current != nil {
            if time < until { return current }
            current = nil
            quietUntil = time + Self.gap
        }
        guard time >= quietUntil, Self.areaWanted(area) else { return nil }
        var wanted = Self.kinds(in: seen)
        if area == "laundry" || area == "outside" || area == "garage" { wanted.append(.hotWater) }
        guard let k = wanted.first(where: { !prompted.contains($0) }) else { return nil }
        prompted.insert(k)
        current = k
        until = time + Self.show
        return k
    }

    /// The cue goes at once (something more urgent is on screen).
    public mutating func dismiss(time: Double) {
        guard current != nil else { return }
        current = nil
        quietUntil = time + Self.gap
    }
}
