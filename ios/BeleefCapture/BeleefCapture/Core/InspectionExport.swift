import Foundation

// The structured export of an inspection: the report, the property it belongs to and the changes
// since the ingoing report, with stable keys for every area and item and the file name of every
// photo. This is what the Beleef app or server will take in to host real links later; the
// interactive web page carries the same JSON inside it. The schema is described in
// docs/inspection-data-schema.md. Bump `version` for any change that is not purely additive.
// Pure Foundation, tested with `swift test`.

public struct InspectionExport: Codable, Equatable, Sendable {
    public static let schemaName = "beleef.inspection-export"
    public static let version = 1

    public var schema: String
    public var schemaVersion: Int
    public var exportedAt: Date
    public var generator: String
    public var property: ExportProperty?
    public var report: ExportReport
    /// Changes since the ingoing report, across the tenancy (empty when there is nothing to compare with).
    public var changes: [Change]
    /// Every photo the report and the changes refer to.
    public var photos: [ExportPhoto]

    public init(report: ExportReport, property: ExportProperty?, changes: [Change], photos: [ExportPhoto], now: Date = Date()) {
        self.schema = InspectionExport.schemaName
        self.schemaVersion = InspectionExport.version
        self.exportedAt = now
        self.generator = "Beleef Capture (iOS)"
        self.property = property
        self.report = report
        self.changes = changes
        self.photos = photos
    }

    public static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public func json() -> Data? { try? InspectionExport.encoder.encode(self) }
}

public struct ExportProperty: Codable, Equatable, Sendable {
    public var id: String
    public var address: String
    public var addressKey: String
    public var beleefPropertyID: String?
    public var tenancies: [TenancyRecord]
    public var inspections: [ExportInspection]
    public var floorPlanIDs: [UUID]

    public init(_ p: PropertyRecord) {
        id = p.id
        address = p.address
        addressKey = p.addressKey
        beleefPropertyID = p.beleefPropertyID
        tenancies = p.tenancies
        inspections = p.inspections.map(ExportInspection.init)
        floorPlanIDs = p.floorPlanIDs
    }
}

public struct ExportInspection: Codable, Equatable, Sendable {
    public var reportID: UUID
    public var kind: InspectionKind
    public var label: String
    public var date: Date
    public var tenancyID: UUID?
    public var finalised: Bool
    public init(_ e: InspectionEntry) {
        reportID = e.reportID
        kind = e.kind
        label = e.label
        date = e.date
        tenancyID = e.tenancyID
        finalised = e.finalised
    }
}

public struct ExportState: Codable, Equatable, Sendable {
    public var clean: Tri
    public var undamaged: Tri
    public var working: Tri
    public var comment: String
    public var tenantAgrees: Tri
    public var tenantComment: String
    public init(_ s: ItemState) {
        clean = s.clean
        undamaged = s.undamaged
        working = s.working
        comment = s.comment
        tenantAgrees = s.tenantAgrees
        tenantComment = s.tenantComment
    }
    public var isEmpty: Bool { !ItemState(clean: clean, undamaged: undamaged, working: working, comment: comment).isChecked && comment.isEmpty }
}

public struct ExportItem: Codable, Equatable, Sendable {
    /// `ComparisonKeys.itemKey`, unique within the area.
    public var key: String
    public var id: UUID
    public var name: String
    /// START of tenancy (ingoing, and periodic) and END (outgoing). Nil when nothing was recorded.
    public var start: ExportState?
    public var end: ExportState?
    public var notInspected: Bool
    public var notApplicable: Bool
    /// Photo ids, in `InspectionExport.photos`.
    public var photoIDs: [UUID]
}

public struct ExportArea: Codable, Equatable, Sendable {
    /// `ComparisonKeys.areaKey`, unique within the report.
    public var key: String
    public var id: UUID
    public var name: String
    public var notApplicable: Bool
    public var items: [ExportItem]
    /// Photos of the room not attached to one item.
    public var photoIDs: [UUID]
}

/// An area of a routine (periodic) report, as printed.
public struct ExportRoutineArea: Codable, Equatable, Sendable {
    /// "area-kitchen", or "area-<slug>" for an area the inspector added.
    public var key: String
    public var name: String
    public var note: String
    public var changed: Tri
    public var needsWork: Tri
    public var bondClaim: Tri
    public var notApplicable: Bool
    public var photoIDs: [UUID]
}

public struct ExportReport: Codable, Equatable, Sendable {
    public var id: UUID
    public var kind: InspectionKind
    /// "Ingoing", "Periodic 2", "Outgoing".
    public var label: String
    public var title: String
    public var address: String
    public var createdAt: Date
    public var finalisedAt: Date?
    public var finalHash: String?
    public var inspectedBy: String?
    public var tenants: [String]
    /// The ingoing report an outgoing one was started from.
    public var comparedWith: UUID?
    public var areas: [ExportArea]
    /// Periodic reports only: the areas as the routine report prints them.
    public var routineAreas: [ExportRoutineArea]?
    public var recommendations: String?
    /// The appliance register, with the ingoing unit beside each appliance on a later report.
    /// Optional so exports made before it existed still read.
    public var appliances: ExportApplianceRegister? = nil
    /// Page 1 of the report: lease dates, rent, inspection date, inspector, water meter. Optional so
    /// exports made before it existed still read.
    public var front: ExportFront? = nil
}

/// Page 1's details as the report prints them.
public struct ExportFront: Codable, Equatable, Sendable {
    public var leaseStart: String
    public var leaseEnd: String
    public var rent: String
    public var inspectionDate: String
    public var inspector: String
    public var waterMeterLocation: String
    public var waterMeterReading: String

    public init(_ f: FrontDetails) {
        leaseStart = f.leaseStart
        leaseEnd = f.leaseEnd
        rent = f.rent
        inspectionDate = f.inspectionDate
        inspector = f.inspector
        waterMeterLocation = f.waterMeterLocation
        waterMeterReading = f.waterMeterReading
    }

    /// Label and value for each detail that is filled in, in page 1's order, for a kind of report.
    public func rows(kind: InspectionKind, commercial: Bool) -> [(String, String)] {
        var out: [(String, String)] = []
        for field in FrontDetails.fields(kind: kind, commercial: commercial) {
            let v: String
            switch field {
            case .tenants: continue
            case .leaseStart: v = leaseStart
            case .leaseEnd: v = leaseEnd
            case .rent: v = rent
            case .inspector: v = inspector
            case .waterMeterLocation: v = waterMeterLocation
            case .waterMeterReading: v = waterMeterReading
            }
            if !v.trimmingCharacters(in: .whitespaces).isEmpty { out.append((field.title, v)) }
        }
        if !inspectionDate.isEmpty { out.insert(("Inspection date", inspectionDate), at: min(1, out.count)) }
        return out
    }
}

/// One side of an appliance line: what was recorded at one inspection.
public struct ExportApplianceUnit: Codable, Equatable, Sendable {
    public var id: UUID
    public var kind: ApplianceKind
    public var title: String
    public var fuel: String
    public var brand: String
    public var model: String
    public var serial: String
    public var made: String
    /// "Made 2005 · 21 years old".
    public var madeText: String
    public var location: String
    public var condition: String
    public var notes: String
    /// "Serviced Mar 2023 · 3 yr 9 mo ago", or "No service record seen".
    public var serviceText: String
    /// "Gas safety check Mar 2023 · …", or "No safety check sticker seen".
    public var safetyText: String
    /// Field name → "plate", "typed" or "notReadable".
    public var sources: [String: String]
    /// Seconds into that inspection's video.
    public var videoTime: Double?
    public var photoID: UUID?
    public var platePhotoID: UUID?

    public init(_ r: ApplianceRecord, asOf now: Date) {
        id = r.id
        kind = r.kind
        title = r.title
        fuel = r.fuel.title
        brand = r.brand.text
        model = r.model.text
        serial = r.serial.text
        made = r.made.text
        madeText = r.madeText(asOf: now)
        location = r.location
        condition = r.condition
        notes = r.notes
        serviceText = r.serviceText(asOf: now)
        safetyText = r.safetyText(asOf: now)
        var src: [String: String] = [:]
        let fields: [(String, PlateField)] = [("brand", r.brand), ("model", r.model), ("serial", r.serial), ("made", r.made),
                                              ("lastService", r.lastService), ("safetyCheck", r.safetyCheck)]
        for (k, f) in fields { if let s = f.source { src[k] = s.rawValue } }
        sources = src
        videoTime = r.time
        photoID = r.photo?.id
        platePhotoID = r.platePhoto?.id
    }
}

public struct ExportApplianceLine: Codable, Equatable, Sendable {
    public var current: ExportApplianceUnit?
    public var ingoing: ExportApplianceUnit?
    /// "sameUnit", "replaced", "missing", "new", "unconfirmed"; nil on an ingoing report.
    public var status: ApplianceStatus?
    public var statusText: String
}

public struct ExportApplianceRegister: Codable, Equatable, Sendable {
    /// The ingoing report compared with, and when it was done.
    public var comparedWith: UUID?
    public var comparedDate: Date?
    public var lines: [ExportApplianceLine]
}

public struct ExportPhoto: Codable, Equatable, Sendable {
    public var id: UUID
    public var reportID: UUID
    /// The file in the report's photos folder on the phone.
    public var fileName: String
    /// Where the file is in an exported bundle: "photos/<reportID>/<fileName>".
    public var path: String
    public var takenAt: Date?
    public var caption: String
    public var phase: ReportPhase
    public var areaKey: String?
    public var itemKey: String?
    /// "Kitchen · Oven", for the web page.
    public var label: String
    /// The photo's number in the PDF ("Image 89"), the same on the web page. Nil for photos that are
    /// not numbered (a comparison's earlier photos, the appliance register).
    public var number: Int? = nil

    public static func path(reportID: UUID, fileName: String) -> String { "photos/\(reportID.uuidString)/\(fileName)" }
}

extension InspectionExport {
    /// The export of a report, with its property and the changes since the ingoing report.
    public static func make(report r: ConditionReport, property: PropertyRecord?, changes: [Change], now: Date = Date()) -> InspectionExport {
        var photos: [ExportPhoto] = []
        // One entry per file. Two records of the same file (a still used on two rows, a photo carried
        // over from the ingoing report) share the first one's id, so every id a row lists is in `photos`.
        var seen: [String: UUID] = [:]
        var alias: [UUID: UUID] = [:]
        func add(_ p: ReportPhoto, reportID: UUID, areaKey: String?, itemKey: String?, label: String) {
            let key = reportID.uuidString + "/" + p.fileName
            if let first = seen[key] {
                if first != p.id { alias[p.id] = first }
                return
            }
            seen[key] = p.id
            photos.append(ExportPhoto(id: p.id, reportID: reportID, fileName: p.fileName, path: ExportPhoto.path(reportID: reportID, fileName: p.fileName),
                                      takenAt: p.takenAt, caption: p.caption, phase: p.phase, areaKey: areaKey, itemKey: itemKey, label: label))
        }
        func ids(_ list: [ReportPhoto]) -> [UUID] {
            var out: [UUID] = []
            for p in list {
                let id = alias[p.id] ?? p.id
                if !out.contains(id) { out.append(id) }
            }
            return out
        }
        let areaKeys = r.areaKeysByRoom
        var areas: [ExportArea] = []
        for room in r.rooms {
            let areaKey = areaKeys[room.id] ?? ComparisonKeys.areaKey(room.name)
            let itemKeys = r.itemKeysByItem(in: room)
            var items: [ExportItem] = []
            for item in room.items {
                let key = itemKeys[item.id] ?? ComparisonKeys.itemKey(item.name)
                // A photo whose row name wasn't checked against the picture isn't shared under that row.
                let shown = item.photos.filter(\.labelShown)
                for p in shown { add(p, reportID: r.id, areaKey: areaKey, itemKey: key, label: "\(room.name) · \(item.title)") }
                let start = ExportState(item.start), end = ExportState(item.end)
                items.append(ExportItem(key: key, id: item.id, name: item.name, start: start.isEmpty ? nil : start, end: end.isEmpty ? nil : end,
                                        notInspected: r.isNotInspected(item), notApplicable: r.isRowNotApplicable(item),
                                        photoIDs: ids(shown)))
            }
            for p in room.loosePhotos { add(p, reportID: r.id, areaKey: areaKey, itemKey: nil, label: room.name) }
            areas.append(ExportArea(key: areaKey, id: room.id, name: room.name, notApplicable: r.isNotApplicable(room), items: items,
                                    photoIDs: ids(room.loosePhotos)))
        }
        var routine: [ExportRoutineArea]?
        var recommendations: String?
        if r.usesRoutineFormat {
            let views = r.routineAreas(previous: nil)
            routine = views.map { a in
                let key = "area-" + (a.kind?.rawValue ?? ComparisonKeys.slug(a.name))
                for p in a.photos { add(p, reportID: r.id, areaKey: key, itemKey: nil, label: a.name) }
                return ExportRoutineArea(key: key, name: a.name, note: a.note, changed: a.changed, needsWork: a.needsWork,
                                         bondClaim: a.bondClaim, notApplicable: a.notApplicable, photoIDs: ids(a.photos))
            }
            recommendations = r.routineRecommendations(views)
        }
        for c in changes {
            for side in [c.before, c.after, c.firstSeen].compactMap({ $0 }) {
                for p in side.photos {
                    add(p, reportID: side.point.reportID, areaKey: c.areaKey, itemKey: c.itemKey,
                        label: "\(c.title) · \(side.point.label) \(Comparison.dateText(side.point.date))")
                }
            }
        }
        var register: ExportApplianceRegister?
        let lines = r.applianceLines
        if !lines.isEmpty || r.applianceBaseline != nil {
            var out: [ExportApplianceLine] = []
            for line in lines {
                for rec in [line.current, line.baseline].compactMap({ $0 }) {
                    let side = rec.id == line.current?.id ? "Now" : "Ingoing"
                    for p in [rec.photo, rec.platePhoto].compactMap({ $0 }) {
                        add(p, reportID: r.id, areaKey: "appliances", itemKey: nil, label: "\(rec.title) · \(side)")
                    }
                }
                out.append(ExportApplianceLine(current: line.current.map { ExportApplianceUnit($0, asOf: now) },
                                               ingoing: line.baseline.map { ExportApplianceUnit($0, asOf: now) },
                                               status: line.status, statusText: r.applianceStatusText(line)))
            }
            register = ExportApplianceRegister(comparedWith: r.applianceBaseline?.reportID, comparedDate: r.applianceBaseline?.date, lines: out)
        }
        // The PDF's image numbers, so "Image 89" and "Refer to image: 89" mean the same photo on both.
        if !r.usesRoutineFormat {
            var numbers: [UUID: Int] = [:]
            for image in r.numberedImages where numbers[image.photo.id] == nil { numbers[image.photo.id] = image.number }
            for i in photos.indices where photos[i].reportID == r.id {
                if let n = numbers[photos[i].id] { photos[i].number = n }
            }
        }
        let entry = property?.inspections.first { $0.reportID == r.id }
        let front = r.frontDetails()
        let tenants = front.tenants
        let report = ExportReport(id: r.id, kind: r.kind, label: entry?.label ?? r.kind.title, title: r.displayTitle, address: r.address,
                                  createdAt: r.createdAt, finalisedAt: r.finalisedAt, finalHash: r.finalHash,
                                  inspectedBy: r.edgeData.inspectedBy, tenants: tenants, comparedWith: r.comparedWith,
                                  areas: areas, routineAreas: routine, recommendations: recommendations, appliances: register,
                                  front: ExportFront(front))
        return InspectionExport(report: report, property: property.map(ExportProperty.init), changes: changes, photos: photos, now: now)
    }
}
